import AppKit
import DrowseCore
import SwiftUI

@main
@MainActor
enum DrowseApp {
    private static let delegate = AppDelegate()

    static func main() {
        #if DEBUG
            if CommandLine.arguments.dropFirst().first == "--render" {
                return Screenshot.render(Array(CommandLine.arguments.dropFirst(2)))
            }
        #endif
        let app = NSApplication.shared
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let model = Model()
    private let popover = NSPopover()
    private var item: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A second copy would show a second icon.
        let twins = NSRunningApplication.runningApplications(
            withBundleIdentifier: Bundle.main.bundleIdentifier ?? "none")
        if twins.contains(where: { $0 != .current }) { return NSApp.terminate(nil) }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Glyph.menuBarImage
        item.button?.toolTip = "Drowse"
        item.button?.action = #selector(toggle)
        item.button?.target = self
        self.item = item

        model.close = { [weak self] in self?.popover.performClose(nil) }
        // Only the panel: the icon has to match the menu bar.
        model.applyTheme = { [weak self] in self?.popover.appearance = $0.appearance }
        popover.appearance = model.theme.appearance
        popover.behavior = .transient
        popover.delegate = self
        let panel = NSHostingController(rootView: Panel(model: model))
        // Otherwise the popover is placed as if it were 320 by 320, away from the icon or past the top of the screen.
        panel.sizingOptions = [.preferredContentSize]
        popover.contentViewController = panel
        Task {
            await model.launch()
            if model.phase == .welcome || CommandLine.arguments.contains(NSApplication.openPanelArgument) { toggle() }
        }
    }

    /// The user opened the app again, perhaps because the icon does not fit in the menu bar.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !popover.isShown { toggle() }
        return false
    }

    @objc private func toggle() {
        guard let button = item?.button else { return }
        if popover.isShown { return popover.performClose(nil) }
        model.panelOpens()
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) { model.panelCloses() }
}
