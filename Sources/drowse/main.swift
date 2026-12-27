import DrowseCore
import Foundation

let help = """
    Idle Claude Code sessions go to sleep. MCP servers are shared and run only when needed.

      drowse status [--json]          sessions, servers and their memory
      drowse sleep <session> | --all  put sessions to sleep now
      drowse auto on | off            put idle sessions to sleep automatically
             [--after <minutes>]        how long a session must be idle (15 or more, 30 by default)
             [--remote-control on|off]  whether sessions with Remote Control may sleep
      drowse keep <session>           never put a session to sleep
      drowse unkeep <session>         let it sleep again

      drowse servers                  MCP servers of Claude Code, Codex, Cursor and Antigravity
      drowse share <server>... | --all [--client <name>] [--force]
                                      run servers through Drowse and point the client at them
      drowse unshare <server> | --all give servers back to the client
      drowse stop <server>            stop a running server until its next call

      drowse install                  run the service now and at every login
      drowse uninstall                give all servers back and remove the service
      drowse serve                    run the service in this terminal
      drowse version

    A session is named by its ID, the start of it, or its title.
    Config: ~/.config/drowse/config.json
    """

struct Usage: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = "\(text)\nSee \"drowse help\"." }
}

func megabytes(_ bytes: Int64) -> String { "\(bytes >> 20) MB" }

func explain(_ reason: StayReason) -> String {
    switch reason {
    case .working: "working"
    case .waitingForYou: "waits for your answer"
    case .runningCommand: "runs a command in the background"
    case .scheduledWork: "has set itself an alarm"
    case .recentlyUsed: "used a short time ago"
    case .justStarted: "started a short time ago"
    case .openNow: "open on screen"
    case .keptAwake: "kept awake by you"
    case .heldByApp: "started remotely or on a schedule, so Claude needs it running"
    case .remoteControl: "Remote Control is on"
    case .terminal: "in a terminal, where only you can close it"
    case .unknown: "its state is not known"
    }
}

func show(_ status: Status) {
    let awake = status.sessions.filter { !$0.isAsleep }
    let asleep = status.sessions.filter(\.isAsleep)
    print("Sessions: \(awake.count) awake, \(asleep.count) asleep, \(megabytes(status.saved)) saved")
    print(status.sleep.enabled ? "Idle sessions sleep after \(status.sleep.minutes) minutes" : "Automatic sleep is off")
    for session in status.sessions {
        let state = session.isAsleep ? "asleep" : session.reason.map(explain) ?? "idle, can sleep"
        print(
            "  \(session.id.suffix(8))  \(megabytes(session.memory).leftPadded(8))  \(session.title.prefix(48)) – \(state)"
        )
    }
    print("\nMCP servers: \(status.servers.filter(\.isRunning).count) of \(status.servers.count) running")
    for server in status.servers {
        let state = server.error ?? (server.isRunning ? megabytes(server.memory) : "not running")
        print("  \(server.name) – \(server.tools) tools, \(state)")
    }
    if let error = status.configError {
        print("\nThe config file has an error, so the old settings are in use:\n  \(error)")
    }
}

extension String {
    func leftPadded(_ width: Int) -> String { String(repeating: " ", count: max(0, width - count)) + self }
}

func find(_ text: String, in sessions: [SessionStatus]) throws -> SessionStatus {
    let found = sessions.filter {
        $0.id == text || $0.id.hasSuffix(text) || $0.id.replacing("local_", with: "").hasPrefix(text)
            || $0.title.localizedCaseInsensitiveContains(text)
    }
    guard let first = found.first else { throw Usage("There is no session \"\(text)\".") }
    guard found.count == 1 else { throw Usage("\"\(text)\" fits \(found.count) sessions.") }
    return first
}

/// Takes `--name value` out of the arguments.
func option(_ name: String, _ arguments: inout [String]) throws -> String? {
    guard let index = arguments.firstIndex(of: name) else { return nil }
    guard index + 1 < arguments.count else { throw Usage("\(name) needs a value.") }
    defer { arguments.removeSubrange(index...index + 1) }
    return arguments[index + 1]
}

func flag(_ name: String, _ arguments: inout [String]) -> Bool {
    guard let index = arguments.firstIndex(of: name) else { return false }
    arguments.remove(at: index)
    return true
}

func onOff(_ text: String?) throws -> Bool {
    guard let text, ["on", "off"].contains(text) else { throw Usage("Say \"on\" or \"off\".") }
    return text == "on"
}

func serve() async throws {
    let daemon = try Daemon(paths: Paths())
    try await daemon.start()
    let signals = [SIGTERM, SIGINT].map { number in
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler {
            Task {
                await daemon.stop()
                exit(0)
            }
        }
        source.resume()
        return source
    }
    while !signals.isEmpty { try await Task.sleep(for: .seconds(86400)) }
}

