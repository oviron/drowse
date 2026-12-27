import DrowseCore
import SwiftUI

struct Panel: View {
    static let width: CGFloat = 400
    @Bindable var model: Model

    /// One height for both pages, so that the panel does not jump under the pointer.
    private var height: CGFloat { min(600, (NSScreen.main?.visibleFrame.height ?? 800) - 40) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch model.phase {
            case .loading: ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(40)
            case .welcome: Welcome(model: model)
            case .failed: failure
            case .ready: if let status = model.status { content(status) }
            }
        }
        .frame(width: Self.width).font(.system(size: 13)).tint(.action)
        // Past the edges, to colour the arrow of the popover too.
        .background(Color.panel.padding(-40))
    }

    private var failure: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("The service is not running").font(.headline)
            if let error = model.error { Text(error).font(.callout).foregroundStyle(.secondary) }
            HStack {
                Button("Start again") { Task { await model.install() } }.buttonStyle(.borderedProminent)
                    .disabled(model.busy)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(16)
    }

    private func content(_ status: Status) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                tab("Sessions", .sessions)
                tab("MCP servers", .servers)
            }
            .padding(2).background(.primary.opacity(0.08), in: .rect(cornerRadius: 9))
            .padding([.horizontal, .top], 16).padding(.bottom, 12)
            if let error = model.error ?? status.configError {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(
                    .orange
                )
                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 20).padding(.bottom, 10)
            }
            ZStack {
                // Both stay, so each keeps its place in the list.
                page(.sessions) { SessionsPage(model: model, status: status) }
                page(.servers) { ServersPage(model: model, status: status) }
            }
            Divider()
            footer(status).padding(.horizontal, 16).padding(.vertical, 9)
        }
        .frame(height: height)
    }

    private func tab(_ title: LocalizedStringKey, _ page: Model.Page) -> some View {
        let isChosen = model.page == page
        return Button {
            model.show(page)
        } label: {
            Text(title).fontWeight(isChosen ? .semibold : .regular).foregroundStyle(isChosen ? .primary : .secondary)
                .frame(maxWidth: .infinity).padding(.vertical, 6)
                .background(isChosen ? Color.tab : .clear, in: .rect(cornerRadius: 7))
                .shadow(color: .black.opacity(isChosen ? 0.15 : 0), radius: 1, y: 0.5).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func page(_ page: Model.Page, @ViewBuilder _ content: () -> some View) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) { content() }.padding(.horizontal, 16).padding(.top, 4)
                .padding(.bottom, 16)
        }
        .opacity(model.page == page ? 1 : 0).allowsHitTesting(model.page == page)
        .disabled(model.page != page).accessibilityHidden(model.page != page)
    }

    private func footer(_ status: Status) -> some View {
        HStack(spacing: 14) {
            Text("Drowse \(status.version)").foregroundStyle(.tertiary)
            Spacer()
            Link("Help", destination: URL(string: "https://github.com/oviron/drowse#readme")!)
                .foregroundStyle(.secondary)
            Menu("More") {
                Picker("Appearance", selection: $model.theme) {
                    Text("Same as macOS").tag(Theme.system)
                    Text("Light").tag(Theme.light)
                    Text("Dark").tag(Theme.dark)
                }
                Picker("Language", selection: $model.language) {
                    Text("Same as macOS").tag(Language.system)
                    // Each in its own language, to be found by those who cannot read the current one.
                    Text(verbatim: "English").tag(Language.en)
                    Text(verbatim: "Русский").tag(Language.ru)
                }
                Divider()
                Link("New versions", destination: URL(string: "https://github.com/oviron/drowse/releases")!)
                Button("Hide this icon until login") { NSApp.terminate(nil) }
                Divider()
                Button("Remove Drowse") { model.uninstall() }.disabled(model.busy)
            }
            .menuStyle(.borderlessButton).tint(.secondary).fixedSize()
        }
        .font(.system(size: 12))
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
