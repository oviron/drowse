import Foundation

/// Why a session is left alone.
public enum StayReason: String, Codable, Sendable, CaseIterable {
    case working, waitingForYou, runningCommand, scheduledWork, recentlyUsed, justStarted, openNow, keptAwake,
        heldByApp, remoteControl, terminal, unknown
}

/// Decides whether a session may sleep. When in doubt it stays awake.
public enum SleepRule {
    public static let minimumMinutes = 15

    /// The Claude app takes the end of an idle process as normal only when the session was quiet,
    /// and its process alive, for ten minutes. Otherwise it shows an error in the session.
    public static let quiet: TimeInterval = 11 * 60
    /// The app also stops hiding it after three times without a message from the user.
    static let sleepsPerMessage = 3

    struct Facts: Sendable, Equatable {
        var status: String?
        var isDesktop = true
        var identityMatches = true
        var started: Date
        var lastActivity: Date
        var runsCommand = false
        var hasScheduledWork = false
        var remoteControl = false
        var isKeptAwake = false
        var isHeldByApp = false
        var isFocused = false
        /// Times it was put to sleep since the user last wrote to it.
        var sleepsSinceMessage = 0
        /// The app started it again by itself after it was put to sleep: it is on screen.
        var cameBackByItself = false
    }

    /// - Parameter patience: how long the session must have been untouched; `nil` when the user asks for sleep now.
    static func reasonToStay(_ facts: Facts, settings: SleepSettings, patience: TimeInterval?, now: Date) -> StayReason?
    {
        guard facts.identityMatches, let status = facts.status else { return .unknown }
        guard facts.isDesktop else { return .terminal }
        switch status {
        case "idle": break
        case "busy": return .working
        case "waiting": return .waitingForYou
        default: return .unknown
        }
        if facts.runsCommand { return .runningCommand }
        if facts.hasScheduledWork { return .scheduledWork }
        if facts.isHeldByApp { return .heldByApp }
        if facts.remoteControl, !settings.remoteControl { return .remoteControl }
        if now.timeIntervalSince(facts.started) < quiet { return .justStarted }
        if now.timeIntervalSince(facts.lastActivity) < max(patience ?? 0, quiet) { return .recentlyUsed }
        if facts.isFocused || facts.cameBackByItself || facts.sleepsSinceMessage >= sleepsPerMessage { return .openNow }
        // Last, because the user may still put such a session to sleep by hand.
        if facts.isKeptAwake { return .keptAwake }
        return nil
    }
}
