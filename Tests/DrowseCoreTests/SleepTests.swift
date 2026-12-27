import Foundation
import Testing

@testable import DrowseCore

/// A running stand-in for a Claude Code session.
final class FakeSession: Sendable {
    let id: String
    let host: String
    let transcript: URL
    let process: Process
    private let file: URL

    init(_ sandbox: Sandbox, _ extra: [String: Any] = [:], transcript lines: [String] = ["{}"]) throws {
        id = UUID().uuidString.lowercased()
        host = "local_\(UUID().uuidString.lowercased())"
        let root = sandbox.root
        for folder in ["claude.app", "claude/sessions", "claude/projects/p", "desktop/a/b"] {
            try FileManager.default.createDirectory(at: root.appending(path: folder), withIntermediateDirectories: true)
        }
        let program = root.appending(path: "claude.app/claude")
        if !FileManager.default.fileExists(atPath: program.path) {
            try FileManager.default.copyItem(at: products.appending(path: "FakeClaude"), to: program)
        }
        transcript = root.appending(path: "claude/projects/p/\(id).jsonl")
        try (lines.joined(separator: "\n") + "\n").write(to: transcript, atomically: true, encoding: .utf8)
        let record: [String: Any] = [
            "sessionId": id, "hostSessionId": host, "entrypoint": "claude-desktop", "status": "idle",
            "cwd": "/tmp/work",
            "statusUpdatedAt": Date().timeIntervalSince1970 * 1000,
        ].merging(extra) { $1 }
        process = Process()
        process.executableURL = program
        process.arguments = [String(decoding: try JSONSerialization.data(withJSONObject: record), as: UTF8.self)]
        try process.run()
        file = root.appending(path: "claude/sessions/\(process.processIdentifier).json")
        let deadline = Date().addingTimeInterval(10)
        while !FileManager.default.fileExists(atPath: file.path), Date() < deadline { usleep(10_000) }
    }

    deinit { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }

    func desktop(_ sandbox: Sandbox, _ record: [String: Any]) throws {
        try JSONSerialization.data(withJSONObject: record)
            .write(to: sandbox.root.appending(path: "desktop/a/b/\(host).json"))
    }
}

@Suite(.timeLimit(.minutes(1)))
struct SleepTests {
    let sandbox: Sandbox
    let later = Date().addingTimeInterval(3600)
    var settings = SleepSettings()

    init() throws {
        sandbox = try Sandbox()
        try sandbox.paths.prepare()
        settings.enabled = true
    }

    @Test func keptAwakeSessionSleepsOnlyWhenNamed() async throws {
        let session = try FakeSession(sandbox)
        var settings = settings
        settings.keepAwake = [session.host]
        let sessions = Sessions(paths: sandbox.paths)
        #expect(await sessions.sweep(settings, now: later).isEmpty)
        #expect(try await sessions.sleepNow(nil, settings: settings, now: later).isEmpty)
        #expect(try await sessions.sleepNow(session.host, settings: settings, now: later).map(\.id) == [session.host])
    }

    @Test func idleSessionSleepsAndIsRemembered() async throws {
        let session = try FakeSession(sandbox, ["bridgeSessionId": "phone"])
        try session.desktop(sandbox, ["title": "My work"])
        let sessions = Sessions(paths: sandbox.paths)
        let slept = await sessions.sweep(settings, now: later)
        #expect(slept.map(\.id) == [session.host])
        session.process.waitUntilExit()
        #expect(session.process.terminationReason == .uncaughtSignal && session.process.terminationStatus == SIGTERM)

        // The list survives a restart of the service.
        let listed = try #require(await Sessions(paths: sandbox.paths).list(settings, now: later).first)
        #expect(listed.isAsleep && listed.title == "My work" && listed.memory > 0)

        // An archived session is no longer shown.
        try session.desktop(sandbox, ["title": "My work", "isArchived": true])
        #expect(await Sessions(paths: sandbox.paths).list(settings, now: later).isEmpty)
    }

    @Test func nothingSleepsUntilTheUserTurnsItOn() async throws {
        let session = try FakeSession(sandbox)
        let slept = await Sessions(paths: sandbox.paths).sweep(SleepSettings(), now: later)
        #expect(slept.isEmpty && session.process.isRunning)
    }

    @Test(arguments: [
        (["status": "busy"], StayReason.working), (["status": "waiting"], .waitingForYou),
        (["status": "new"], .unknown),
        (["entrypoint": "cli"], .terminal), (["procStart": "Sun Dec 27 08:48:22 2020"], .unknown),
        (["command": "yes"], .runningCommand),
    ])
    func sessionStays(_ record: [String: String], because reason: StayReason) async throws {
        let session = try FakeSession(sandbox, record)
        if reason == .runningCommand { try await Task.sleep(for: .milliseconds(300)) }
        let sessions = Sessions(paths: sandbox.paths)
        #expect(await sessions.sweep(settings, now: later).isEmpty)
        #expect(await sessions.list(settings, now: later).first?.reason == reason)
        #expect(session.process.isRunning)
    }

