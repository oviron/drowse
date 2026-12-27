import Foundation

/// The launchd agents that run the service, and the menu-bar app if there is one, at login.
public struct Installation: Sendable {
    public static let service = "io.github.oviron.drowse"
    public static let menu = "io.github.oviron.drowse.menu"

    private let paths: Paths
    private let agents: URL

    public init(paths: Paths = Paths()) {
        self.paths = paths
        agents = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/LaunchAgents")
    }

    public var isInstalled: Bool { FileManager.default.fileExists(atPath: file(Self.service).path) }

    /// The program that the installed service runs.
    public var program: String? {
        let list =
            (try? Data(contentsOf: file(Self.service)))
            .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any]
        return (list?["ProgramArguments"] as? [String])?.first
    }

    private func file(_ label: String) -> URL { agents.appending(path: "\(label).plist") }

    /// - Parameter app: the executable of the menu-bar app, to open at login.
    public func install(program: URL, app: URL?) throws {
        try paths.prepare()
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        let log = paths.logs.appending(path: "drowse.log").path
        try load(
            Self.service,
            [
                "ProgramArguments": [program.path, "serve"], "RunAtLoad": true, "KeepAlive": true,
                "ProcessType": "Interactive", "ExitTimeOut": 30, "StandardErrorPath": log, "Umask": 0o077,
            ])
        // The app is open already when it installs the service, so its agent only waits for the next login.
        if let app {
            try write(Self.menu, ["ProgramArguments": [app.path], "RunAtLoad": true, "ProcessType": "Interactive"])
        }
    }

    /// Stops the service and removes everything but the config. Servers must be given back first.
    public func uninstall() throws {
        for label in [Self.service, Self.menu] {
            // Unloading the menu-bar app would end the program that asks for it.
            if label == Self.service { launchctl("bootout", "gui/\(getuid())/\(label)") }
            try? FileManager.default.removeItem(at: file(label))
        }
        try? FileManager.default.removeItem(at: paths.state)
        try? FileManager.default.removeItem(at: paths.logs)
    }

    private func write(_ label: String, _ properties: [String: Any]) throws {
        let list = properties.merging(["Label": label]) { $1 }
        try PropertyListSerialization.data(fromPropertyList: list, format: .xml, options: 0).write(
            to: file(label), options: .atomic)
    }

    private func load(_ label: String, _ properties: [String: Any]) throws {
        launchctl("bootout", "gui/\(getuid())/\(label)")
        try write(label, properties)
        // launchd needs a moment to forget the old one.
        for _ in 0..<60 {
            if launchctl("bootstrap", "gui/\(getuid())", file(label).path) { return }
            Thread.sleep(forTimeInterval: 0.5)
        }
        throw CocoaError(
            .executableLoad, userInfo: [NSLocalizedDescriptionKey: "launchd did not accept \(file(label).path)"])
    }

    @discardableResult
    private func launchctl(_ arguments: String...) -> Bool { run("/bin/launchctl", arguments, limit: 40) != nil }
}
