import Darwin
import Foundation
import MCP

/// The background service: MCP servers at `/<name>/mcp`, the control API at `/api`, and the sleeper.
public actor Daemon {
    private let paths: Paths
    private let environment: [String: String]
    private let pingTimeout: Duration
    private var config = Config()
    private var configStamp: Date?
    private var configError: String?
    private var backends: [String: Backend] = [:]
    private let sessions: Sessions
    private let clients: Clients
    private let token: String
    private var listener: HTTPListener?
    public private(set) var port: UInt16 = 0

    public init(paths: Paths, environment: [String: String]? = nil, pingTimeout: Duration = .seconds(5)) throws {
        try paths.prepare()
        self.paths = paths
        self.environment = environment ?? Self.serverEnvironment()
        self.pingTimeout = pingTimeout
        sessions = Sessions(paths: paths)
        clients = Clients(home: paths.home, ledger: paths.ledger, environment: self.environment)
        if let known = try? String(contentsOf: paths.token, encoding: .utf8), known.count >= 32 {
            token = known
        } else {
            token = (UUID().uuidString + UUID().uuidString).replacing("-", with: "").lowercased()
            try Paths.write(Data(token.utf8), to: paths.token)
        }
    }

    /// Reads the config and starts to serve. Throws when the port is taken.
    public func start(port requested: UInt16? = nil) async throws {
        config = try Config.load(paths.config)
        configStamp = modified()
        await reconcile()
        let listener = try HTTPListener(port: requested ?? config.port) { [weak self] request in
            await self?.respond(to: request) ?? HTTPResponse(statusCode: 503)
        }
        port = try await listener.start()
        self.listener = listener
        Log.write("listening on http://127.0.0.1:\(port), \(backends.count) MCP servers")
        Task { [weak self] in
            while let self {
                try? await Task.sleep(for: .seconds(2))
                await self.reloadIfChanged()
            }
        }
        Task { [weak self] in
            while let self {
                try? await Task.sleep(for: .seconds(30))
                await self.sweep()
            }
        }
        // One at a time: the first run may have many servers to ask for their tools.
        Task { [backends] in
            for backend in backends.values {
                do { try await backend.refresh() } catch {
                    Log.write("\(backend.name): \(error.localizedDescription)")
                }
            }
        }
    }

    /// Lets running calls finish, then stops every server.
    public func stop(limit: Duration = .seconds(20)) async {
        listener?.stop()
        await withTaskGroup(of: Void.self) { group in
            for backend in backends.values { group.addTask { await backend.shutdown(limit: limit) } }
        }
    }

    // MARK: Config

    private func modified() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: paths.config.resolvingSymlinksInPath().path))?[
            .modificationDate] as? Date
    }

    private func reloadIfChanged() async {
        let stamp = modified()
        guard stamp != configStamp else { return }
        configStamp = stamp
        do {
            config = try Config.load(paths.config)
            configError = nil
            await reconcile()
            Log.write("config reloaded, \(backends.count) MCP servers")
        } catch {
            configError = Self.describe(error)
            Log.write("config not reloaded: \(Self.describe(error))")
        }
    }

    private static func describe(_ error: any Error) -> String {
        guard case .dataCorrupted(let context) = error as? DecodingError else { return "\(error)" }
        return context.debugDescription
    }

    private func reconcile() async {
        var replaced: [String: Task<Void, Never>] = [:]
        for (name, backend) in backends where config.servers[name] != backend.spec {
            backends[name] = nil
            replaced[name] = Task { await backend.shutdown(limit: .seconds(60)) }
        }
        for (name, spec) in config.servers where backends[name] == nil {
            backends[name] = Backend(
                name: name, spec: spec, environment: environment, paths: paths, pingTimeout: pingTimeout,
                after: replaced[name])
        }
    }

    private func change(_ edit: (inout Config) -> Void) throws {
        // The file may have been edited since it was read.
        var new = try Config.load(paths.config)
        edit(&new)
        try new.save(paths.config)
        config = new
        configStamp = modified()
    }

    private func sweep() async { _ = await sessions.sweep(config.sleep) }

    // MARK: HTTP

    private func respond(to request: HTTPRequest) async -> HTTPResponse {
        let path = (request.path ?? "").split(separator: "/").map(String.init)
        if path.first == "api" { return await control(request, Array(path.dropFirst())) }
        guard path.count == 2, path[1] == "mcp", let backend = backends[path[0]] else {
            return HTTPResponse(statusCode: 404)
        }
        return await backend.respond(to: request)
    }

    private func control(_ request: HTTPRequest, _ path: [String]) async -> HTTPResponse {
        guard request.value(forHeader: "Authorization") == "Bearer \(token)" else {
            return HTTPResponse(statusCode: 401)
        }
        struct Target: Decodable { let id: String? }
        do {
            switch (request.method, path) {
            case ("GET", ["status"]):
                return try Self.json(await status())
            case ("POST", ["sleep"]):
                let target = try JSONDecoder().decode(Target.self, from: request.body ?? Data("{}".utf8))
                return try Self.json(await sessions.sleepNow(target.id, settings: config.sleep))
            case ("PUT", ["settings"]):
                let settings = try JSONDecoder().decode(SleepSettings.self, from: request.body ?? Data())
                try change { $0.sleep = settings }
                return try Self.json(config.sleep)
            case ("POST", _) where path.count == 3 && path[0] == "servers" && path[2] == "stop":
                guard let backend = backends[path[1]] else { return HTTPResponse(statusCode: 404) }
                return HTTPResponse(statusCode: await backend.stopNow() ? 200 : 409)
            case ("GET", ["clients"]):
                return try Self.json(try await Task.detached { [clients] in try clients.servers() }.value)
            case ("POST", ["share"]):
                return try Self.json(
                    await share(try JSONDecoder().decode(ShareRequest.self, from: request.body ?? Data())))
            case ("POST", ["unshare"]):
                return try Self.json(
                    try unshare(try JSONDecoder().decode(UnshareRequest.self, from: request.body ?? Data()).server))
            default:
                return HTTPResponse(statusCode: 404)
            }
        } catch {
            return try! Self.json(APIError(error: error.localizedDescription), code: 409)
        }
    }

    // MARK: Sharing

    /// Starts the client's server once to see that it works here, and only then changes the client's config.
    private func share(_ request: ShareRequest) async throws -> ShareResult {
        guard Config.isValid(name: request.name) else {
            throw Clients.Failure("\"\(request.name)\" cannot be a part of a URL: rename the server first")
        }
        guard
            let spec = await Task.detached(operation: { [clients] in clients.spec(request.client, request.name) }).value
        else {
            throw Clients.Failure("\(request.client.rawValue) has no stdio server \"\(request.name)\"")
        }
        let taken = config.servers
        let suffix = request.client.rawValue.lowercased().replacing(" ", with: "-")
        let same = taken.first { $0.value.runsTheSame(as: spec) }?.key
        let name = same ?? (taken[request.name] == nil ? request.name : "\(request.name)-\(suffix)")
        if same == nil {
            guard taken[name] == nil else { throw Clients.Failure("there is another server \"\(name)\"") }
            let backend = Backend(
                name: name, spec: spec, environment: environment, paths: paths, pingTimeout: pingTimeout)
            try await backend.refresh()
            if let missing = await backend.catalog?.notShared, !missing.isEmpty, request.force != true {
                await backend.discard()
                throw Clients.Failure(
                    "\(name) also has \(missing.formatted(.list(type: .and).locale(Locale(identifier: "en")))), and Drowse shares only tools"
                )
            }
            guard backends[name] == nil else {
                await backend.shutdown(limit: .zero)
                throw Clients.Failure("there is another server \"\(name)\"")
            }
            backends[name] = backend
            try change { $0.servers[name] = spec }
        }
        let isOwn = try same == nil || clients.moves().contains { $0.shared == name && $0.isOwn }
        try clients.move(request.client, request.name, to: name, url: url(name), isOwn: isOwn)
        return ShareResult(name: name, tools: await backends[name]?.catalog?.tools.count ?? 0)
    }

    /// Gives servers back to the clients they came from, and forgets those that nobody uses through Drowse.
    private func unshare(_ name: String?) throws -> [String] {
        let moves = try clients.moves().filter { name == nil || $0.shared == name }
        if let name, moves.isEmpty { throw Clients.Failure("\"\(name)\" was not taken from a client") }
        var kept: [String] = []
        for move in moves where try !clients.restore(move) {
            kept.append("\(move.client.rawValue): \(move.name) was changed since, so it stays as it is")
        }
        let gone = Set(moves.filter(\.isOwn).map(\.shared))
        for name in gone { if let backend = backends.removeValue(forKey: name) { Task { await backend.discard() } } }
        try change { $0.servers = $0.servers.filter { !gone.contains($0.key) } }
        return kept
    }

    private func url(_ name: String) -> String { "http://127.0.0.1:\(config.port)/\(name)/mcp" }

    private static func json(_ value: some Encodable, code: Int = 200) throws -> HTTPResponse {
        .data(try JSONEncoder.readable.encode(value), statusCode: code, headers: ["Content-Type": "application/json"])
    }

    private func status() async -> Status {
        var servers: [ServerStatus] = []
        for backend in backends.values { servers.append(await backend.status) }
        return Status(
            version: drowseVersion, port: port, sleep: config.sleep, sessions: await sessions.list(config.sleep),
            servers: servers.sorted { $0.name < $1.name }, memoryPressure: MemoryPressure.level,
            configError: configError)
    }

    // MARK: Environment

    /// What a server gets besides its own `env`: the environment of the user's shell, as it would from a
    /// client started in a terminal. launchd's has no Homebrew, Node or uv in its `PATH`.
    static func serverEnvironment() -> [String: String] {
        let own = ProcessInfo.processInfo.environment
        let mark = "drowse-environment"
        let output =
            run(own["SHELL"] ?? "/bin/zsh", ["-l", "-i", "-c", "echo \(mark); /usr/bin/env -0"], limit: 10) ?? Data()
        // Startup files may print something first.
        let start = output.range(of: Data("\(mark)\n".utf8), options: .backwards)?.upperBound ?? output.endIndex
        var result = own
        for entry in output[start...].split(separator: 0) {
            let parts = entry.split(separator: UInt8(ascii: "="), maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            result[String(decoding: parts[0], as: UTF8.self)] = String(decoding: parts[1], as: UTF8.self)
        }
        for name in ["PWD", "OLDPWD", "SHLVL", "_", "XPC_SERVICE_NAME", "DROWSE_HOME"] { result[name] = nil }
        var seen = Set<Substring>()
        result["PATH"] = [result["PATH"] ?? "", "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"]
            .joined(separator: ":").split(separator: ":").filter { seen.insert($0).inserted }.joined(separator: ":")
        return result
    }
}

struct APIError: Codable { let error: String }

struct ShareRequest: Codable {
    let client: ClientKind
    let name: String
    var force: Bool?
}

struct UnshareRequest: Codable { let server: String? }

public struct ShareResult: Codable, Sendable {
    public let name: String
    public let tools: Int
}
