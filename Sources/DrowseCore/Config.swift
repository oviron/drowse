import Foundation

/// `~/.config/drowse/config.json`. Every field is optional in the file.
public struct Config: Codable, Sendable, Equatable {
    public var port: UInt16 = 8770
    public var sleep = SleepSettings()
    public var servers: [String: ServerSpec] = [:]

    public init() {}

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        port = try values.decodeIfPresent(UInt16.self, forKey: .port) ?? 8770
        sleep = try values.decodeIfPresent(SleepSettings.self, forKey: .sleep) ?? SleepSettings()
        servers = try values.decodeIfPresent([String: ServerSpec].self, forKey: .servers) ?? [:]
        for name in servers.keys where !Self.isValid(name: name) {
            throw DecodingError.dataCorruptedError(
                forKey: .servers, in: values,
                debugDescription: "\"\(name)\" is not a server name: use letters, digits, \"-\", \"_\" and \".\"")
        }
    }

    static func isValid(name: String) -> Bool {
        name.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]{0,63}/) != nil && name != "api"
    }

    public static func load(_ url: URL) throws -> Config {
        guard FileManager.default.fileExists(atPath: url.path) else { return Config() }
        return try JSONDecoder().decode(Config.self, from: Data(contentsOf: url))
    }

    public func save(_ url: URL) throws {
        try Paths.write(JSONEncoder.readable.encode(self), to: url)
    }
}

public struct SleepSettings: Codable, Sendable, Equatable {
    /// Off until the user turns it on.
    public var enabled = false
    /// Minutes a session must sit untouched.
    public var minutes = 30
    /// Whether sessions with Remote Control on may sleep. A sleeping one cannot be reached from a phone.
    public var remoteControl = true
    /// Session IDs that never sleep.
    public var keepAwake: Set<String> = []

    public init() {}

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        minutes = max(SleepRule.minimumMinutes, try values.decodeIfPresent(Int.self, forKey: .minutes) ?? 30)
        remoteControl = try values.decodeIfPresent(Bool.self, forKey: .remoteControl) ?? true
        keepAwake = try values.decodeIfPresent(Set<String>.self, forKey: .keepAwake) ?? []
    }
}

/// How to run one stdio MCP server.
public struct ServerSpec: Codable, Sendable, Equatable {
    public var command: String
    public var args: [String]
    public var env: [String: String]
    public var cwd: String?
    /// Seconds without calls after which the process stops.
    public var idle: Double
    /// Seconds after which a call is given up.
    public var timeout: Double
    /// Seconds a server that was told to stop has to finish its work.
    public var grace: Double
    /// Run one call at a time.
    public var serial: Bool
    /// Files or folders whose changes restart the server, besides its command and script.
    public var watch: [String]

    private enum CodingKeys: String, CodingKey {
        case command, args, env, cwd, idle, timeout, grace, serial, watch
    }

    public init(
        command: String, args: [String] = [], env: [String: String] = [:], cwd: String? = nil, idle: Double = 600,
        timeout: Double = 900, grace: Double = 4, serial: Bool = false, watch: [String] = []
    ) {
        self.command = command
        self.args = args
        self.env = env
        self.cwd = cwd
        self.idle = idle
        self.timeout = timeout
        self.grace = grace
        self.serial = serial
        self.watch = watch
    }

    func runsTheSame(as other: ServerSpec) -> Bool {
        command == other.command && args == other.args && env == other.env && cwd == other.cwd
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            command: try values.decode(String.self, forKey: .command),
            args: try values.decodeIfPresent([String].self, forKey: .args) ?? [],
            env: try values.decodeIfPresent([String: String].self, forKey: .env) ?? [:],
            cwd: try values.decodeIfPresent(String.self, forKey: .cwd),
            idle: try values.decodeIfPresent(Double.self, forKey: .idle) ?? 600,
            timeout: try values.decodeIfPresent(Double.self, forKey: .timeout) ?? 900,
            grace: try values.decodeIfPresent(Double.self, forKey: .grace) ?? 4,
            serial: try values.decodeIfPresent(Bool.self, forKey: .serial) ?? false,
            watch: try values.decodeIfPresent([String].self, forKey: .watch) ?? [])
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(command, forKey: .command)
        if !args.isEmpty { try values.encode(args, forKey: .args) }
        if !env.isEmpty { try values.encode(env, forKey: .env) }
        try values.encodeIfPresent(cwd, forKey: .cwd)
        if idle != 600 { try values.encode(idle, forKey: .idle) }
        if timeout != 900 { try values.encode(timeout, forKey: .timeout) }
        if grace != 4 { try values.encode(grace, forKey: .grace) }
        if serial { try values.encode(serial, forKey: .serial) }
        if !watch.isEmpty { try values.encode(watch, forKey: .watch) }
    }
}
