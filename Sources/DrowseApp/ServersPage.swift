import DrowseCore
import SwiftUI

struct ServersPage: View {
    let model: Model
    let status: Status

    private var separate: [ClientServer] { (model.clientServers ?? []).filter { $0.shared == nil } }
    private var safe: [ClientServer] { separate.filter { $0.caution == nil } }

    var body: some View {
        Hero(
            title: "One copy instead of many",
            subtitle:
                "Every session starts its own copy of each MCP server. A shared server runs once for all sessions and apps, starts when it is needed and stops when it is not."
        ) { EmptyView() }
        if !status.servers.isEmpty {
            CardGroup(title: "Shared, one copy for all") {
                let running = status.servers.filter(\.isRunning)
                Text("Running: \(running.count) of \(status.servers.count)").font(.system(size: 12))
                    .foregroundStyle(.secondary).monospacedDigit()
            } content: {
                Rows(items: status.servers) { ServerRow(server: $0, model: model) }
            }
        }
        if let problem = model.sharingNotes[""] {
            Label(problem, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(
                .orange)
        }
        if model.clientServers == nil, model.error == nil {
            ProgressView("Looking for servers in Claude Code, Codex, Cursor and Antigravity").controlSize(.small)
                .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 12)
        } else if !separate.isEmpty {
            CardGroup(title: "A copy in every session") {
                if safe.count > 1 {
                    Button("Share all \(safe.count)") { model.share(safe) }.buttonStyle(.borderedProminent)
                        .controlSize(.small).disabled(model.busy)
                }
            } content: {
                Rows(items: separate) { SeparateRow(server: $0, model: model) }
            }
            Text("Sessions that are open now switch to the shared copy after a restart.").font(.system(size: 12))
                .foregroundStyle(.secondary).padding(.horizontal, 4)
        } else if status.servers.isEmpty, model.clientServers != nil {
            Text("Claude Code, Codex, Cursor and Antigravity have no local servers in their user settings.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity)
                .padding(.top, 40)
        }
    }
}

struct ServerRow: View {
    let server: ServerStatus
    let model: Model

    private var users: [String] {
        (model.clientServers ?? []).filter { $0.shared == server.name }.map(\.client.rawValue)
    }

    var body: some View {
        Row(
            title: server.name, subtitle: state, isOpen: model.isOpen(server: server.id)
        ) {
            if server.error != nil {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            } else {
                Eye(isAsleep: !server.isRunning)
            }
        } trailing: {
            if server.isRunning { Text(memory(server.memory)).monospacedDigit().foregroundStyle(.secondary) }
        } details: {
            if let error = server.error { Explanation(error) }
            if server.isRunning {
                VStack(alignment: .leading, spacing: 5) {
                    Button("Stop now") { model.stop(server) }.disabled(model.busy || server.activeCalls > 0)
                    Explanation(
                        server.activeCalls > 0
                            ? String(localized: "It is answering a request now.")
                            : String(localized: "It starts again by itself with the next request."))
                }
            } else if server.error == nil {
                Explanation(String(localized: "It uses no memory now and starts with the next request."))
            }
            if model.clientServers != nil {
                if users.isEmpty {
                    Explanation(String(localized: "You added it in the config file of Drowse."))
                } else {
                    VStack(alignment: .leading, spacing: 5) {
                        Button("Undo sharing") { model.giveBack(server.name) }.disabled(model.busy)
                        Explanation(
                            String(
                                localized:
                                    "\(users.formatted(.list(type: .and))) will get the old settings back, and every session will start its own copy again."
                            ))
                    }
                }
            }
        }
    }

    private var state: String {
        if server.error != nil { return String(localized: "Does not start") }
        let tools = String(localized: "tools: \(server.tools)")
        return server.isRunning ? String(localized: "Running, \(tools)") : String(localized: "Asleep, \(tools)")
    }
}

/// A server that every session of its client still starts for itself.
struct SeparateRow: View {
    let server: ClientServer
    let model: Model

    var body: some View {
        Row(
            title: server.name, subtitle: subtitle, isOpen: model.isOpen(server: server.id)
        ) {
            Image(systemName: "square.on.square").font(.system(size: 13)).foregroundStyle(.secondary)
        } trailing: {
            if model.sharing == server.id {
                ProgressView().controlSize(.small)
            } else if server.caution == nil {
                Button("Share") { model.share([server]) }.disabled(model.busy)
            }
        } details: {
            if let note = model.sharingNotes[server.id] {
                Label(note, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(
                    .orange
                )
                .fixedSize(horizontal: false, vertical: true)
            }
            if let caution = server.caution {
                Explanation(String(localized: "Better keep it separate: \(NSLocalizedString(caution, comment: ""))."))
                Button("Share anyway") { model.share([server]) }.disabled(model.busy)
            } else {
                Explanation(
                    String(
                        localized:
                            "Drowse tries the server, then changes its entry in the settings of \(server.client.rawValue). “Undo sharing” puts the old entry back."
                    ))
            }
            Text(server.command).font(.system(size: 11, design: .monospaced)).foregroundStyle(.tertiary)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var subtitle: String {
        if model.sharing == server.id { return String(localized: "Trying it out") }
        if model.sharingNotes[server.id] != nil { return String(localized: "Could not be shared") }
        return server.caution == nil
            ? server.client.rawValue : String(localized: "\(server.client.rawValue), better keep it separate")
    }
}
