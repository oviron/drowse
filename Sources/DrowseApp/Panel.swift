import DrowseCore
import SwiftUI

func memory(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .memory)) }

struct Panel: View {
    @Bindable var model: Model
    @State var showsServers = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch model.phase {
            case .loading: ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(40)
            case .welcome: Welcome(model: model)
            case .failed: failure
            case .ready: if let status = model.status { content(status) }
            }
        }
        .frame(width: 360)
    }

    private var failure: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("The service is not running").font(.headline)
            if let error = model.error { Text(error).font(.callout).foregroundStyle(.secondary) }
            HStack {
                Button("Start again") { Task { await model.install() } }.disabled(model.busy)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(16)
    }

    // MARK: Main content

    @ViewBuilder
    private func content(_ status: Status) -> some View {
        let ready = status.sessions.filter { !$0.isAsleep && $0.reason == nil }
        header(status, ready).padding([.horizontal, .top], 16).padding(.bottom, 12)
        controls(status).padding(.horizontal, 16).padding(.bottom, 12)
        if let error = model.error {
            Label(error, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                .padding(.horizontal, 16).padding(.bottom, 10)
        }
        Divider()
        if status.sessions.isEmpty {
            Text("No Claude sessions are running.").font(.callout).foregroundStyle(.secondary).padding(16)
        } else {
            ScrollView {
                VStack(spacing: 0) { ForEach(status.sessions) { SessionRow(session: $0, model: model) } }.padding(
                    .vertical, 6)
            }
            .frame(height: min(CGFloat(status.sessions.count) * SessionRow.height + 12, 310))
        }
        Divider()
        servers(status)
        Divider()
        footer(status).padding(.horizontal, 16).padding(.vertical, 9)
    }

    private func header(_ status: Status, _ ready: [SessionStatus]) -> some View {
        let asleep = status.sessions.count { $0.isAsleep }
        let idle = ready.reduce(0) { $0 + $1.memory }
        return HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(memory(asleep > 0 || idle == 0 ? status.saved : idle))
                    .font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                Group {
                    if asleep > 0 || idle == 0 {
                        Text("freed, sessions asleep: \(asleep)")
                    } else {
                        Text("held by idle sessions: \(ready.count)")
                    }
                }
                .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if !ready.isEmpty {
                Button("Sleep now") { model.sleep() }.controlSize(.large).disabled(model.busy)
                    .help("Put every idle session to sleep")
            }
        }
    }

    private func controls(_ status: Status) -> some View {
        HStack(spacing: 6) {
            Toggle(isOn: Binding(get: { status.sleep.enabled }, set: { on in model.change { $0.enabled = on } })) {
                Text("Sleep when idle for")
            }
            .toggleStyle(.switch).controlSize(.small)
            Picker(
                "Idle time",
                selection: Binding(get: { status.sleep.minutes }, set: { new in model.change { $0.minutes = new } })
            ) {
                ForEach(Set([15, 30, 60, 120, status.sleep.minutes]).sorted(), id: \.self) { minutes in
                    Text(
                        Duration.seconds(minutes * 60).formatted(
                            .units(allowed: [.hours, .minutes], width: .abbreviated))
                    ).tag(minutes)
                }
            }
            .labelsHidden().fixedSize().controlSize(.small)
            Spacer()
        }
    }

    private func servers(_ status: Status) -> some View {
        let running = status.servers.filter(\.isRunning)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                showsServers.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.caption2.bold()).rotationEffect(
                        .degrees(showsServers ? 90 : 0)
                    ).foregroundStyle(.secondary)
                    Text("MCP servers")
                    Spacer()
                    Group {
                        if status.servers.isEmpty {
                            Text("none shared")
                        } else if running.isEmpty {
                            Text("all \(status.servers.count) asleep")
                        } else {
                            Text(
                                "\(running.count) of \(status.servers.count) running, \(memory(running.reduce(0) { $0 + $1.memory }))"
                            )
                        }
                    }
                    .foregroundStyle(.secondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).padding(.horizontal, 16).padding(.vertical, 11)
            if showsServers {
                ScrollView {
                    VStack(spacing: 0) { ForEach(status.servers) { ServerRow(server: $0, model: model) } }
                }
                .frame(height: min(CGFloat(status.servers.count) * 26, 208))
                Button("Share servers of other apps…") { model.openSharing() }
                    .buttonStyle(.link).padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 11)
            }
        }
    }

    private func footer(_ status: Status) -> some View {
        HStack {
            Text("Drowse \(status.version)").font(.caption).foregroundStyle(.tertiary)
            Spacer()
            Menu {
                Toggle(
                    "Sessions with Remote Control may sleep",
                    isOn: Binding(
                        get: { status.sleep.remoteControl }, set: { on in model.change { $0.remoteControl = on } }))
                Divider()
                Button("Share MCP servers…") { model.openSharing() }
                Link("New versions", destination: URL(string: "https://github.com/oviron/drowse/releases")!)
                Link("Help", destination: URL(string: "https://github.com/oviron/drowse#readme")!)
                Divider()
                Button("Remove Drowse…") { model.uninstall() }
                Button("Hide this icon until login") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "gearshape")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Settings")
        }
    }
}

