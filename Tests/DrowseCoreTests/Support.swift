import Foundation
import MCP
import Testing

@testable import DrowseCore

private final class Marker {}

/// The products of this build.
let products = Bundle(for: Marker.self).bundleURL.deletingLastPathComponent()

/// A folder that is removed with the value.
final class Sandbox: Sendable {
    let root: URL
    let paths: Paths

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "drowse-\(UUID().uuidString)")
        paths = Paths(environment: ["DROWSE_HOME": root.path])
        try FileManager.default.createDirectory(at: root.appending(path: "pids"), withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    var starts: Int {
        (try? FileManager.default.contentsOfDirectory(atPath: root.appending(path: "pids").path).count) ?? 0
    }

    func fake(extra: [String] = [], _ edit: (inout ServerSpec) -> Void = { _ in }) -> ServerSpec {
        var spec = ServerSpec(
            command: products.appending(path: "FakeServer").path,
            args: [root.appending(path: "pids").path] + extra)
        edit(&spec)
        return spec
    }

    /// Runs a daemon with one server, `fake`, for the length of `body`.
    func gateway<T: Sendable>(
        _ spec: ServerSpec, pingTimeout: Duration = .seconds(5), _ body: @Sendable (UInt16) async throws -> T
    ) async throws -> T {
        try paths.prepare()
        var config = Config()
        config.servers = ["fake": spec]
        try config.save(paths.config)
        let daemon = try Daemon(paths: paths, environment: ["PATH": "/usr/bin:/bin"], pingTimeout: pingTimeout)
        try await daemon.start(port: 0)
        do {
            let result = try await body(daemon.port)
            await daemon.stop(limit: .zero)
            return result
        } catch {
            await daemon.stop(limit: .zero)
            throw error
        }
    }
}

func connected<T: Sendable>(
    _ port: UInt16, mode: Client.ProtocolMode = .handshake, _ body: @Sendable (Client) async throws -> T
) async throws -> T {
    var configuration = Client.Configuration.default
    configuration.protocolMode = mode
    let client = Client(name: "test", version: "1", configuration: configuration)
    try await client.connect(
        transport: HTTPClientTransport(
            endpoint: URL(string: "http://127.0.0.1:\(port)/fake/mcp")!, opensStandaloneStream: false))
    do {
        let result = try await body(client)
        await client.disconnect()
        return result
    } catch {
        await client.disconnect()
        throw error
    }
}

extension Client {
    func text(_ tool: String, _ arguments: [String: Value] = [:]) async throws -> String {
        let result = try await callTool(name: tool, arguments: arguments)
        guard case .text(let text, _, _)? = result.content.first else { return "" }
        return text
    }

    func pid() async throws -> pid_t { try #require(pid_t(try await text("pid"))) }
}

func isAlive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 }

/// Waits for something that happens soon.
func eventually(within limit: Duration = .seconds(10), _ condition: () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + limit
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(30))
    }
    return false
}
