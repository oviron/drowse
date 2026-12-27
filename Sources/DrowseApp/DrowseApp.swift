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
    private var shareWindow: NSWindow?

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

        model.openSharing = { [weak self] in self?.showSharing() }
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: Panel(model: model))
        Task {
            await model.launch()
            if model.phase == .welcome { toggle() }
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
        model.startRefreshing()
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) { model.stopRefreshing() }

    private func showSharing() {
        popover.performClose(nil)
        if shareWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SharingView(model: model)))
            window.title = String(localized: "Share MCP servers")
            window.styleMask = [.titled, .closable, .resizable]
            window.setContentSize(NSSize(width: 520, height: 460))
            window.isReleasedWhenClosed = false
            window.center()
            shareWindow = window
        }
        Task { await model.loadClientServers() }
        NSApp.activate()
        shareWindow?.makeKeyAndOrderFront(nil)
    }
}
