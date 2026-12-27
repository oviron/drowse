import AppKit

/// Light or dark, whatever the rest of the Mac looks like.
enum Theme: String, CaseIterable {
    case system, light, dark

    static var chosen: Theme {
        get { UserDefaults.standard.string(forKey: "theme").flatMap(Theme.init) ?? .system }
        set { UserDefaults.standard.set(newValue == .system ? nil : newValue.rawValue, forKey: "theme") }
    }

    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// The language of the app. It is the same setting as in System Settings → Language & Region → Applications.
enum Language: String, CaseIterable {
    case system, en, ru

    private static let key = "AppleLanguages"

    static var chosen: Language {
        get {
            let own = Bundle.main.bundleIdentifier.flatMap(UserDefaults.standard.persistentDomain)?[key] as? [String]
            return own?.first.flatMap { Language(rawValue: String($0.prefix(2))) } ?? .system
        }
        set {
            if newValue == .system {
                UserDefaults.standard.removeObject(forKey: key)
            } else {
                UserDefaults.standard.set([newValue.rawValue], forKey: key)
            }
        }
    }
}

extension NSApplication {
    /// macOS reads the language only when an app starts.
    static let openPanelArgument = "--open-panel"

    func restart() {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = [
            "-c", "while kill -0 $0 2>/dev/null; do sleep 0.1; done; exec open \"$1\" --args \(Self.openPanelArgument)",
            String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath,
        ]
        guard (try? shell.run()) != nil else { return }
        terminate(nil)
    }
}
