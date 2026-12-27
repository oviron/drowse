import Darwin
import Foundation

/// Runs a program and returns what it prints, or `nil` if it fails or takes too long.
func run(_ program: String, _ arguments: [String], environment: [String: String]? = nil, limit: TimeInterval) -> Data? {
    guard
        let process = try? ServerProcess(
            command: program, arguments: arguments, environment: environment ?? ProcessInfo.processInfo.environment,
            directory: nil, log: nil)
    else { return nil }
    process.closeInput()
    defer { process.closeOutput() }
    let deadline = Date().addingTimeInterval(limit)
    var result = Data()
    var buffer = [UInt8](repeating: 0, count: 64 << 10)
    while Date() < deadline {
        var descriptor = pollfd(fd: process.output, events: Int16(POLLIN), revents: 0)
        if poll(&descriptor, 1, 100) > 0 {
            let count = read(process.output, &buffer, buffer.count)
            if count > 0 {
                result += buffer.prefix(count)
                continue
            }
            // The end of output comes just before the end of the program.
            while process.status == nil, Date() < deadline { usleep(2000) }
        }
        // A child that outlives the program may hold its output open; it is not waited for.
        if let status = process.status { return status == 0 ? result : nil }
    }
    killpg(process.pid, SIGKILL)
    return nil
}
