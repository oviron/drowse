import AppKit
import DrowseCore
import Observation
import SwiftUI

/// What the panel shows. It asks the service only while the panel is open.
@MainActor
@Observable
final class Model {
    enum Phase { case loading, welcome, ready, failed }
    enum Page { case sessions, servers }

    var phase = Phase.loading
    var status: Status?
    /// Why the last action failed, or why the service does not answer.
    var error: String?
    /// One action at a time: two of them could overwrite each other's changes.
    private(set) var busy = false
    private(set) var page = Page.sessions
    /// The rows that show their details.
    var openSession: String?
    var openServer: String?
    var clientServers: [ClientServer]?
    /// What went wrong, by server; under "" what concerns all of them.
    var sharingNotes: [String: String] = [:]
    /// The server that is being tried out.
    var sharing: String?
    var close: () -> Void = {}
    var theme = Theme.chosen {
        didSet {
            Theme.chosen = theme
            applyTheme(theme)
        }
    }
    var language = Language.chosen {
        didSet {
            guard language != oldValue else { return }
            Language.chosen = language
            NSApp.restart()
        }
    }
    var applyTheme: (Theme) -> Void = { _ in }

    private let control = Control()
    private var refreshing: Task<Void, Never>?
    /// The shared servers there were when the servers of the clients were read.
    var clientServersReadFor: [String]?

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
        guard !busy, let program, let app = Bundle.main.executableURL else { return }
        busy = true
        defer { busy = false }
        error = nil
        do {
            try await Task.detached { try Installation().install(program: program, app: app) }.value
            for _ in 0..<50 where await !refresh() { try await Task.sleep(for: .milliseconds(200)) }
        } catch {
            self.error = error.localizedDescription
            phase = .failed
        }
    }

    func panelOpens() {
        page = .sessions
        if !busy { error = nil }
        refreshing?.cancel()
        refreshing = Task {
            while !Task.isCancelled {
                if phase != .welcome { await refresh() }
                if page == .servers { await loadClientServers() }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func panelCloses() { refreshing?.cancel() }

    func show(_ page: Page) {
        self.page = page
        guard page == .servers else { return }
        clientServersReadFor = nil
        Task { await loadClientServers() }
    }

    @discardableResult
    private func refresh() async -> Bool {
        do {
            status = try await control.status()
            if phase == .failed { error = nil }
            phase = .ready
            return true
        } catch {
            // The panel was closed during the request; the service is fine.
            if Task.isCancelled { return false }
            self.error = error.localizedDescription
            phase = .failed
            return false
        }
    }

    private func perform(_ work: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        error = nil
        Task {
            var problem: String?
            do { try await work() } catch { problem = error.localizedDescription }
            await refresh()
            if let problem { error = problem }
            busy = false
        }
    }

    // MARK: Actions

    func change(_ edit: @escaping (inout SleepSettings) -> Void) {
        guard !busy, var settings = status?.sleep else { return }
        edit(&settings)
        status?.sleep = settings
        perform { [control] in try await control.save(settings) }
    }

    func sleep(_ session: SessionStatus? = nil) { perform { [control] in try await control.sleep(session?.id) } }

    func keepAwake(_ session: SessionStatus, _ keep: Bool) {
        change { if keep { $0.keepAwake.insert(session.id) } else { $0.keepAwake.remove(session.id) } }
    }

    func stop(_ server: ServerStatus) { perform { [control] in try await control.stop(server: server.name) } }

    func isOpen(_ session: SessionStatus) -> Binding<Bool> {
        Binding(get: { self.openSession == session.id }, set: { self.openSession = $0 ? session.id : nil })
    }

    func isOpen(server id: String) -> Binding<Bool> {
        Binding(get: { self.openServer == id }, set: { self.openServer = $0 ? id : nil })
    }

    func openInClaude(_ session: SessionStatus) {
        guard let link = URL(string: "claude://claude.ai/epitaxy/\(session.id)") else { return }
        NSWorkspace.shared.open(link)
        close()
    }

    /// Reads them again only when the shared servers have changed: it takes a moment.
    private func loadClientServers() async {
        guard !busy, let names = status?.servers.map(\.name), names != clientServersReadFor else { return }
        clientServersReadFor = names
        do {
            let servers = try await control.clientServers()
            // An action that began meanwhile knows better.
            if !busy { clientServers = servers }
        } catch { self.error = error.localizedDescription }
    }

    func share(_ servers: [ClientServer]) {
        perform { [self] in
            defer { sharing = nil }
            for server in servers {
                sharing = server.id
                sharingNotes[server.id] = nil
                do { try await control.share(server, force: server.caution != nil) } catch {
                    sharingNotes[server.id] = error.localizedDescription
                    openServer = server.id
                }
                clientServers = try await control.clientServers()
            }
        }
    }

    func giveBack(_ server: String) {
        perform { [self] in
            sharingNotes[""] = nil
            for note in try await control.unshare(server) { sharingNotes[""] = note }
            clientServers = try await control.clientServers()
        }
    }

    func uninstall() {
        let alert = NSAlert()
        alert.messageText = String(localized: "Remove Drowse?")
        alert.informativeText = String(
            localized:
                "Claude Code, Codex, Cursor and Antigravity get their own MCP servers back. Sleeping sessions stay in Claude and open as usual. Then move Drowse to the Trash."
        )
        alert.addButton(withTitle: String(localized: "Remove")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.window.appearance = theme.appearance
        guard alert.runModal() == .alertFirstButtonReturn, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                _ = try await control.unshare()
                try await Task.detached { try Installation().uninstall() }.value
                NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                NSApp.terminate(nil)
            } catch { self.error = error.localizedDescription }
        }
    }
}
