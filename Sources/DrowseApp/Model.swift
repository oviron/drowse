import AppKit
import DrowseCore
import Observation

/// What the panel shows. It asks the service only while the panel is open.
@MainActor
@Observable
final class Model {
    enum Phase { case loading, welcome, ready, failed }

    var phase = Phase.loading
    var status: Status?
    var error: String?
    var busy = false
    var clientServers: [ClientServer]?
    var sharingNotes: [String: String] = [:]
    var chosen: Set<String> = []
    var openSharing: () -> Void = {}

    private let control = Control()
    private var refreshing: Task<Void, Never>?

    /// The command-line program that comes inside the app and runs the service.
    private var program: URL? {
        Bundle.main.executableURL?.deletingLastPathComponent().appending(path: "drowse")
    }

    /// macOS runs a downloaded app from a random read-only folder until it is moved; so does a disk image.
    let isInTemporaryPlace = ["/AppTranslocation/", "/Volumes/"].contains { Bundle.main.bundlePath.contains($0) }

    func launch() async {
        guard Installation().isInstalled else {
            phase = .welcome
            return
        }
        await refresh()
        // A new version of the app brings a new service; a moved app needs its service to follow.
        if !isInTemporaryPlace, status?.version != drowseVersion || Installation().program != program?.path {
            await install()
        }
    }

    func install() async {
        guard let program, let app = Bundle.main.executableURL else { return }
        busy = true
        defer { busy = false }
        do {
            try await Task.detached { try Installation().install(program: program, app: app) }.value
            for _ in 0..<50 where await !refresh() { try await Task.sleep(for: .milliseconds(200)) }
        } catch {
            self.error = error.localizedDescription
            phase = .failed
        }
    }

    func startRefreshing() {
        guard phase != .welcome else { return }
        refreshing?.cancel()
        refreshing = Task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func stopRefreshing() { refreshing?.cancel() }

    @discardableResult
    private func refresh() async -> Bool {
        do {
            status = try await control.status()
            error = status?.configError
            phase = .ready
            return true
        } catch {
            self.error = error.localizedDescription
            phase = .failed
            return false
        }
    }

    private func perform(_ work: @escaping () async throws -> Void) {
        Task {
            busy = true
            var problem: String?
            do { try await work() } catch { problem = error.localizedDescription }
            await refresh()
            if let problem { error = problem }
            busy = false
        }
    }

    // MARK: Actions

    func change(_ edit: @escaping (inout SleepSettings) -> Void) {
        guard var settings = status?.sleep else { return }
        edit(&settings)
        status?.sleep = settings
        perform { [control] in try await control.save(settings) }
    }

    func sleep(_ session: SessionStatus? = nil) { perform { [control] in try await control.sleep(session?.id) } }

    func keepAwake(_ session: SessionStatus, _ keep: Bool) {
        change { if keep { $0.keepAwake.insert(session.id) } else { $0.keepAwake.remove(session.id) } }
    }

    func stop(_ server: ServerStatus) { perform { [control] in try await control.stop(server: server.name) } }

    func loadClientServers() async {
        do {
            let servers = try await control.clientServers()
            if clientServers == nil { chosen = Set(servers.filter { $0.shared == nil && $0.caution == nil }.map(\.id)) }
            clientServers = servers
        } catch { sharingNotes[""] = error.localizedDescription }
    }

    func shareChosen() {
        perform { [self] in
            sharingNotes = [:]
            for server in clientServers ?? [] where server.shared == nil && chosen.contains(server.id) {
                do { try await control.share(server, force: server.caution != nil) } catch {
                    sharingNotes[server.id] = error.localizedDescription
                }
                chosen.remove(server.id)
                clientServers = try await control.clientServers()
            }
        }
    }

    func giveBack(_ server: ClientServer) {
        perform { [self] in
            guard let shared = server.shared else { return }
            for note in try await control.unshare(shared) { sharingNotes[""] = note }
            clientServers = try await control.clientServers()
        }
    }

    func uninstall() {
        let alert = NSAlert()
        alert.messageText = String(localized: "Remove Drowse?")
        alert.informativeText = String(
            localized:
                "Claude Code, Codex and Cursor get their own MCP servers back. Sleeping sessions stay in Claude and open as usual. Then move Drowse to the Trash."
        )
        alert.addButton(withTitle: String(localized: "Remove")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task {
            do {
                _ = try await control.unshare()
                try await Task.detached { try Installation().uninstall() }.value
                NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                NSApp.terminate(nil)
            } catch { self.error = error.localizedDescription }
        }
    }
}
