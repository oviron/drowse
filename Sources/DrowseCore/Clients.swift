import Foundation

/// An app whose MCP servers Drowse can take over.
public enum ClientKind: String, Codable, Sendable, CaseIterable {
    case claudeCode = "Claude Code"
    case codex = "Codex"
    case cursor = "Cursor"
    case antigravity = "Antigravity"
}

/// A stdio server found in the user-wide config of a client.
public struct ClientServer: Codable, Sendable, Identifiable, Hashable {
    public var id: String { "\(client.rawValue)/\(name)" }
    public var client: ClientKind
    public var name: String
    /// The command without its environment, which may hold secrets.
    public var command: String
    /// The server at `/<shared>/mcp` that the client uses now, if Drowse moved it.
    public var shared: String?
    /// Why sharing it is a bad idea, if it is.
    public var caution: String?

    public init(client: ClientKind, name: String, command: String, shared: String? = nil, caution: String? = nil) {
        self.client = client
        self.name = name
        self.command = command
        self.shared = shared
        self.caution = caution
    }
}

/// Reads client configs, points them at Drowse, and puts back what was there.
public struct Clients: Sendable {
    /// Whether any client still uses a server through Drowse.
    public static func hasMoves(_ paths: Paths) -> Bool {
        (try? Clients(home: paths.home, ledger: paths.ledger, environment: [:]).moves().isEmpty) != true
    }

    /// One moved server, with the exact text that was in the client's config.
    struct Move: Codable, Equatable {
        let client: ClientKind
        let name: String
        let shared: String
        let url: String
        /// Whether Drowse added the shared server for this. One that the user has set up is not removed.
        let isOwn: Bool
        let original: String
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    let home: URL
    let ledger: URL
    let environment: [String: String]

    private static let transportKeys: Set<String> = ["type", "command", "args", "env", "cwd", "env_vars"]

