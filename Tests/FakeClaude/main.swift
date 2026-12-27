// Stands in for Claude Code. It lives in `<root>/claude.app/` and works with `<root>/claude/sessions/`.
import Darwin
import Foundation

let root = Bundle.main.executableURL!.resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
let sessions = root.appending(path: "claude/sessions")
let arguments = CommandLine.arguments.dropFirst()

if Array(arguments) == ["agents", "--json"] {
    let files = try FileManager.default.contentsOfDirectory(at: sessions, includingPropertiesForKeys: nil)
    let records = try files.map { try JSONSerialization.jsonObject(with: Data(contentsOf: $0)) }
    FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: records))
} else if arguments.contains("/shell-snapshots/") {
    while getppid() != 1 { usleep(50_000) }
} else {
    var info = proc_bsdinfo()
    proc_pidinfo(getpid(), PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.timeZone = TimeZone(identifier: "UTC")
    format.dateFormat = "EEE MMM d HH:mm:ss yyyy"
    var record = try JSONSerialization.jsonObject(with: Data(arguments.first!.utf8)) as! [String: Any]
    record["pid"] = getpid()
    record["procStart"] =
        record["procStart"] ?? format.string(from: Date(timeIntervalSince1970: Double(info.pbi_start_tvsec)))
    if record.removeValue(forKey: "command") != nil {
        let child = Process()
        child.executableURL = Bundle.main.executableURL
        child.arguments = ["/shell-snapshots/"]
        try child.run()
    }
    try JSONSerialization.data(withJSONObject: record).write(
        to: sessions.appending(path: "\(getpid()).json"), options: .atomic)
    sleep(60)
}
