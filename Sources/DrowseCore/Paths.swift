import Darwin
import Foundation

/// Where Drowse keeps its files. `DROWSE_HOME` moves all of them, for tests.
public struct Paths: Sendable {
    let home: URL
    public let config: URL
    public let state: URL
    public let logs: URL
    /// Claude Code's own folder, read only.
    public let claude: URL
    /// The session records of the Claude desktop app, read only.
    public let desktopSessions: URL
    /// The log of the Claude desktop app, read only.
    let desktopLog: URL

    public init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        let user = FileManager.default.homeDirectoryForCurrentUser
        if let root = environment["DROWSE_HOME"].map({ URL(fileURLWithPath: $0, isDirectory: true) }) {
            home = root
            config = root.appending(path: "config.json")
            state = root.appending(path: "state", directoryHint: .isDirectory)
            logs = root.appending(path: "logs", directoryHint: .isDirectory)
            claude = root.appending(path: "claude", directoryHint: .isDirectory)
            desktopSessions = root.appending(path: "desktop", directoryHint: .isDirectory)
            desktopLog = root.appending(path: "desktop.log")
        } else {
            home = user
            let library = home.appending(path: "Library", directoryHint: .isDirectory)
            config = home.appending(path: ".config/drowse/config.json")
            state = library.appending(path: "Application Support/Drowse", directoryHint: .isDirectory)
            logs = library.appending(path: "Logs/Drowse", directoryHint: .isDirectory)
            claude =
                environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
                ?? home.appending(path: ".claude", directoryHint: .isDirectory)
            desktopSessions = library.appending(
                path: "Application Support/Claude/claude-code-sessions", directoryHint: .isDirectory)
            desktopLog = library.appending(path: "Logs/Claude/main.log")
        }
    }

    var catalogs: URL { state.appending(path: "catalogs", directoryHint: .isDirectory) }
    public var token: URL { state.appending(path: "token") }
    var journal: URL { state.appending(path: "sessions.json") }
    var ledger: URL { state.appending(path: "moved-servers.json") }

    func prepare() throws {
        for folder in [config.deletingLastPathComponent(), state, catalogs, logs] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        chmod(state.path, 0o700)
    }

    /// Writes a file that only its owner can read, in one step.
    static func write(_ data: Data, to url: URL) throws {
        // A config that is a symlink, as in a dotfiles folder, stays one.
        let target = url.resolvingSymlinksInPath()
        let temporary = target.appendingPathExtension("tmp-\(getpid())")
        guard
            FileManager.default.createFile(
                atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600])
        else { throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path]) }
        guard rename(temporary.path, target.path) == 0 else {
            let code = errno
            try? FileManager.default.removeItem(at: temporary)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }
}

extension JSONEncoder {
    static var readable: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

extension JSONDecoder {
    static var dates: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