func command(_ name: String, _ given: [String]) async throws {
    var arguments = given
    let control = Control()
    switch name {
    case "help", "--help", "-h": print(help)
    case "version", "--version": print(drowseVersion)
    case "serve": try await serve()

    case "status":
        let json = flag("--json", &arguments)
        let status = try await control.status()
        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            print(String(decoding: try encoder.encode(status), as: UTF8.self))
        } else {
            show(status)
        }

    case "sleep":
        guard let target = arguments.first else {
            throw Usage("Which session? Use --all for every one that can sleep.")
        }
        let id = target == "--all" ? nil : try find(target, in: await control.status().sessions).id
        let slept = try await control.sleep(id)
        for session in slept { print("Asleep: \(session.title), \(megabytes(session.memory))") }
        if slept.isEmpty { print("No session can sleep now.") }

    case "auto":
        var settings = try await control.status().sleep
        if let minutes = try option("--after", &arguments) {
            guard let number = Int(minutes), number >= SleepRule.minimumMinutes else {
                throw Usage("--after needs \(SleepRule.minimumMinutes) minutes or more.")
            }
            settings.minutes = number
        }
        if let value = try option("--remote-control", &arguments) { settings.remoteControl = try onOff(value) }
        settings.enabled = try onOff(arguments.first)
        try await control.save(settings)
        print(settings.enabled ? "Idle sessions sleep after \(settings.minutes) minutes." : "Automatic sleep is off.")

    case "keep", "unkeep":
        guard let target = arguments.first else { throw Usage("Which session?") }
        let status = try await control.status()
        let session = try find(target, in: status.sessions)
        var settings = status.sleep
        if name == "keep" { settings.keepAwake.insert(session.id) } else { settings.keepAwake.remove(session.id) }
        try await control.save(settings)
        print("\(session.title): \(name == "keep" ? "stays awake" : "may sleep")")

    case "servers":
        for server in try await control.clientServers() {
            let state =
                server.shared.map { "shared as \($0)" } ?? server.caution.map { "better not shared: \($0)" }
                ?? "can be shared"
            print("\(server.client.rawValue): \(server.name) – \(state)")
        }

    case "share":
        let force = flag("--force", &arguments)
        let all = flag("--all", &arguments)
        let client = try option("--client", &arguments)?.lowercased()
        let known = try await control.clientServers().filter {
            $0.shared == nil && (client == nil || $0.client.rawValue.lowercased().contains(client!))
        }
        guard all || !arguments.isEmpty else { throw Usage("Which server?") }
        for name in arguments where !known.contains(where: { $0.name == name }) {
            throw Usage("No client has a server \"\(name)\" that is not shared yet.")
        }
        var failed = false
        for server in known where all ? server.caution == nil : arguments.contains(server.name) {
            if let caution = server.caution, !force {
                print(
                    "\(server.client.rawValue): \(server.name) – skipped, \(caution). Use --force to share it anyway.")
                failed = true
                continue
            }
            do {
                let result = try await control.share(server, force: force)
                print("\(server.client.rawValue): \(server.name) – shared as \(result.name), \(result.tools) tools")
            } catch {
                print("\(server.client.rawValue): \(server.name) – not shared, \(error.localizedDescription)")
                failed = true
            }
        }
        print("Sessions that are open now use the old servers until they are restarted.")
        if failed { exit(1) }

    case "unshare":
        guard let target = arguments.first else { throw Usage("Which server? Use --all for every one.") }
        for note in try await control.unshare(target == "--all" ? nil : target) { print(note) }
        print("Given back. Restart open sessions.")

    case "stop":
        guard let target = arguments.first else { throw Usage("Which server?") }
        try await control.stop(server: target)

    case "install":
        let program = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0])
            .resolvingSymlinksInPath()
        let app = program.deletingLastPathComponent().appending(path: "DrowseApp")
        try Installation().install(
            program: program, app: FileManager.default.isExecutableFile(atPath: app.path) ? app : nil)
        print("Drowse runs, and will start at login.")

    case "uninstall":
        let installation = Installation()
        do {
            for note in try await control.unshare() { print(note) }
        } catch is Control.NotRunning where !Clients.hasMoves(Paths()) {}
        try installation.uninstall()
        print("Removed. Your config is still at ~/.config/drowse.")

    default: throw Usage("There is no command \"\(name)\".")
    }
}

do {
    setvbuf(stdout, nil, _IOLBF, 0)
    try await command(CommandLine.arguments.dropFirst().first ?? "status", Array(CommandLine.arguments.dropFirst(2)))
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(1)
}
