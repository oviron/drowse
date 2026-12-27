import Foundation

/// Everything the menu-bar app and `drowse status` show.
public struct Status: Codable, Sendable {
    public var version: String
    public var port: UInt16
    public var sleep: SleepSettings
    public var sessions: [SessionStatus]
    public var servers: [ServerStatus]
    /// 1 is normal, 2 is a warning, 4 is critical.
    public var memoryPressure: Int
    /// What is wrong with the config file, if anything.
    public var configError: String?

    /// Bytes that sleeping sessions held before they went to sleep.
    public var saved: Int64 { sessions.filter(\.isAsleep).reduce(0) { $0 + $1.memory } }

    public init(
        version: String, port: UInt16, sleep: SleepSettings, sessions: [SessionStatus], servers: [ServerStatus],
        memoryPressure: Int, configError: String?
    ) {
        self.version = version
        self.port = port
        self.sleep = sleep
        self.sessions = sessions
        self.servers = servers
        self.memoryPressure = memoryPressure
        self.configError = configError
    }
}

public struct SessionStatus: Codable, Sendable, Identifiable, Hashable {
    /// The desktop app's session ID, or Claude Code's for a terminal session.
    public var id: String
    public var title: String
    public var folder: String
    public var isDesktop: Bool
    public var isAsleep: Bool
    /// The memory it holds, or held when it went to sleep. MCP servers it started itself are included.
    public var memory: Int64
    public var lastActivity: Date
    public var remoteControl: Bool
    public var isKeptAwake: Bool
    /// Why it would not go to sleep now.
    public var reason: StayReason?

    public init(
        id: String, title: String, folder: String, isDesktop: Bool, isAsleep: Bool, memory: Int64, lastActivity: Date,
        remoteControl: Bool, isKeptAwake: Bool, reason: StayReason?
    ) {
        self.id = id
        self.title = title
        self.folder = folder
        self.isDesktop = isDesktop
        self.isAsleep = isAsleep
        self.memory = memory
        self.lastActivity = lastActivity
        self.remoteControl = remoteControl
        self.isKeptAwake = isKeptAwake
        self.reason = reason
    }
}

public struct ServerStatus: Codable, Sendable, Identifiable, Hashable {
    public var id: String { name }
    public var name: String
    public var pid: Int32?
    public var activeCalls: Int
    public var starts: Int
    public var tools: Int
    /// Features the server has that clients do not get through Drowse.
    public var notShared: [String]
    public var error: String?
    public var memory: Int64
    public var isRunning: Bool { pid != nil }

    public init(
        name: String, pid: Int32?, activeCalls: Int, starts: Int, tools: Int, notShared: [String], error: String?,
        memory: Int64
    ) {
        self.name = name
        self.pid = pid
        self.activeCalls = activeCalls
        self.starts = starts
        self.tools = tools
        self.notShared = notShared
        self.error = error
        self.memory = memory
    }
}
