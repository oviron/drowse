import CryptoKit
import Foundation
import MCP
import System

/// One stdio server: its cached catalog and at most one running process, shared by all clients.
actor Backend {
    /// What a client learns when it connects. Kept on disk, so that connecting starts nothing.
    struct Catalog: Codable, Sendable {
        var stamp: String
        var version: String
        var instructions: String?
        var tools: [Tool]
        /// Features the server has that Drowse does not pass on.
        var notShared: [String]
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    private final class Live: Sendable {
        let process: ServerProcess
        let client: Client
        let stamp: String

        init(process: ServerProcess, client: Client, stamp: String) {
            self.process = process
            self.client = client
            self.stamp = stamp
        }

        func answers(within limit: Duration) async -> Bool {
            let client = client
            return (try? await withTimeout(limit) { try await client.ping() }) != nil
        }

        func stop(grace: Duration) async {
            await client.disconnect()
            await process.stop(grace: grace)
        }
    }

    typealias Progress = @Sendable (ProgressNotification.Parameters) async -> Void

    private static let connectionMarks = Set(
        ["protocolVersion", "clientInfo", "clientCapabilities", "logLevel"].map { "io.modelcontextprotocol/\($0)" })
    static let startTimeout: Duration = .seconds(60)

    nonisolated let name: String
    let spec: ServerSpec
    private let environment: [String: String]
    private let cache: URL
    private let log: URL
    private let pingTimeout: Duration

    private(set) var catalog: Catalog?
    private var endpoint: StatelessHTTPServerTransport?
    private var live: Live?
    private var opening: Task<Live, any Error>?
    /// The end of the last process. The next one waits for it: they may use the same account or files.
    private var stopping: Task<Void, Never>?
    /// Calls that hold or are about to hold the process.
    private var waiting = 0
    private var active = 0
    private var lastUsed = ContinuousClock.now
    private var starts = 0
    /// Whether the process has served a call. One started only for its list of tools stops sooner.
    private var isUsed = false
    /// Set when the server is removed or Drowse stops. No process starts after that.
    private var isClosed = false
    private var lastError: String?
    private var progress: [ProgressToken: Progress] = [:]
    private var queue: Task<Void, Never>?
    private var reaper: Task<Void, Never>?

    init(
        name: String, spec: ServerSpec, environment: [String: String], paths: Paths,
        pingTimeout: Duration = .seconds(5), after predecessor: Task<Void, Never>? = nil
    ) {
        self.name = name
        self.spec = spec
        self.environment = environment.merging(spec.env) { $1 }
        self.pingTimeout = pingTimeout
        stopping = predecessor
        cache = paths.catalogs.appending(path: "\(name).json")
        log = paths.logs.appending(path: "\(name).log")
        catalog = (try? Data(contentsOf: cache)).flatMap { try? JSONDecoder().decode(Catalog.self, from: $0) }
    }

    // MARK: Requests from clients

    func respond(to request: HTTPRequest) async -> HTTPResponse {
        do {
            if catalog == nil { _ = try await refresh() }
            return try await currentEndpoint().handleRequest(request)
        } catch {
            return .error(statusCode: 503, .internalError(error.localizedDescription))
        }
    }

    private func currentEndpoint() async throws -> StatelessHTTPServerTransport {
        if let endpoint { return endpoint }
        let server = Server(
            info: Implementation(name: name, version: catalog?.version ?? ""), instructions: catalog?.instructions,
            capabilities: Server.Capabilities(tools: .init()))
        await server.setHandler(for: ListTools.self) { [weak self] _, _ in
            ListTools.Result(tools: try await self?.listTools() ?? [])
        }
        await server.setHandler(for: CallTool.self) { [weak self] parameters, context in
            guard let self else { throw MCPError.connectionClosed }
            // Detached: a client that leaves must not cut a call short halfway through its work.
            return try await Task.detached {
                try await self.call(parameters) { update in
                    try? await context.reportProgress(update.progress, total: update.total, message: update.message)
                }
            }.value
        }
        let transport = StatelessHTTPServerTransport()
        try await server.start(transport: transport)
        if let endpoint {
            await server.stop()
            return endpoint
        }
        endpoint = transport
        return transport
    }

    private func listTools() async throws -> [Tool] {
        do {
            try await refresh()
        } catch {
            guard catalog != nil else { throw error }
            note("serving the old tool list: \(error.localizedDescription)")
        }
        return catalog?.tools ?? []
    }

    /// Rebuilds the catalog if the server changed since it was cached.
    @discardableResult
    func refresh() async throws -> Bool {
        guard await catalog?.stamp != currentStamp() else { return false }
        waiting += 1
        defer { waiting -= 1 }
        _ = try await open()
        return true
    }

    func call(_ parameters: CallTool.Parameters, progress report: @escaping Progress) async throws -> CallTool.Result {
        waiting += 1
        guard spec.serial else { return try await run(parameters, progress: report) }
        let previous = queue
        let turn = Task { () -> Swift.Result<CallTool.Result, any Error> in
            await previous?.value
            do { return .success(try await self.run(parameters, progress: report)) } catch { return .failure(error) }
        }
        queue = Task { _ = await turn.value }
        return try await turn.value.get()
    }

    private func run(_ parameters: CallTool.Parameters, progress report: @escaping Progress) async throws
        -> CallTool.Result
    {
        var current: Live
        do {
            repeat { current = try await open() } while live !== current
        } catch {
            waiting -= 1
            throw error
        }
        waiting -= 1
        active += 1
        isUsed = true
        let token = ProgressToken.string(UUID().uuidString)
        progress[token] = report
        defer {
            progress[token] = nil
            active -= 1
            lastUsed = .now
        }
        // The marks of the client's own connection mean nothing on the server's, and old servers refuse them.
        var meta = Metadata(fields: (parameters.meta?.fields ?? [:]).filter { !Self.connectionMarks.contains($0.key) })
        meta.progressToken = token
        do {
            return try await current.client.callTool(name: parameters.name, arguments: parameters.arguments, meta: meta)
        } catch {
            if spec.serial, error is RequestTimeoutError, live === current {
                // The server may still be at work on it, and the next call must not overlap.
                live = nil
                await retire(current).value
                throw error
            }
            // Another call may be keeping the process busy; the last one to finish decides.
            if live === current, active == 1, await !current.answers(within: pingTimeout), live === current,
                active == 1
            {
                note("\(parameters.name) failed and the process does not answer")
                live = nil
                retire(current)
            }
            throw error
        }
    }

    // MARK: The process

    private func open() async throws -> Live {
        if let opening { return try await opening.value }
        let task = Task { try await self.ensureLive() }
        opening = task
        defer { opening = nil }
        return try await task.value
    }

    private func ensureLive() async throws -> Live {
        guard !isClosed else { throw Failure("\(name) was removed from Drowse") }
        let stamp = await currentStamp()
        if let live, active == 0 {
            var usable = live.stamp == stamp
            if usable { usable = await live.answers(within: pingTimeout) }
            if !usable, active == 0 {
                if self.live === live { self.live = nil }
                await retire(live).value
            }
        }
        if let live { return live }
        await stopping?.value
        do {
            let started = try await start(stamp)
            guard !isClosed else {
                await retire(started).value
                throw Failure("\(name) was removed from Drowse")
            }
            live = started
            lastError = nil
            return started
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    @discardableResult
    private func retire(_ gone: Live) -> Task<Void, Never> {
        let task = Task { [previous = stopping, grace = spec.grace] in
            await previous?.value
            await gone.stop(grace: .seconds(grace))
        }
        stopping = task
        return task
    }

    private func start(_ stamp: String) async throws -> Live {
        trimLog()
        let process = try ServerProcess(
            command: spec.command, arguments: spec.args, environment: environment, directory: spec.cwd, log: log)
        // Every stdio server knows the handshake; one that dropped it is asked again without.
        let attempts = [Client.ProtocolMode.handshake, .automatic].map { mode in
            (
                mode,
                StdioTransport(
                    input: FileDescriptor(rawValue: process.output), output: FileDescriptor(rawValue: process.input),
                    maximumMessageLength: 256 << 20)
            )
        }
        do {
            let (client, info, tools, extra) = try await withTimeout(Self.startTimeout) { [spec] in
                let client: Client
                let info: Client.ConnectionInfo
                do {
                    (client, info) = try await Self.connect(attempts[0].1, mode: attempts[0].0, spec: spec)
                } catch let error as MCPError {
                    if case .connectionClosed = error { throw error }
                    await attempts[0].1.disconnect()
                    (client, info) = try await Self.connect(attempts[1].1, mode: attempts[1].0, spec: spec)
                }
                let (tools, extra) = try await Self.offer(of: client, info)
                return (client, info, tools, extra)
            }
            await client.addNotificationHandler(for: ProgressNotification.self) { [weak self] message in
                await self?.forward(message.params)
            }
            let live = Live(process: process, client: client, stamp: stamp)
            Task { [weak self] in
                let status = await process.waitUntilExit()
                await self?.exited(live, status: status)
            }
            publish(
                Catalog(
                    stamp: stamp, version: info.serverInfo?.version ?? "", instructions: info.instructions,
                    tools: tools, notShared: extra))
            lastUsed = .now
            starts += 1
            isUsed = false
            watchIdleness()
            note("started, \(tools.count) tools")
            return live
        } catch {
            // Nothing may read or write a descriptor after it is closed.
            for (_, transport) in attempts { await transport.disconnect() }
            await process.stop(grace: .seconds(1))
            throw Failure("\(name) did not start: \(error.localizedDescription)")
        }
    }

    private static func connect(_ transport: StdioTransport, mode: Client.ProtocolMode, spec: ServerSpec)
        async throws -> (Client, Client.ConnectionInfo)
    {
        var configuration = Client.Configuration.default
        configuration.protocolMode = mode
        configuration.requestTimeout = RequestTimeout(.seconds(spec.timeout))
        let client = Client(name: "drowse", version: drowseVersion, configuration: configuration)
        return (client, try await client.connect(transport: transport))
    }

    /// The tools of a server, and the names of what else it has.
    private static func offer(of client: Client, _ info: Client.ConnectionInfo) async throws -> ([Tool], [String]) {
        var tools: [Tool] = []
        var cursor: String?
        repeat {
            let page = try await client.listTools(cursor: cursor)
            tools += page.tools
            cursor = page.nextCursor
        } while cursor != nil
        var extra: [String] = []
        if info.capabilities.resources != nil, (try? await client.listResources().resources.isEmpty) == false {
            extra.append("resources")
        }
        if info.capabilities.prompts != nil, (try? await client.listPrompts().prompts.isEmpty) == false {
            extra.append("prompts")
        }
        return (tools, extra)
    }

    private func publish(_ new: Catalog) {
        let connectionChanged = catalog?.version != new.version || catalog?.instructions != new.instructions
        catalog = new
        // Requests in flight keep the old endpoint until they end.
        if connectionChanged { endpoint = nil }
        do {
            try Paths.write(JSONEncoder().encode(new), to: cache)
        } catch {
            note("cannot save the tool list: \(error.localizedDescription)")
        }
    }

    private func forward(_ update: ProgressNotification.Parameters) async {
        await progress[update.progressToken]?(update)
    }

    private func exited(_ gone: Live, status: Int32) async {
        note("stopped (status \(status))")
        guard live === gone else { return }
        live = nil
        // Its last answer may still be on the way.
        _ = try? await withTimeout(.seconds(2)) { try await gone.client.waitUntilDisconnected() }
        await retire(gone).value
    }

    private func watchIdleness() {
        guard reaper == nil else { return }
        let pause = Duration.seconds(min(max(spec.idle / 4, 0.1), 15))
        reaper = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: pause)
                guard await self?.stopIfIdle() == false else { return }
            }
        }
    }

    /// Returns whether there is nothing left to watch.
    private func stopIfIdle() async -> Bool {
        guard let live else {
            reaper = nil
            return true
        }
        let patience = isUsed ? spec.idle : min(spec.idle, 10)
        guard waiting == 0, active == 0, ContinuousClock.now - lastUsed > .seconds(patience) else { return false }
        self.live = nil
        reaper = nil
        await retire(live).value
        return true
    }

    /// Stops the process now unless a call is using it.
    func stopNow() async -> Bool {
        guard waiting == 0, active == 0 else { return false }
        let current = live
        live = nil
        if let current { await retire(current).value }
        return true
    }

    /// Lets running calls finish, then stops the process for good.
    func shutdown(limit: Duration) async {
        let deadline = ContinuousClock.now + limit
        while waiting + active > 0, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        isClosed = true
        reaper?.cancel()
        if let live { retire(live) }
        live = nil
        await stopping?.value
    }

    /// Stops the process and removes what is known about the server.
    func discard() async {
        await shutdown(limit: .seconds(60))
        try? FileManager.default.removeItem(at: cache)
    }

    // MARK: Details

    var status: ServerStatus {
        ServerStatus(
            name: name, pid: live?.process.pid, activeCalls: active, starts: starts, tools: catalog?.tools.count ?? 0,
            notShared: catalog?.notShared ?? [], error: lastError,
            memory: live.map { ProcessTree.memory(of: $0.process.pid) } ?? 0)
    }

    /// Changes when the command, its settings or its code on disk changes.
    private func currentStamp() async -> String {
        let (spec, environment) = (spec, environment)
        return await Task.detached {
            var hash = SHA256()
            hash.update(data: (try? JSONEncoder.readable.encode(spec)) ?? Data())
            var files = [ServerProcess.locate(spec.command, in: environment["PATH"] ?? "") ?? spec.command]
            files += spec.args.filter { $0.hasPrefix("/") }
            for path in spec.watch.map({ NSString(string: $0).expandingTildeInPath }) {
                let inside = FileManager.default.enumerator(atPath: path)?.compactMap { "\(path)/\($0)" } ?? []
                files += inside.isEmpty ? [path] : inside.sorted()
            }
            for file in files {
                let real = URL(fileURLWithPath: file).resolvingSymlinksInPath().path
                var info = stat()
                guard stat(real, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { continue }
                hash.update(
                    data: Data("\(real):\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec);".utf8))
            }
            return hash.finalize().map { String(format: "%02x", $0) }.joined()
        }.value
    }

    private func trimLog() {
        let size = (try? FileManager.default.attributesOfItem(atPath: log.path)[.size] as? Int) ?? 0
        if size > 5 << 20 { try? FileManager.default.removeItem(at: log) }
    }

    private nonisolated func note(_ text: String) { Log.write("\(name): \(text)") }
}
