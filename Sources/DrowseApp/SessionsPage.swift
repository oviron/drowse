import AppKit
import DrowseCore
import SwiftUI

/// Whole megabytes, so that the numbers do not tremble.
func memory(_ bytes: Int64) -> String {
    let megabyte: Int64 = 1 << 20
    let steady = bytes < 1 << 30 ? (bytes + megabyte / 2) / megabyte * megabyte : bytes
    return steady.formatted(.byteCount(style: .memory))
}

private func minutes(_ count: Int) -> String {
    Duration.seconds(count * 60).formatted(
        .units(allowed: [.days, .hours, .minutes], width: .abbreviated, maximumUnitCount: 2))
}

struct SessionsPage: View {
    let model: Model
    let status: Status

    private var ready: [SessionStatus] { status.sessions.filter { !$0.isAsleep && $0.reason == nil } }
    private var asleep: [SessionStatus] { status.sessions.filter(\.isAsleep) }
    /// By title: sorted by activity, working sessions would keep changing places.
    private var awake: [SessionStatus] {
        status.sessions.filter { !$0.isAsleep && $0.reason != nil }
            .sorted { ($0.title, $0.id) < ($1.title, $1.id) }
    }

    var body: some View {
        summary
        settings
        if status.sessions.isEmpty {
            Text("No Claude sessions are running.").foregroundStyle(.secondary).frame(maxWidth: .infinity)
                .padding(.top, 40)
        }
        list("Can sleep now", ready)
        list("Stay awake", awake)
        list("Asleep now", asleep)
    }

    @ViewBuilder
    private func list(_ title: LocalizedStringKey, _ sessions: [SessionStatus]) -> some View {
        if !sessions.isEmpty {
            CardGroup(title) { Rows(items: sessions) { SessionRow(session: $0, sleep: status.sleep, model: model) } }
        }
    }

    @ViewBuilder
    private var summary: some View {
        if !asleep.isEmpty {
            Hero(title: "\(memory(status.saved))", subtitle: "freed, sessions asleep: \(asleep.count)", size: 28) {
                sleepButton
            }
        } else if !ready.isEmpty {
            Hero(
                title: "\(memory(ready.reduce(0) { $0 + $1.memory }))",
                subtitle: "held by idle sessions: \(ready.count)", size: 28
            ) { sleepButton }
        } else {
            Hero(title: "Nothing is asleep", subtitle: "No session can sleep right now") { sleepButton }
        }
    }

    @ViewBuilder
    private var sleepButton: some View {
        if ready.isEmpty {
            Image(systemName: "moon.stars.fill").font(.system(size: 26)).foregroundStyle(Color.moon)
                .accessibilityHidden(true)
        } else {
            Button {
                model.sleep()
            } label: {
                Label("Put \(ready.count) to sleep", systemImage: "moon.fill")
            }
            .buttonStyle(MoonButtonStyle()).disabled(model.busy)
            .help("Puts every session under “Can sleep now” to sleep")
        }
    }

    private var settings: some View {
        Card {
            HStack(spacing: 10) {
                Text("Sleep automatically")
                Spacer()
                Picker(
                    "Idle time",
                    selection: Binding(get: { status.sleep.minutes }, set: { new in model.change { $0.minutes = new } })
                ) {
                    ForEach(Set([15, 30, 60, 120, status.sleep.minutes]).sorted(), id: \.self) {
                        Text("after \(minutes($0))").tag($0)
                    }
                }
                .labelsHidden().fixedSize().disabled(!status.sleep.enabled)
                Toggle(
                    "Sleep automatically",
                    isOn: Binding(get: { status.sleep.enabled }, set: { on in model.change { $0.enabled = on } })
                )
                .labelsHidden()
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            Divider().padding(.leading, 12)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sessions with Remote Control too")
                    Text("While asleep, they cannot be reached from your phone.").font(.system(size: 12))
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Toggle(
                    "Sessions with Remote Control too",
                    isOn: Binding(
                        get: { status.sleep.remoteControl }, set: { on in model.change { $0.remoteControl = on } })
                )
                .labelsHidden()
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
        }
        .toggleStyle(.switch).controlSize(.small).disabled(model.busy)
    }
}

struct SessionRow: View {
    let session: SessionStatus
    let sleep: SleepSettings
    let model: Model

    /// From the settings: what is known of a sleeping session is as old as its sleep.
    private var isKeptAwake: Bool { sleep.keepAwake.contains(session.id) }
    private var idleMinutes: Int { max(0, Int(Date().timeIntervalSince(session.lastActivity) / 60)) }

