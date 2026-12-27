#if DEBUG
    import AppKit
    import DrowseCore
    import SwiftUI

    /// Looks active, so that controls have their colours.
    private final class ActiveWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
        @objc func hasKeyAppearance() -> Bool { true }
        @objc func hasMainAppearance() -> Bool { true }
    }

    /// `DrowseApp --render <panel|session|servers|server|welcome> <light|dark> <file.png>` draws a view with made-up data.
    @MainActor
    enum Screenshot {
        static func render(_ arguments: [String]) {
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            app.appearance = NSAppearance(named: arguments[1] == "light" ? .aqua : .darkAqua)
            let model = Model()
            model.phase = arguments[0] == "welcome" ? .welcome : .ready
            model.status = sample
            model.clientServers = clientServers
            switch arguments[0] {
            case "session": model.openSession = "Release notes for 2.4"
            case "servers": model.show(.servers)
            case "server":
                model.show(.servers)
                model.openServer = "github"
            default: break
            }
            // Otherwise the page asks the service and shows the servers of this Mac.
            model.clientServersReadFor = sample.servers.map(\.name)
            let host = NSHostingView(
                rootView: Panel(model: model).environment(\.controlActiveState, .key).clipShape(.rect(cornerRadius: 14))
            )
            let window = ActiveWindow(
                contentRect: .init(x: 0, y: 0, width: Panel.width, height: 600), styleMask: .borderless,
                backing: .buffered,
                defer: false)
            window.backgroundColor = .clear
            window.isOpaque = false
            window.contentView = host
            for _ in 0..<8 {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                window.setContentSize(host.fittingSize)
            }
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width * 2), pixelsHigh: Int(host.bounds.height * 2),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0)!
            bitmap.size = host.bounds.size
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: arguments[2]))
        }

        private static func session(
            _ title: String, _ megabytes: Int64, asleep: Bool = false, _ reason: StayReason? = nil
        ) -> SessionStatus {
            SessionStatus(
                id: title, title: title, folder: "/Users/me/code", isDesktop: true, isAsleep: asleep,
                memory: megabytes << 20,
                lastActivity: Date().addingTimeInterval(-47 * 60), remoteControl: false,
                isKeptAwake: reason == .keptAwake, reason: reason)
        }

        private static func server(_ name: String, _ tools: Int, _ megabytes: Int64 = 0) -> ServerStatus {
            ServerStatus(
                name: name, pid: megabytes > 0 ? 1 : nil, activeCalls: 0, starts: 1, tools: tools, notShared: [],
                error: nil,
                memory: megabytes << 20)
        }

        private static var sample: Status {
            var sleep = SleepSettings()
            sleep.enabled = true
            return Status(
                version: drowseVersion, port: 8770, sleep: sleep,
                sessions: [
                    session("Refactor the payment form", 812, .working), session("Why is CI slow?", 540, .openNow),
                    session("Nightly import", 468, .scheduledWork), session("Release notes for 2.4", 624),
                    session("Fix flaky login test", 903, asleep: true),
                    session("Explore the new API", 688, asleep: true),
                    session("Database migration plan", 571, asleep: true),
                ],
                servers: [
                    server("figma", 14), server("github", 40, 61),
                ],
                memoryPressure: 1, configError: nil)
        }

        private static var clientServers: [ClientServer] {
            func make(
                _ client: ClientKind, _ name: String, _ command: String, _ shared: String? = nil,
                _ caution: String? = nil
            ) -> ClientServer {
                ClientServer(client: client, name: name, command: command, shared: shared, caution: caution)
            }
            return [
                make(.claudeCode, "github", "", "github"),
                make(.claudeCode, "linear", "npx -y linear-mcp"),
                make(.codex, "github", "", "github"),
                make(.codex, "stripe", "npx -y @stripe/mcp"),
                make(.antigravity, "github", "", "github"),
                make(.antigravity, "postgres", "npx -y postgres-mcp"),
                make(
                    .cursor, "filesystem", "npx -y @modelcontextprotocol/server-filesystem", nil,
                    "it works in the folder of the session"),
            ]
        }
    }
#endif
