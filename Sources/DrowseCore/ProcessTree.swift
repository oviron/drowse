import Darwin
import Foundation

/// What the kernel says about running processes.
struct ProcessTree: Sendable {
    struct Entry: Sendable {
        let pid: pid_t
        let parent: pid_t
        let owner: uid_t
        let started: Date
    }

    let entries: [pid_t: Entry]
    private let children: [pid_t: [pid_t]]

    static func current() -> ProcessTree {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return ProcessTree(entries: pids.prefix(Int(max(count, 0))).compactMap(entry))
    }

    init(entries: [Entry]) {
        self.entries = Dictionary(entries.map { ($0.pid, $0) }, uniquingKeysWith: { $1 })
        children = Dictionary(grouping: entries, by: \.parent).mapValues { $0.map(\.pid) }
    }

    static func entry(_ pid: pid_t) -> Entry? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        let started = Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000
        return Entry(
            pid: pid, parent: pid_t(info.pbi_ppid), owner: info.pbi_uid, started: Date(timeIntervalSince1970: started))
    }

    func childIDs(of pid: pid_t) -> [pid_t] { children[pid] ?? [] }

    /// The process and everything below it.
    func family(of pid: pid_t) -> [pid_t] {
        var found: [pid_t] = [pid]
        var next = 0
        while next < found.count {
            found += childIDs(of: found[next]).filter { !found.contains($0) }
            next += 1
        }
        return found
    }

    /// Bytes as Activity Monitor counts them, compressed memory included.
    static func footprint(_ pid: pid_t) -> Int64 {
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return result == 0 ? Int64(usage.ri_phys_footprint) : 0
    }

    func memory(of pid: pid_t) -> Int64 { family(of: pid).reduce(0) { $0 + Self.footprint($1) } }

    static func memory(of pid: pid_t) -> Int64 { current().memory(of: pid) }

    static func path(_ pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : nil
    }

    static func arguments(_ pid: pid_t) -> [String] {
        var query = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&query, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&query, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return [] }
        let count = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        // argc, the executable's path, padding, then the arguments, each ending in a zero.
        let rest = bytes[4..<size].drop { $0 != 0 }.drop { $0 == 0 }
        return rest.split(separator: 0, maxSplits: count, omittingEmptySubsequences: false).prefix(count)
            .map { String(decoding: $0, as: UTF8.self) }
    }
}

enum MemoryPressure {
    /// 1 is normal, 2 is a warning, 4 is critical.
    static var level: Int {
        var level: Int32 = 1
        var size = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0)
        return Int(level)
    }
}