    var body: some View {
        Row(
            title: session.title, subtitle: state, isOpen: model.isOpen(session)
        ) {
            if isKeptAwake, !session.isAsleep {
                Image(systemName: "pin.fill").font(.system(size: 12)).foregroundStyle(Color.amber)
            } else {
                Eye(isAsleep: session.isAsleep)
            }
        } trailing: {
            Text(memory(session.memory)).monospacedDigit().foregroundStyle(session.isAsleep ? .tertiary : .secondary)
        } details: {
            Explanation(explanation)
            if session.isDesktop {
                HStack(spacing: 8) {
                    if session.isAsleep {
                        Button("Open in Claude") { model.openInClaude(session) }.buttonStyle(.borderedProminent)
                    } else {
                        Button("Put to sleep") { model.sleep(session) }.buttonStyle(.borderedProminent)
                            .disabled(model.busy || !(session.reason == nil || session.reason == .keptAwake))
                        Button("Open in Claude") { model.openInClaude(session) }
                    }
                }
                Toggle(isOn: Binding(get: { isKeptAwake }, set: { model.keepAwake(session, $0) })) {
                    Text("Never put to sleep automatically")
                }
                .toggleStyle(.checkbox).disabled(model.busy)
            }
            if !session.folder.isEmpty {
                Text((session.folder as NSString).abbreviatingWithTildeInPath).font(.system(size: 11))
                    .foregroundStyle(.tertiary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var state: String {
        if session.isAsleep { return String(localized: "Asleep") }
        switch session.reason {
        case nil:
            let left = sleep.minutes - idleMinutes
            return sleep.enabled && left > 0
                ? String(localized: "Idle, falls asleep in \(minutes(left))")
                : String(localized: "Idle for \(minutes(idleMinutes))")
        case .working: return String(localized: "Working")
        case .waitingForYou: return String(localized: "Waits for your answer")
        case .runningCommand: return String(localized: "Runs a command in the background")
        case .scheduledWork: return String(localized: "Has set itself an alarm")
        case .recentlyUsed, .justStarted: return String(localized: "Used a short time ago")
        case .openNow: return String(localized: "Open in Claude now")
        case .keptAwake: return String(localized: "Never sleeps automatically, as you chose")
        case .heldByApp: return String(localized: "Claude needs it running")
        case .remoteControl: return String(localized: "Awake for Remote Control")
        case .terminal: return String(localized: "Runs in a terminal")
        case .unknown: return String(localized: "State not known")
        }
    }

    private var explanation: String {
        if session.isAsleep {
            return String(localized: "Its memory is free. Open it in Claude, and it continues from where it was.")
        }
        switch session.reason {
        case nil:
            return String(
                localized:
                    "Sleep frees \(memory(session.memory)). Open it in Claude later, and it continues from where it was."
            )
        case .working: return String(localized: "It can sleep when Claude has finished.")
        case .waitingForYou: return String(localized: "Claude asked you something. Answer first, then it can sleep.")
        case .runningCommand:
            return String(localized: "Sleep would interrupt the command. It can sleep when the command ends.")
        case .scheduledWork: return String(localized: "It is going to wake up and work. Asleep, it would miss that.")
        case .recentlyUsed:
            let left = max(1, Int((SleepRule.quiet - Date().timeIntervalSince(session.lastActivity)) / 60) + 1)
            return String(
                localized:
                    "Claude shows an error if a session ends right after it was used. It can sleep in \(minutes(left))."
            )
        case .justStarted:
            return String(
                localized:
                    "Claude shows an error if a session ends soon after its start. It can sleep in a few minutes.")
        case .openNow:
            return String(
                localized:
                    "You looked at it last, or Claude keeps waking it. It can sleep once you open another session or write to it again."
            )
        case .keptAwake: return String(localized: "You can still put it to sleep yourself.")
        case .heldByApp:
            return String(
                localized:
                    "It was started from your phone, by a project or on a schedule, or Claude showed an error after its last sleep. Sleep would cause an error in it."
            )
        case .remoteControl:
            return String(localized: "To let it sleep, turn on “Sessions with Remote Control too” above.")
        case .terminal: return String(localized: "Sleep would close your terminal window, so only you can end it.")
        case .unknown: return String(localized: "Drowse cannot tell what it is doing and leaves it alone.")
        }
    }
}
