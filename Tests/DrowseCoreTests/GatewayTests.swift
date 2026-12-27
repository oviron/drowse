import Foundation
import MCP
import Testing

@testable import DrowseCore

@Suite(.timeLimit(.minutes(1)))
struct GatewayTests {
    let sandbox: Sandbox
    init() throws { sandbox = try Sandbox() }

    @Test(arguments: [Client.ProtocolMode.handshake, .stateless(version: "2026-07-28")])
    func cachedCatalogStartsNothingUntilACall(mode: Client.ProtocolMode) async throws {
        let sandbox = sandbox
        try await sandbox.gateway(sandbox.fake()) { _ in
            #expect(
                await eventually {
                    sandbox.starts == 1
                        && FileManager.default.fileExists(
                            atPath: sandbox.paths.catalogs.appending(path: "fake.json").path)
                })
        }
        let before = sandbox.starts
        try await sandbox.gateway(sandbox.fake()) { port in
            try await connected(port, mode: mode) { client in
                let info = try #require(await client.connectionInfo)
                #expect(info.instructions == "how to use fake")
                #expect(info.serverInfo?.version == "1.2.3")
                let tools = try await client.listTools().tools
                #expect(tools.map(\.name) == ["pid", "slow", "die", "hang", "wait", "block", "farewell"])
                #expect(sandbox.starts == before)
                let pid = try await client.pid()
                #expect(pid > 0)
            }
        }
    }

    @Test func clientsShareOneProcessAndItStops() async throws {
        let sandbox = sandbox
        // Long enough for a slow machine to connect every client before the server may stop.
        try await sandbox.gateway(sandbox.fake { $0.idle = 5 }) { port in
            let pids = try await withThrowingTaskGroup(of: pid_t.self) { group in
                for _ in 0..<15 { group.addTask { try await connected(port) { try await $0.pid() } } }
                return try await group.reduce(into: Set()) { $0.insert($1) }
            }
            #expect(pids.count == 1)
            #expect(isAlive(pids.first!))
            #expect(await eventually { !isAlive(pids.first!) })
        }
        #expect(sandbox.starts == 1)
    }

    @Test func nextProcessWaitsUntilTheLastOneHasFinishedItsWork() async throws {
        try await sandbox.gateway(
            sandbox.fake {
                $0.idle = 0.5
                $0.grace = 20
                $0.env = ["FAKE_LAST_WORK": sandbox.root.path]
            }
        ) { port in
            let before = try await connected(port) { try await $0.pid() }
            let work = sandbox.root.appending(path: "work-\(before)").path
            #expect(await eventually { FileManager.default.fileExists(atPath: work + ".begun") })
            #expect(isAlive(before))
            #expect(try await connected(port) { try await $0.pid() } != before)
            #expect(FileManager.default.fileExists(atPath: work))
            #expect(!isAlive(before))
        }
    }

    @Test func crashFailsTheCallAndTheNextOneRecovers() async throws {
        try await sandbox.gateway(sandbox.fake()) { port in
            try await connected(port) { client in
                let before = try await client.pid()
                await #expect(throws: (any Error).self) { try await client.text("die") }
                #expect(try await client.pid() != before)
            }
        }
    }

    @Test func disconnectDoesNotInterruptACall() async throws {
        let done = sandbox.root.appending(path: "done").path
        try await sandbox.gateway(sandbox.fake()) { port in
            let call = Task { try await connected(port) { try await $0.text("slow", ["path": .string(done)]) } }
            #expect(await eventually { FileManager.default.fileExists(atPath: done + ".begun") })
            call.cancel()
            _ = await call.result
            #expect(await eventually { FileManager.default.fileExists(atPath: done) })
        }
    }

    @Test func progressReachesTheClient() async throws {
        let path = sandbox.root.appending(path: "x").path
        try await sandbox.gateway(sandbox.fake()) { port in
            try await connected(port) { client in
                let (updates, sink) = AsyncStream<ProgressNotification.Parameters>.makeStream()
                await client.addNotificationHandler(for: ProgressNotification.self) { sink.yield($0.params) }
                let meta = Metadata(progressToken: .string("mine"))
                _ = try await client.callTool(name: "slow", arguments: ["path": .string(path)], meta: meta)
                let update = await updates.first { _ in true }
                #expect(update?.progressToken == .string("mine"))
                #expect(update?.progress == 1 && update?.total == 2 && update?.message == "half")
            }
        }
    }

    @Test func changedCodeReplacesProcessAndCatalog() async throws {
        let code = sandbox.root.appending(path: "code")
        try "die".write(to: code, atomically: true, encoding: .utf8)
        try await sandbox.gateway(sandbox.fake(extra: [code.path])) { port in
            try await connected(port) { client in
                let before = try await client.pid()
                try "renamed".write(to: code, atomically: true, encoding: .utf8)
                #expect(try await client.listTools().tools.map(\.name).contains("renamed"))
                #expect(try await client.pid() != before)
                #expect(!isAlive(before))
            }
        }
    }

    @Test func clientLeavingDuringStartDoesNotBreakIt() async throws {
        try await sandbox.gateway(
            sandbox.fake {
                // Shorter than the start, but long enough for a slow machine to make the call after it.
                $0.idle = 2.5
                $0.env = ["FAKE_DELAY": "3"]
            }
        ) { port in
            let call = Task { try await connected(port) { try await $0.pid() } }
            try await Task.sleep(for: .milliseconds(300))
            call.cancel()
            _ = await call.result
            let pid = try await connected(port) { try await $0.pid() }
            #expect(isAlive(pid))
        }
        #expect(sandbox.starts == 1)
    }

    @Test func queuedCallsSurviveACrash() async throws {
        try await sandbox.gateway(sandbox.fake { $0.serial = true }) { port in
            try await connected(port) { client in
                let first = Task { try await client.text("die") }
                try await Task.sleep(for: .milliseconds(50))
                async let second = client.pid()
                async let third = client.pid()
                let pids = try await [second, third]
                #expect(pids[0] == pids[1])
                await #expect(throws: (any Error).self) { try await first.value }
            }
        }
    }

    @Test func lastAnswerOfAServerThatExitsArrives() async throws {
        try await sandbox.gateway(sandbox.fake()) { port in
            try await connected(port) { client in
                for _ in 0..<20 {
                    let answer = try await client.text("farewell")
                    #expect(answer == "bye")
                }
            }
        }
    }

    @Test func serialCallsDoNotOverlapAfterATimeout() async throws {
        try await sandbox.gateway(
            sandbox.fake {
                $0.serial = true
                $0.timeout = 0.5
            }
        ) { port in
            try await connected(port) { client in
                let before = try await client.pid()
                await #expect(throws: (any Error).self) { try await client.text("wait") }
                #expect(try await client.pid() != before)
                #expect(!isAlive(before))
            }
        }
    }

    @Test func removedServerDoesNotStartAgain() async throws {
        let backend = Backend(
            name: "fake", spec: sandbox.fake { $0.serial = true }, environment: [:], paths: sandbox.paths)
        try sandbox.paths.prepare()
        let first = Task { try await backend.call(.init(name: "wait")) { _ in } }
        #expect(await eventually { await backend.status.activeCalls == 1 })
        let second = Task { try await backend.call(.init(name: "pid")) { _ in } }
        try await Task.sleep(for: .milliseconds(100))
        await backend.shutdown(limit: .milliseconds(100))
        for call in [first, second] { await #expect(throws: (any Error).self) { try await call.value } }
        #expect(sandbox.starts == 1)
        #expect(await backend.status.pid == nil)
    }

    @Test func hungCallTimesOutAndItsProcessIsReplaced() async throws {
        try await sandbox.gateway(sandbox.fake { $0.timeout = 0.5 }, pingTimeout: .milliseconds(500)) { port in
            try await connected(port) { client in
                let before = try await client.pid()
                await #expect(throws: (any Error).self) { try await client.text("hang") }
                #expect(try await client.pid() != before)
                #expect(await eventually { !isAlive(before) })
            }
        }
    }

    @Test func failedCallDoesNotKillABusyNeighbour() async throws {
        try await sandbox.gateway(sandbox.fake { $0.timeout = 2 }, pingTimeout: .milliseconds(300)) { port in
            try await connected(port) { client in
                let stuck = Task { try await client.text("wait") }
                try await Task.sleep(for: .milliseconds(1200))
                #expect(try await client.text("block", ["seconds": 1.6]) == "done")
                await #expect(throws: (any Error).self) { try await stuck.value }
            }
        }
    }

    @Test func slowServerWithACatalogAnswersAtOnce() async throws {
        let sandbox = sandbox
        try await sandbox.gateway(sandbox.fake()) { port in try await connected(port) { _ in } }
        let began = ContinuousClock.now
        try await sandbox.gateway(sandbox.fake { $0.env = ["FAKE_DELAY": "3"] }) { port in
            try await connected(port) { _ in #expect(ContinuousClock.now - began < .seconds(2)) }
        }
    }

    @Test func serverThatCannotStartSaysWhy() async throws {
        var spec = sandbox.fake()
        spec.command = "no-such-program"
        try await sandbox.gateway(spec) { port in
            let error = await #expect(throws: (any Error).self) { try await connected(port) { _ in } }
            #expect("\(error!)".contains("503"))
        }
    }

    @Test func serverThatExitsAtOnceLeavesNothingBehind() async throws {
        var spec = sandbox.fake()
        spec.command = "/usr/bin/true"
        let before = try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count
        try await sandbox.gateway(spec) { port in
            for _ in 0..<150 { #expect(await post(port, "/fake/mcp") == 503) }
        }
        let after = try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count
        // Other tests open some at the same time; a leak would leave 300.
        #expect(after < before + 150)
    }

    @Test func removedServerIsGoneAndNewOneAppears() async throws {
        let sandbox = sandbox
        try await sandbox.gateway(sandbox.fake()) { port in
            let pid = try await connected(port) { try await $0.pid() }
            var config = Config()
            config.servers = ["other": sandbox.fake()]
            try config.save(sandbox.paths.config)
            #expect(await eventually { !isAlive(pid) })
            #expect(await post(port, "/fake/mcp") == 404)
            #expect(await post(port, "/other/mcp") == 200)
        }
    }

    @Test func webPagesAndStrangersAreRejected() async throws {
        try await sandbox.gateway(sandbox.fake()) { port in
            #expect(await post(port, "/fake/mcp") == 200)
            #expect(await post(port, "/fake/mcp", ["Origin": "https://evil.example"]) == 403)
            #expect(await post(port, "/fake/mcp", ["Host": "evil.example"]) == 421)
            #expect(await post(port, "/api/sleep") == 401)
            #expect(await post(port, "/api/sleep", ["Authorization": "Bearer guess"]) == 401)
        }
    }
}

/// Sends a request by hand, because URLSession does not let a test set `Host`.
func post(_ port: UInt16, _ path: String, _ headers: [String: String] = [:]) async -> Int {
    var arguments = ["-s", "-o", "/dev/null", "-w", "%{http_code}", "-X", "POST", "http://127.0.0.1:\(port)\(path)"]
    let defaults = ["Content-Type": "application/json", "Accept": "application/json, text/event-stream"]
    for (name, value) in defaults.merging(headers, uniquingKeysWith: { $1 }) {
        arguments += ["-H", "\(name): \(value)"]
    }
    arguments += ["-d", #"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#]
    // On a thread of its own: a wait on the shared ones would hold up the gateway that has to answer.
    let output = await withCheckedContinuation { continuation in
        Thread.detachNewThread { [arguments] in
            continuation.resume(returning: run("/usr/bin/curl", arguments, limit: 20))
        }
    }
    return Int(String(decoding: output ?? Data(), as: UTF8.self)) ?? 0
}
