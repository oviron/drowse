import Darwin
import Foundation

/// The exit status of a process, which a thread waits for and others ask about.
private final class Exit: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int32?
    var status: Int32? {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

/// A stdio MCP server process in its own process group, so that wrappers such as `npx` and
/// `uvx` are stopped together with the server they start.
final class ServerProcess: @unchecked Sendable {
    struct SpawnError: LocalizedError {
        let command: String
        let code: Int32
        var errorDescription: String? { "cannot start \(command): \(String(cString: strerror(code)))" }
    }

    let pid: pid_t
    /// The end of the pipe to write requests to.
    let input: Int32
    /// The end of the pipe to read responses from.
    let output: Int32

    private let exited: AsyncStream<Int32>
    private let exit = Exit()
    private let inputClosed = Once()
    private let outputClosed = Once()

    init(command: String, arguments: [String], environment: [String: String], directory: String?, log: URL?) throws {
        guard let path = Self.locate(command, in: environment["PATH"] ?? "") else {
            throw SpawnError(command: command, code: ENOENT)
        }
        var toServer: [Int32] = [0, 0]
        var fromServer: [Int32] = [0, 0]
        guard pipe(&toServer) == 0 else { throw SpawnError(command: command, code: errno) }
        guard pipe(&fromServer) == 0 else {
            let code = errno
            for end in toServer { close(end) }
            throw SpawnError(command: command, code: code)
        }
        let logFile = log.map { open($0.path, O_WRONLY | O_CREAT | O_APPEND, 0o600) } ?? -1
        let errorOutput = logFile >= 0 ? logFile : open("/dev/null", O_WRONLY)
        defer {
            close(toServer[0])
            close(fromServer[1])
            close(errorOutput)
        }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, toServer[0], 0)
        posix_spawn_file_actions_adddup2(&actions, fromServer[1], 1)
        posix_spawn_file_actions_adddup2(&actions, errorOutput, 2)
        if let directory { posix_spawn_file_actions_addchdir_np(&actions, directory) }

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        var noSignals = sigset_t()
        var allSignals = sigset_t()
        sigemptyset(&noSignals)
        sigfillset(&allSignals)
        posix_spawnattr_setsigmask(&attributes, &noSignals)
        posix_spawnattr_setsigdefault(&attributes, &allSignals)
        posix_spawnattr_setpgroup(&attributes, 0)
        posix_spawnattr_setflags(
            &attributes,
            Int16(
                POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF
                    | POSIX_SPAWN_CLOEXEC_DEFAULT))

        var argv: [UnsafeMutablePointer<CChar>?] = ([command] + arguments).map { strdup($0) } + [nil]
        var envp: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { for text in argv + envp { free(text) } }
        var child: pid_t = 0
        let code = posix_spawn(&child, path, &actions, &attributes, &argv, &envp)
        guard code == 0 else {
            close(toServer[1])
            close(fromServer[0])
            throw SpawnError(command: command, code: code)
        }
        pid = child
        input = toServer[1]
        output = fromServer[0]
        _ = fcntl(input, F_SETNOSIGPIPE, 1)
        let (stream, continuation) = AsyncStream<Int32>.makeStream()
        exited = stream
        Thread.detachNewThread { [exit, pid] in
            var status: Int32 = 0
            while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
            exit.status = status
            continuation.yield(status)
            continuation.finish()
        }
    }

    /// Waits until the process has exited, and returns its status. For one caller only.
    func waitUntilExit() async -> Int32 { await exited.first { _ in true } ?? 0 }

    /// Asks the server to leave the way MCP describes: end of input, then SIGTERM, then SIGKILL.
    func stop(grace: Duration = .seconds(4)) async {
        closeInput()
        if await !exits(within: grace) {
            killpg(pid, SIGTERM)
            if await !exits(within: grace) {
                killpg(pid, SIGKILL)
                _ = await exits(within: grace)
            }
        }
        // The leader is gone; a child it left behind is still in its group.
        killpg(pid, SIGTERM)
        closeOutput()
    }

    /// `nil` while the process runs.
    var status: Int32? { exit.status }

    func closeInput() { inputClosed.run { close(input) } }
    func closeOutput() { outputClosed.run { close(output) } }

    private func exits(within limit: Duration) async -> Bool {
        let deadline = ContinuousClock.now + limit
        while status == nil {
            if ContinuousClock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    static func locate(_ command: String, in path: String) -> String? {
        if command.contains("/") {
            let expanded = NSString(string: command).expandingTildeInPath
            return access(expanded, X_OK) == 0 ? expanded : nil
        }
        return path.split(separator: ":").map { "\($0)/\(command)" }.first { access($0, X_OK) == 0 }
    }
}
