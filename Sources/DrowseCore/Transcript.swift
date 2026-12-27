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
        if let wakeup = Self.calls("ScheduleWakeup", in: data, since: processStarted).first,
            now.timeIntervalSince(wakeup.time) < 3900, !wakeup.line.contains("\"stop\":true")
        {
            return true
        }
        // Which jobs were deleted does not matter: one that remains is enough.
        return Self.calls("CronCreate", in: data, since: processStarted).count
            > Self.calls("CronDelete", in: data, since: processStarted).count
    }

    /// Calls of a tool since `start`, the last one first.
    private static func calls(_ tool: String, in data: Data, since start: Date) -> [(time: Date, line: String)] {
        var found: [(time: Date, line: String)] = []
        var end = data.endIndex
        // Quoted text has its quotes escaped, so only real calls match.
        while let hit = data[..<end].range(of: Data("\"name\":\"\(tool)\"".utf8), options: .backwards) {
            end = hit.lowerBound
            let lineStart = data[..<hit.lowerBound].lastIndex(of: 0x0A).map { $0 + 1 } ?? data.startIndex
            let lineEnd = data[hit.upperBound...].firstIndex(of: 0x0A) ?? data.endIndex
            let line = data[lineStart..<lineEnd]
            guard let record = try? JSONDecoder().decode(Record.self, from: line), record.type == "assistant",
                let time = try? Date(
                    record.timestamp, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
            else { continue }
            if time < start { break }
            found.append((time, String(decoding: line, as: UTF8.self)))
        }
        return found
    }

    private struct Record: Decodable {
        let type: String
        let timestamp: String
    }
}
