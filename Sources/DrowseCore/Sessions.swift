import Darwin
import Foundation

/// Finds Claude Code sessions, and puts the idle ones to sleep by ending their process.
/// The Claude app keeps them in its sidebar and starts them again when they are opened.
actor Sessions {
    /// `~/.claude/sessions/<pid>.json`, which Claude Code keeps while a session runs.
    private struct Record: Decodable, Equatable {
        let pid: pid_t
        let sessionId: String
        let hostSessionId: String?
        let cwd: String?
        let procStart: String?
        let entrypoint: String?
        let name: String?
        let status: String?
        let statusUpdatedAt: Double?
        let promptedAt: Double?
        let bridgeSessionId: String?

        var id: String { hostSessionId ?? sessionId }
        var isDesktop: Bool { entrypoint == "claude-desktop" && hostSessionId != nil }
    }

    /// The parts used here of the desktop app's own record of a session.
    private struct DesktopRecord: Decodable, Equatable {
        let title: String?
        let lastFocusedAt: Double?
        let latestUserFrameAt: Double?
        let isArchived: Bool?
        let scheduledTaskId: Present?
        let dispatchParentId: Present?
        let dispatchParentOrigin: Present?
        let remoteControlSpawn: RemoteStart?
        let priorErrorMark: ErrorMark?

        struct RemoteStart: Decodable, Equatable { let detachedAt: Present? }
        struct ErrorMark: Decodable, Equatable { let at: Double? }
        /// Something whose content does not matter.
        struct Present: Decodable, Equatable { init(from decoder: any Decoder) {} }

        /// The app takes such a session for busy as long as its process runs, and shows an error if that ends.
        var isHeldByApp: Bool {
            scheduledTaskId != nil || dispatchParentId != nil || dispatchParentOrigin != nil
                || remoteControlSpawn.map { $0.detachedAt == nil } == true
        }
    }

    /// What Drowse remembers about a session it put to sleep.
    private struct Entry: Codable {
        var session: SessionStatus
        var asleepSince: Date?
        var sleeps: Int
        var lastMessage: Date?
        var cameBackByItself = false
        /// The app showed an error when the session was put to sleep, so that is not done again.
        var showedError: Bool?
    }

    private struct Candidate {
        let record: Record
        let desktop: DesktopRecord?
        let transcript: Transcript?
        var facts: SleepRule.Facts
        let lastMessage: Date?
        var session: SessionStatus
    }

    enum SleepError: LocalizedError {
        case unknownSession
        case stays(StayReason)

        var errorDescription: String? {
            switch self {
            case .unknownSession: "there is no such session"
            case .stays(let reason): "the session stays awake: \(reason.rawValue)"
            }
        }
    }

    private let paths: Paths
    private var journal: [String: Entry]
    private var desktopFiles: [String: URL] = [:]
    private var scheduled: [URL: (modified: Date, value: Bool)] = [:]
    /// Files of the desktop app that newer versions may move are looked for again after a while.
    private var desktopFilesRead = Date.distantPast

    init(paths: Paths) {
        self.paths = paths
        journal =
            (try? Data(contentsOf: paths.journal)).flatMap {
                try? JSONDecoder.dates.decode([String: Entry].self, from: $0)
            } ?? [:]
    }

    /// All sessions: running ones, then sleeping ones.
    func list(_ settings: SleepSettings, now: Date = .now) -> [SessionStatus] {
        let candidates = scan(settings, now: now)
        note(candidates, now: now)
        let awake = candidates.map { candidate in
            var session = candidate.session
            session.reason = SleepRule.reasonToStay(candidate.facts, settings: settings, patience: nil, now: now)
            return session
        }
        let running = Set(awake.map(\.id))
        let asleep = journal.values.filter { $0.asleepSince != nil && !running.contains($0.session.id) }.map(\.session)
        return awake.sorted { $0.lastActivity > $1.lastActivity } + asleep.sorted { $0.lastActivity > $1.lastActivity }
    }

    /// Puts every session to sleep that has been idle for long enough.
    func sweep(_ settings: SleepSettings, now: Date = .now) -> [SessionStatus] {
        let candidates = scan(settings, now: now)
        note(candidates, now: now)
        guard settings.enabled else { return [] }
        return sleep(candidates, settings: settings, patience: TimeInterval(settings.minutes * 60), now: now)
    }

    /// Puts one session to sleep, or every session that can, because the user asked for it. A session that
    /// never sleeps by itself does sleep when it is named.
    func sleepNow(_ id: String?, settings: SleepSettings, now: Date = .now) throws -> [SessionStatus] {
        let candidates = scan(settings, now: now)
        note(candidates, now: now)
        guard let id else { return sleep(candidates, settings: settings, patience: nil, now: now) }
        guard var candidate = candidates.first(where: { $0.session.id == id }) else { throw SleepError.unknownSession }
        candidate.facts.isKeptAwake = false
        if let reason = SleepRule.reasonToStay(candidate.facts, settings: settings, patience: nil, now: now) {
            throw SleepError.stays(reason)
        }
        let slept = sleep([candidate], settings: settings, patience: nil, now: now)
        guard !slept.isEmpty else { throw SleepError.stays(.working) }
        return slept
    }

    // MARK: Looking

    private func scan(_ settings: SleepSettings, now: Date) -> [Candidate] {
        let tree = ProcessTree.current()
        let folder = paths.claude.appending(path: "sessions", directoryHint: .isDirectory)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let records = files.filter { $0.pathExtension == "json" }.compactMap(Self.read)
            .filter { tree.entries[$0.pid] != nil }
        let desktop = Dictionary(
            records.filter(\.isDesktop).map { ($0.id, desktopRecord($0.id, now: now)) }, uniquingKeysWith: { $1 })
        let focused = desktop.compactMap { id, record in record?.lastFocusedAt.map { (id, $0) } }.max { $0.1 < $1.1 }?.0
        return records.compactMap { record in
            guard let process = tree.entries[record.pid], process.owner == getuid(),
                Self.isClaude(record.pid), record.isDesktop || record.entrypoint == "cli"
            else { return nil }
            let transcript = Transcript.find(record.sessionId, in: paths.claude)
            let details = desktop[record.id] ?? nil
            let message = [record.promptedAt, details?.latestUserFrameAt].compactMap(\.self).max().map(Self.date)
            let activity =
                ([record.statusUpdatedAt, record.promptedAt, details?.lastFocusedAt].compactMap(\.self).map(Self.date)
                + [transcript?.lastWrite].compactMap(\.self)).max() ?? now
            let known = journal[record.id]
            let isNewMessage = (message ?? .distantPast) > (known?.lastMessage ?? .distantPast)
            let facts = SleepRule.Facts(
                status: transcript == nil ? nil : record.status, isDesktop: record.isDesktop,
                identityMatches: Self.matches(record, process), started: process.started, lastActivity: activity,
                runsCommand: Self.runsCommand(record.pid, tree),
                hasScheduledWork: transcript.map { hasScheduledWork($0, process.started, now) } ?? true,
                remoteControl: record.bridgeSessionId != nil, isKeptAwake: settings.keepAwake.contains(record.id),
                isHeldByApp: details?.isHeldByApp == true || known?.showedError == true,
                isFocused: record.id == focused, sleepsSinceMessage: isNewMessage ? 0 : known?.sleeps ?? 0,
                cameBackByItself: isNewMessage ? false : known?.cameBackByItself ?? false)
            let folder = record.cwd ?? ""
            return Candidate(
                record: record, desktop: details, transcript: transcript, facts: facts, lastMessage: message,
                session: SessionStatus(
                    id: record.id,
                    title: details?.title ?? record.name ?? URL(fileURLWithPath: folder).lastPathComponent,
                    folder: folder, isDesktop: record.isDesktop, isAsleep: false, memory: tree.memory(of: record.pid),
                    lastActivity: activity, remoteControl: facts.remoteControl, isKeptAwake: facts.isKeptAwake,
                    reason: nil))
        }
    }

    private static func read(_ url: URL) -> Record? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
    }

    private static func date(_ milliseconds: Double) -> Date { Date(timeIntervalSince1970: milliseconds / 1000) }

    private static func isClaude(_ pid: pid_t) -> Bool {
        guard let path = ProcessTree.path(pid) else { return false }
        return path.localizedCaseInsensitiveContains("claude")
    }

    /// Whether the process is the one the file describes, and not a later one with the same number.
    private static func matches(_ record: Record, _ process: ProcessTree.Entry) -> Bool {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        let text = record.procStart?.split(separator: " ").joined(separator: " ") ?? ""
        guard let started = format.date(from: text) else { return false }
        return abs(started.timeIntervalSince(process.started)) < 2
    }

    /// Claude Code runs shell commands, background ones too, from a snapshot of the user's shell.
    private static func runsCommand(_ pid: pid_t, _ tree: ProcessTree) -> Bool {
        tree.childIDs(of: pid).contains { child in
            ProcessTree.arguments(child).contains { $0.contains("/shell-snapshots/") }
        }
    }

    private func hasScheduledWork(_ transcript: Transcript, _ started: Date, _ now: Date) -> Bool {
        guard let modified = transcript.modified else { return true }
        // An alarm that is due soon may pass without the file changing, so "yes" is not remembered.
        if let known = scheduled[transcript.url], known.modified == modified, !known.value { return false }
        let value = transcript.hasScheduledWork(processStarted: started, now: now)
        scheduled[transcript.url] = (modified, value)
        return value
    }

    private func desktopRecord(_ id: String, now: Date) -> DesktopRecord? {
        if desktopFiles[id] == nil, now.timeIntervalSince(desktopFilesRead) > 20 {
            desktopFilesRead = now
            let files = FileManager.default.enumerator(at: paths.desktopSessions, includingPropertiesForKeys: nil)
            for case let url as URL in files ?? .init() where url.pathExtension == "json" {
                desktopFiles[url.deletingPathExtension().lastPathComponent] = url
            }
        }
        return desktopFiles[id].flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode(DesktopRecord.self, from: $0) }
    }

    // MARK: Remembering

    /// Compares what runs now with what was put to sleep.
    private func note(_ candidates: [Candidate], now: Date) {
        var changed = false
        for (id, entry) in journal {
            // The app marks a quiet end the same way, and says only in its log whether it showed the error.
            guard let since = entry.asleepSince, entry.showedError == nil,
                let error = desktopRecord(id, now: now)?.priorErrorMark?.at.map(Self.date),
                (0..<60).contains(error.timeIntervalSince(since)), now.timeIntervalSince(error) > 5
            else { continue }
            let showedError = !endedQuietly(id, since: since)
            journal[id]?.showedError = showedError
            changed = true
            if showedError {
                Log.write("\(id): the app showed an error, so this session is left alone from now on")
            }
        }
        for candidate in candidates {
            guard var entry = journal[candidate.session.id] else { continue }
            if let since = entry.asleepSince {
                // Nobody opens a session by hand within seconds of its going to sleep.
                entry.cameBackByItself = candidate.facts.started.timeIntervalSince(since) < 45
                entry.asleepSince = nil
                changed = true
                Log.write("\(candidate.session.id): awake again")
            }
            if let message = candidate.lastMessage, message > entry.lastMessage ?? .distantPast {
                entry.lastMessage = message
                entry.sleeps = 0
                entry.cameBackByItself = false
                changed = true
            }
            journal[candidate.session.id] = entry
        }
        for (id, entry) in journal where entry.asleepSince != nil && desktopRecord(id, now: now)?.isArchived == true {
            journal[id] = nil
            changed = true
        }
        let week = now.addingTimeInterval(-7 * 86400)
        for (id, entry) in journal where (entry.asleepSince ?? entry.session.lastActivity) < week {
            journal[id] = nil
            changed = true
        }
        if changed { save() }
    }

    /// Whether the log of the app says that it took the end of the process without an error.
    private func endedQuietly(_ id: String, since: Date) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: paths.desktopLog) else { return false }
        defer { try? file.close() }
        let size = (try? file.seekToEnd()) ?? 0
        try? file.seek(toOffset: size > 2 << 20 ? size - 2 << 20 : 0)
        guard let data = try? file.readToEnd() else { return false }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return String(decoding: data, as: UTF8.self).split(separator: "\n").contains { line in
            line.contains("Session \(id): Claude Code exited while idle")
                && (format.date(from: String(line.prefix(19))) ?? .distantPast) > since.addingTimeInterval(-2)
        }
    }

    private func save() {
        do {
            try Paths.write(JSONEncoder.readable.encode(journal), to: paths.journal)
        } catch {
            Log.write("cannot save \(paths.journal.path): \(error.localizedDescription)")
        }
    }

    // MARK: Putting to sleep

    private func sleep(_ candidates: [Candidate], settings: SleepSettings, patience: TimeInterval?, now: Date)
        -> [SessionStatus]
    {
        let ready = candidates.filter {
            SleepRule.reasonToStay($0.facts, settings: settings, patience: patience, now: now) == nil
        }
        guard let program = ready.first.flatMap({ ProcessTree.path($0.record.pid) }) else { return [] }
        let idle = Self.idleProcesses(program)
        var slept: [SessionStatus] = []
        for candidate in ready {
            guard idle.contains(candidate.record.pid) else {
                Log.write("\(candidate.session.id): stays, \"claude agents\" does not call it idle")
                continue
            }
            guard end(candidate) else {
                Log.write("\(candidate.session.id): stays, it woke up at the last moment")
                continue
            }
            var session = candidate.session
            session.isAsleep = true
            journal[session.id] = Entry(
                session: session, asleepSince: now, sleeps: candidate.facts.sleepsSinceMessage + 1,
                lastMessage: candidate.lastMessage)
            slept.append(session)
            Log.write("\(session.id): asleep, \(session.memory >> 20) MB")
        }
        if !slept.isEmpty { save() }
        return slept
    }

    /// The documented way to read session state from outside. It has the last word over the state files.
    private static func idleProcesses(_ program: String) -> Set<pid_t> {
        struct Agent: Decodable {
            let pid: pid_t?
            let status: String?
        }
        guard let output = run(program, ["agents", "--json"], limit: 15),
            let agents = try? JSONDecoder().decode([Agent].self, from: output)
        else { return [] }
        return Set(agents.filter { $0.status == "idle" }.compactMap(\.pid))
    }

    /// Stops the process for an instant, checks that nothing has changed, and only then ends it. A message
    /// that arrives before the check is seen by it; one that arrives later starts the session again.
    private func end(_ candidate: Candidate) -> Bool {
        let pid = candidate.record.pid
        guard kill(pid, SIGSTOP) == 0 else { return false }
        defer { kill(pid, SIGCONT) }
        let file = paths.claude.appending(path: "sessions/\(pid).json")
        guard let record = Self.read(file), record == candidate.record, let process = ProcessTree.entry(pid),
            Self.matches(record, process),
            candidate.transcript?.lastWrite ?? .distantPast <= candidate.facts.lastActivity,
            !Self.runsCommand(pid, .current()), desktopRecord(candidate.record.id, now: .now) == candidate.desktop
        else { return false }
        return kill(pid, SIGTERM) == 0
    }
}