    @Test func recentSessionStaysEvenWhenAskedFor() async throws {
        let session = try FakeSession(sandbox)
        let sessions = Sessions(paths: sandbox.paths)
        await #expect(throws: Sessions.SleepError.self) {
            try await sessions.sleepNow(session.host, settings: settings)
        }
        #expect(session.process.isRunning)
    }

    @Test func alarmsKeepASessionAwake() async throws {
        let time = later.addingTimeInterval(-600).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        func call(_ tool: String) -> String {
            #"{"type":"assistant","timestamp":"\#(time)","message":{"content":[{"type":"tool_use","name":"\#(tool)","input":{}}]}}"#
        }
        let quoted = #"{"type":"user","timestamp":"\#(time)","text":"\"name\":\"CronCreate\""}"#
        let alarm = try FakeSession(sandbox, transcript: [call("ScheduleWakeup")])
        let schedule = try FakeSession(
            sandbox, transcript: [call("CronCreate"), call("CronCreate"), call("CronDelete")])
        let mention = try FakeSession(sandbox, transcript: [quoted, call("CronCreate"), call("CronDelete")])
        let slept = await Sessions(paths: sandbox.paths).sweep(settings, now: later)
        #expect(slept.map(\.id) == [mention.host])
        #expect(alarm.process.isRunning && schedule.process.isRunning)
    }

    @Test func sessionOnScreenStays() async throws {
        let (front, back) = (try FakeSession(sandbox), try FakeSession(sandbox))
        try front.desktop(sandbox, ["lastFocusedAt": 2000])
        try back.desktop(sandbox, ["lastFocusedAt": 1000])
        #expect(await Sessions(paths: sandbox.paths).sweep(settings, now: later).map(\.id) == [back.host])
        #expect(front.process.isRunning)
    }

    @Test(arguments: [
        #"{"scheduledTaskId":"daily"}"#, #"{"dispatchParentId":"x"}"#, #"{"dispatchParentOrigin":{"a":1}}"#,
        #"{"remoteControlSpawn":{"folder":"/tmp"}}"#,
    ])
    func sessionThatTheAppHoldsStays(_ record: String) async throws {
        let session = try FakeSession(sandbox)
        let fields = try JSONSerialization.jsonObject(with: Data(record.utf8)) as? [String: Any]
        try session.desktop(sandbox, #require(fields))
        let sessions = Sessions(paths: sandbox.paths)
        #expect(await sessions.sweep(settings, now: later).isEmpty)
        #expect(await sessions.list(settings, now: later).first?.reason == .heldByApp)
    }

    @Test func sessionThatShowedAnErrorIsNotPutToSleepAgain() async throws {
        let session = try FakeSession(sandbox)
        try session.desktop(sandbox, ["remoteControlSpawn": ["detachedAt": 1]])
        let sessions = Sessions(paths: sandbox.paths)
        #expect(await sessions.sweep(settings, now: later).count == 1)
        try session.desktop(sandbox, ["priorErrorMark": ["at": (later.timeIntervalSince1970 + 2) * 1000]])
        _ = await sessions.list(settings, now: later.addingTimeInterval(10))
        let journal = try String(contentsOf: sandbox.paths.journal, encoding: .utf8)
        #expect(journal.contains(#""showedError" : true"#))
    }

    @Test func quietEndIsNotTakenForAnError() async throws {
        let session = try FakeSession(sandbox)
        try session.desktop(sandbox, [:])
        let sessions = Sessions(paths: sandbox.paths)
        #expect(await sessions.sweep(settings, now: later).count == 1)
        try session.desktop(sandbox, ["priorErrorMark": ["at": (later.timeIntervalSince1970 + 2) * 1000]])
        let time = DateFormatter()
        time.dateFormat = "yyyy-MM-dd HH:mm:ss"
        try
            "\(time.string(from: later)) [info] Session \(session.host): Claude Code exited while idle (x); no error shown\n"
            .write(to: sandbox.paths.desktopLog, atomically: true, encoding: .utf8)
        _ = await sessions.list(settings, now: later.addingTimeInterval(10))
        let journal = try String(contentsOf: sandbox.paths.journal, encoding: .utf8)
        #expect(journal.contains(#""showedError" : false"#))
    }

    @Test func choicesOfTheUserAreRespected() {
        let facts = SleepRule.Facts(status: "idle", started: .distantPast, lastActivity: .distantPast)
        func reason(_ edit: (inout SleepRule.Facts, inout SleepSettings) -> Void) -> StayReason? {
            var (facts, settings) = (facts, settings)
            edit(&facts, &settings)
            return SleepRule.reasonToStay(facts, settings: settings, patience: nil, now: .now)
        }
        #expect(reason { _, _ in } == nil)
        #expect(reason { facts, _ in facts.isKeptAwake = true } == .keptAwake)
        #expect(reason { facts, _ in facts.isHeldByApp = true } == .heldByApp)
        #expect(reason { facts, _ in facts.remoteControl = true } == nil)
        #expect(
            reason { facts, settings in
                facts.remoteControl = true
                settings.remoteControl = false
            } == .remoteControl)
        #expect(reason { facts, _ in facts.sleepsSinceMessage = 2 } == nil)
        #expect(reason { facts, _ in facts.sleepsSinceMessage = 3 } == .openNow)
        #expect(reason { facts, _ in facts.cameBackByItself = true } == .openNow)
    }
}