    private func file(_ client: ClientKind) -> URL {
        switch client {
        case .claudeCode:
            // With its own config folder, Claude Code keeps this file inside it.
            (environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) } ?? home).appending(path: ".claude.json")
        case .codex:
            (environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) } ?? home.appending(path: ".codex"))
                .appending(path: "config.toml")
        case .cursor: home.appending(path: ".cursor/mcp.json")
        case .antigravity: home.appending(path: ".gemini/config/mcp_config.json")
        }
    }

    func moves() throws -> [Move] {
        guard FileManager.default.fileExists(atPath: ledger.path) else { return [] }
        return try JSONDecoder().decode([Move].self, from: Data(contentsOf: ledger))
    }

    private func save(_ moves: [Move]) throws { try Paths.write(JSONEncoder.readable.encode(moves), to: ledger) }

    // MARK: Reading

    private struct Entry: Decodable {
        let type: String?
        let command: String?
        let args: [String]?
        let env: [String: String]?
        let cwd: String?
        let disabled: Bool?
        let envVars: [EnvironmentName]?

        /// Codex lists names, or objects with more detail.
        struct EnvironmentName: Decodable { init(from decoder: any Decoder) throws {} }

        enum CodingKeys: String, CodingKey {
            case type, command, args, env, cwd, disabled
            case envVars = "env_vars"
        }
    }

    private func entries(_ client: ClientKind) -> [String: Entry] {
        switch client {
        case .claudeCode, .cursor, .antigravity:
            struct File: Decodable { let mcpServers: [String: Entry]? }
            return (try? Data(contentsOf: file(client))).flatMap { try? JSONDecoder().decode(File.self, from: $0) }?
                .mcpServers ?? [:]
        case .codex:
            struct Listed: Decodable {
                let name: String
                let enabled: Bool
                let transport: Entry
            }
            // Codex reads its own TOML, plugins included, so only names that are in the file count.
            guard let text = try? String(contentsOf: file(client), encoding: .utf8),
                let program = ServerProcess.locate("codex", in: environment["PATH"] ?? ""),
                let output = run(program, ["mcp", "list", "--json"], environment: environment, limit: 20),
                let listed = try? JSONDecoder().decode([Listed].self, from: output)
            else { return [:] }
            let toml = TOMLText(text)
            return Dictionary(
                listed.filter { $0.enabled && toml.replacing([], in: ["mcp_servers", $0.name], with: "") != nil }
                    .map { ($0.name, $0.transport) }, uniquingKeysWith: { $1 })
        }
    }

    func servers() throws -> [ClientServer] {
        let moves = try moves()
        return ClientKind.allCases.flatMap { client in
            let entries = entries(client)
            let stdio = entries.compactMap { name, entry -> ClientServer? in
                guard let command = entry.command, entry.disabled != true else { return nil }
                return ClientServer(
                    client: client, name: name, command: ([command] + (entry.args ?? [])).joined(separator: " "),
                    caution: Self.caution(entry))
            }
            let moved = moves.filter {
                $0.client == client && entries[$0.name] != nil && entries[$0.name]?.command == nil
            }
            .map { ClientServer(client: client, name: $0.name, command: "", shared: $0.shared) }
            return (stdio + moved).sorted { $0.name < $1.name }
        }
    }

    /// Servers that act for one session or folder must stay with their client.
    private static func caution(_ entry: Entry) -> String? {
        let words = ([entry.command ?? ""] + (entry.args ?? [])).joined(separator: " ").lowercased()
        let values =
            [entry.command, entry.cwd].compactMap(\.self) + (entry.args ?? []) + Array((entry.env ?? [:]).values)
        if values.contains(where: { $0.contains("${") }) { return "it uses variables that only its client fills in" }
        if entry.envVars?.isEmpty == false { return "it gets variables from its client" }
        if let command = entry.command, command.contains("/"), !command.hasPrefix("/"), !command.hasPrefix("~") {
            return "its path depends on the folder of the session"
        }
        if entry.cwd.map({ !$0.hasPrefix("/") }) == true { return "it depends on the folder of the session" }
        let browsers = ["playwright", "puppeteer", "chrome", "browser", "computer-use"]
        if browsers.contains(where: words.contains) { return "sessions would fight over one browser or screen" }
        let folders = ["server-filesystem", "server-git", "serena", "codebase", "language-server", "lsp"]
        if folders.contains(where: words.contains) { return "it works in the folder of the session" }
        if words.contains("server-memory") || words.contains("sequential-thinking")
            || words.contains("sequentialthinking")
        {
            return "it keeps notes for one session"
        }
        return nil
    }

    func spec(_ client: ClientKind, _ name: String) -> ServerSpec? {
        guard let entry = entries(client)[name], let command = entry.command else { return nil }
        return ServerSpec(command: command, args: entry.args ?? [], env: entry.env ?? [:], cwd: entry.cwd)
    }

    // MARK: Writing

    /// Points the client at the shared server. The client's other settings for it stay.
    func move(_ client: ClientKind, _ name: String, to shared: String, url: String, isOwn: Bool = true) throws {
        let known = try moves()
        let change = { (data: Data) throws -> (Data, String)? in
            switch client {
            case .claudeCode, .cursor, .antigravity:
                guard let range = JSONText(data).value(at: ["mcpServers", name]),
                    var entry = try JSONSerialization.jsonObject(with: data[range]) as? [String: Any]
                else { return nil }
                entry = entry.filter { !Self.transportKeys.contains($0.key) }
                entry["url"] = url
                if client == .claudeCode { entry["type"] = "http" }
                let new = try JSONSerialization.data(
                    withJSONObject: entry, options: [.sortedKeys, .withoutEscapingSlashes])
                return (
                    data[..<range.lowerBound] + new + data[range.upperBound...],
                    String(decoding: data[range], as: UTF8.self)
                )
            case .codex:
                let link = String(decoding: try JSONEncoder.readable.encode(url), as: UTF8.self)
                let text = TOMLText(String(decoding: data, as: UTF8.self))
                return text.replacing(Self.transportKeys, in: ["mcp_servers", name], with: "url = \(link)")
                    .map { (Data($0.text.utf8), $0.cut) }
            }
        }
        do {
            // The original is safe on disk before the client's config changes.
            try edit(client, change) { original in
                let move = Move(
                    client: client, name: name, shared: shared, url: url, isOwn: isOwn, original: original)
                try save(known.filter { !($0.client == client && $0.name == name) } + [move])
            }
        } catch {
            try? save(known)
            throw error
        }
    }

    /// Puts back what was there, unless the user has changed the entry since. Returns whether it did.
    @discardableResult
    func restore(_ move: Move) throws -> Bool {
        let url = move.url
        var restored = true
        do {
            try edit(move.client) { data in
                switch move.client {
                case .claudeCode, .cursor, .antigravity:
                    guard let range = JSONText(data).value(at: ["mcpServers", move.name]),
                        let current = try? JSONSerialization.jsonObject(with: data[range]) as? [String: Any],
                        current["url"] as? String == url, current["command"] == nil
                    else { return nil }
                    let original = try Self.original(move, keeping: current)
                    return (data[..<range.lowerBound] + original + data[range.upperBound...], "")
                case .codex:
                    let text = TOMLText(String(decoding: data, as: UTF8.self))
                    guard let result = text.replacing(["url"], in: ["mcp_servers", move.name], with: move.original),
                        result.cut.contains("\"\(url)\"")
                    else { return nil }
                    return (Data(result.text.utf8), "")
                }
            }
        } catch is NotFound {
            restored = false
        }
        try save(try moves().filter { $0 != move })
        return restored
    }

    /// The original entry, with what the user has changed since in the settings that sharing leaves alone.
    private static func original(_ move: Move, keeping current: [String: Any]) throws -> Data {
        let text = Data(move.original.utf8)
        guard let original = try JSONSerialization.jsonObject(with: text) as? [String: Any] else { return text }
        let isTransport = { (key: String) in key == "url" || transportKeys.contains(key) }
        let before = original.filter { !isTransport($0.key) }
        let now = current.filter { !isTransport($0.key) }
        if NSDictionary(dictionary: before).isEqual(to: now) { return text }
        return try JSONSerialization.data(
            withJSONObject: original.filter { isTransport($0.key) }.merging(now) { $1 },
            options: [.sortedKeys, .withoutEscapingSlashes])
    }

    private struct NotFound: LocalizedError {
        let errorDescription: String? = "the server is no longer in the client's config"
    }

    /// Replaces a client's config in one step, unless the client writes to it at the same moment.
    private func edit(
        _ client: ClientKind, _ change: (Data) throws -> (Data, String)?,
        before prepare: (String) throws -> Void = { _ in }
    ) throws {
        let url = file(client)
        for _ in 0..<5 {
            let before = try Data(contentsOf: url)
            guard let (after, result) = try change(before) else { throw NotFound() }
            try prepare(result)
            guard try Data(contentsOf: url) == before else { continue }
            let mode = (try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) ?? 0o600
            try Paths.write(after, to: url)
            chmod(url.path, mode_t(mode))
            return
        }
        throw Failure("\(client.rawValue) keeps changing \(url.path)")
    }
}