struct Welcome: View {
    let model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Let idle sessions sleep").font(.title2.bold())
            point(
                true,
                "Claude sessions you left alone end their process and free its memory. They stay in the sidebar and continue when you open them."
            )
            point(
                false, "Sessions that work, wait for an answer, run a command or are open on screen are never touched.")
            Text("Nothing sleeps until you turn it on. Drowse runs in the background and starts at login.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error = model.error { Text(error).font(.caption).foregroundStyle(.orange) }
            if model.isInTemporaryPlace {
                Label(
                    "Move Drowse to the Applications folder first, then open it again.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.callout).foregroundStyle(.orange)
            }
            Button {
                Task { await model.install() }
            } label: {
                Group { if model.busy { ProgressView().controlSize(.small) } else { Text("Start Drowse") } }.frame(
                    maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large).disabled(model.busy || model.isInTemporaryPlace)
        }
        .padding(18)
    }

    private func point(_ asleep: Bool, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Eye(isAsleep: asleep).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SessionRow: View {
    static let height: CGFloat = 42
    let session: SessionStatus
    let model: Model
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            Eye(isAsleep: session.isAsleep)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.title).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if isHovered, !session.isAsleep, session.reason == nil {
                Button("Sleep") { model.sleep(session) }.controlSize(.small).disabled(model.busy)
            } else {
                Text(memory(session.memory)).font(.callout).monospacedDigit()
                    .foregroundStyle(session.isAsleep ? .tertiary : .secondary).strikethrough(session.isAsleep)
            }
        }
        .padding(.horizontal, 16).frame(height: Self.height)
        .background(isHovered ? Color.primary.opacity(0.06) : .clear)
        .contentShape(.rect).onHover { isHovered = $0 }
        .help(session.folder)
        .contextMenu {
            if !session.isAsleep { Button("Sleep") { model.sleep(session) }.disabled(session.reason != nil) }
            Toggle("Never sleep", isOn: Binding(get: { session.isKeptAwake }, set: { model.keepAwake(session, $0) }))
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        if session.isAsleep { return String(localized: "Asleep. Open it in Claude to continue") }
        switch session.reason {
        case nil:
            return String(localized: "Idle, used \(session.lastActivity.formatted(.relative(presentation: .numeric)))")
        case .working: return String(localized: "Working")
        case .waitingForYou: return String(localized: "Waits for your answer")
        case .runningCommand: return String(localized: "Runs a command in the background")
        case .scheduledWork: return String(localized: "Has set itself an alarm")
        case .recentlyUsed, .justStarted: return String(localized: "Used a short time ago")
        case .openNow: return String(localized: "Open on screen")
        case .keptAwake: return String(localized: "Never sleeps, as you chose")
        case .heldByApp: return String(localized: "Claude needs it running")
        case .remoteControl: return String(localized: "Awake for Remote Control")
        case .terminal: return String(localized: "In a terminal, only you can close it")
        case .unknown: return String(localized: "State not known, left alone")
        }
    }
}

struct ServerRow: View {
    let server: ServerStatus
    let model: Model
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            if server.error != nil {
                Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange).frame(
                    width: 16)
            } else {
                Eye(isAsleep: !server.isRunning)
            }
            Text(server.name).lineLimit(1)
            Spacer()
            if isHovered, server.isRunning, server.activeCalls == 0 {
                Button("Stop") { model.stop(server) }.controlSize(.mini)
            } else {
                Text(server.isRunning ? memory(server.memory) : String(localized: "tools: \(server.tools)"))
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16).frame(height: 26).contentShape(.rect).onHover { isHovered = $0 }
        .help(server.error ?? "")
        .accessibilityElement(children: .combine)
    }
}
