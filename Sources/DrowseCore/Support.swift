import Foundation

public let drowseVersion = "0.3.2"

struct TimeoutError: LocalizedError {
    var errorDescription: String? { "timed out" }
}

/// Runs `work` and gives up on it after `limit`, even if it ignores cancellation.
func withTimeout<T: Sendable>(_ limit: Duration, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
        let once = Once()
        let task = Task {
            do {
                let value = try await work()
                once.run { continuation.resume(returning: value) }
            } catch {
                once.run { continuation.resume(throwing: error) }
            }
        }
        Task {
            try? await Task.sleep(for: limit)
            once.run {
                task.cancel()
                continuation.resume(throwing: TimeoutError())
            }
        }
    }
}

enum Log {
    /// Writes a line to standard error, which launchd keeps in a file.
    static func write(_ text: String) {
        let time = Date.now.formatted(
            .iso8601.year().month().day().dateSeparator(.dash).time(includingFractionalSeconds: false))
        FileHandle.standardError.write(Data("\(time) \(text)\n".utf8))
    }
}
