import Foundation

/// Talks to the running service. The menu-bar app and the command line both use it.
public struct Control: Sendable {
    public struct Failure: LocalizedError, Sendable {
        public let errorDescription: String?
    }

    /// The service does not answer.
    public struct NotRunning: LocalizedError, Sendable {
        public let errorDescription: String? = "Drowse is not running. Start it with \"drowse install\"."
    }

    private let paths: Paths

    public init(paths: Paths = Paths()) { self.paths = paths }

    public func status() async throws -> Status { try await send("GET", "status") }

    /// Puts one session to sleep, or all that can.
    @discardableResult
    public func sleep(_ id: String? = nil) async throws -> [SessionStatus] {
        try await send("POST", "sleep", ["id": id])
    }

    @discardableResult
    public func save(_ settings: SleepSettings) async throws -> SleepSettings {
        try await send("PUT", "settings", settings)
    }

    public func stop(server: String) async throws { _ = try await data("POST", "servers/\(server)/stop", nil) }

    public func clientServers() async throws -> [ClientServer] { try await send("GET", "clients") }

    @discardableResult
    public func share(_ server: ClientServer, force: Bool = false) async throws -> ShareResult {
        try await send("POST", "share", ShareRequest(client: server.client, name: server.name, force: force))
    }

    /// Gives a server, or all of them, back to the clients. Returns notes about entries left as they are.
    @discardableResult
    public func unshare(_ server: String? = nil) async throws -> [String] {
        try await send("POST", "unshare", UnshareRequest(server: server))
    }

    private func send<T: Decodable>(_ method: String, _ path: String) async throws -> T {
        try JSONDecoder.dates.decode(T.self, from: try await data(method, path, nil))
    }

    private func send<T: Decodable>(_ method: String, _ path: String, _ body: some Encodable) async throws -> T {
        try JSONDecoder.dates.decode(T.self, from: try await data(method, path, JSONEncoder().encode(body)))
    }

    private func data(_ method: String, _ path: String, _ body: Data?) async throws -> Data {
        guard let token = try? String(contentsOf: paths.token, encoding: .utf8) else { throw NotRunning() }
        let port = (try? Config.load(paths.config).port) ?? Config().port
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/api/\(path)")!)
        request.httpMethod = method
        request.httpBody = body
        request.timeoutInterval = 90
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let reply: (Data, URLResponse)
        do { reply = try await URLSession.shared.data(for: request) } catch { throw NotRunning() }
        let code = (reply.1 as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            let error = try? JSONDecoder().decode(APIError.self, from: reply.0).error
            throw Failure(
                errorDescription: error ?? (code == 401 ? "another program uses port \(port)" : "error \(code)"))
        }
        return reply.0
    }
}
