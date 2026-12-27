import DrowseCore
import SwiftUI

struct SharingView: View {
    @Bindable var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(
                "Every session starts its own copy of each MCP server. A shared server runs once for all apps, and only while it is used."
            )
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(16)
            Divider()
            if let servers = model.clientServers {
                if servers.isEmpty {
                    ContentUnavailableView(
                        "No MCP servers to share", systemImage: "square.stack.3d.up.slash",
                        description: Text("Claude Code, Codex and Cursor have no local servers in their user settings.")
                    )
                } else {
                    list(servers)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack {
                Text(
                    model.sharingNotes[""]
                        ?? String(localized: "Open sessions keep their old servers until they restart.")
                )
                .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if model.busy { ProgressView().controlSize(.small) }
                Button("Share") { model.shareChosen() }.keyboardShortcut(.defaultAction).disabled(
                    model.busy || model.chosen.isEmpty)
            }
            .padding(12)
        }
        .frame(minWidth: 460, minHeight: 320)
    }

    private func list(_ servers: [ClientServer]) -> some View {
        List {
            ForEach(ClientKind.allCases, id: \.self) { client in
                let own = servers.filter { $0.client == client }
                if !own.isEmpty { Section(client.rawValue) { ForEach(own) { row($0) } } }
            }
        }
    }

    private func row(_ server: ClientServer) -> some View {
        HStack {
            if server.shared != nil {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Toggle(
                    server.name,
                    isOn: Binding(
                        get: { model.chosen.contains(server.id) },
                        set: { if $0 { model.chosen.insert(server.id) } else { model.chosen.remove(server.id) } })
                )
                .labelsHidden()
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(server.name)
                Group {
                    if let note = model.sharingNotes[server.id] {
                        Text(note).foregroundStyle(.orange)
                    } else if let caution = server.caution {
                        Text("Better not: \(NSLocalizedString(caution, comment: ""))").foregroundStyle(.secondary)
                    } else if server.shared == nil {
                        Text(server.command).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
                .font(.caption)
            }
            Spacer()
            if server.shared != nil {
                Button("Give back") { model.giveBack(server) }.controlSize(.small).disabled(model.busy)
            }
        }
        .padding(.vertical, 2)
    }
}
