import Foundation

/// The conversation file of a session, `~/.claude/projects/<folder>/<session>.jsonl`.
struct Transcript: Sendable {
    let url: URL

    static func find(_ sessionID: String, in claude: URL) -> Transcript? {
        guard sessionID.wholeMatch(of: /[0-9A-Fa-f-]{36}/) != nil else { return nil }
        let projects = claude.appending(path: "projects", directoryHint: .isDirectory)
        let folders =
            (try? FileManager.default.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? []
        // A session that moved to another folder may have left an older copy behind.
        return folders.map { Transcript(url: $0.appending(path: "\(sessionID).jsonl")) }
            .filter { $0.modified != nil }.max { $0.modified! < $1.modified! }
    }

    var modified: Date? { Self.modified(url) }

    /// The last write by the session or one of its subagents.
    var lastWrite: Date? {
        let folder = url.deletingPathExtension().appending(path: "subagents", directoryHint: .isDirectory)
        let agents = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return ([url] + agents).compactMap(Self.modified).max()
    }

    private static func modified(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// Whether the session has set itself an alarm that would be lost with its process.
    func hasScheduledWork(processStarted: Date, now: Date) -> Bool {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return true }
        if let wakeup = Self.lastCall("ScheduleWakeup", in: data), wakeup.time > processStarted,
            now.timeIntervalSince(wakeup.time) < 3900, !wakeup.line.contains("\"stop\":true")
        {
            return true
        }
        guard let created = Self.lastCall("CronCreate", in: data), created.time > processStarted else { return false }
        guard let deleted = Self.lastCall("CronDelete", in: data) else { return true }
        return deleted.time < created.time
    }

    private static func lastCall(_ tool: String, in data: Data) -> (time: Date, line: String)? {
        var end = data.endIndex
        // Quoted text has its quotes escaped, so only real calls match.
        while let hit = data[..<end].range(of: Data("\"name\":\"\(tool)\"".utf8), options: .backwards) {
            let start = data[..<hit.lowerBound].lastIndex(of: 0x0A).map { $0 + 1 } ?? data.startIndex
            let stop = data[hit.upperBound...].firstIndex(of: 0x0A) ?? data.endIndex
            let line = data[start..<stop]
            if let record = try? JSONDecoder().decode(Record.self, from: line), record.type == "assistant",
                let time = try? Date(
                    record.timestamp, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
            {
                return (time, String(decoding: line, as: UTF8.self))
            }
            end = start
        }
        return nil
    }

    private struct Record: Decodable {
        let type: String
        let timestamp: String
    }
}
