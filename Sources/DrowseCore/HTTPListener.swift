import Foundation
import MCP
import Network

/// A small HTTP/1.1 server for the loopback interface: keep-alive, chunked bodies and
/// server-sent event streams, which is all that MCP clients and the menu-bar app need.
public final class HTTPListener: Sendable {
    public typealias Handler = @Sendable (HTTPRequest) async -> HTTPResponse

    static let maximumHead = 64 << 10
    static let maximumBody = 64 << 20

    private let listener: NWListener
    private let handler: Handler
    private let queue = DispatchQueue(label: "drowse.http", attributes: .concurrent)

    /// - Parameter port: 0 picks a free port.
    public init(port: UInt16, handler: @escaping Handler) throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port) ?? .any)
        listener = try NWListener(using: parameters)
        self.handler = handler
    }

    /// Starts listening and returns the port.
    public func start() async throws -> UInt16 {
        listener.newConnectionHandler = { [handler, queue] connection in
            Task { await HTTPConnection(connection, queue: queue).serve(handler) }
        }
        return try await withCheckedThrowingContinuation { continuation in
            let once = Once()
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready: once.run { continuation.resume(returning: listener.port?.rawValue ?? 0) }
                case .failed(let error), .waiting(let error):
                    once.run {
                        listener.cancel()
                        continuation.resume(throwing: error)
                    }
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    public func stop() { listener.cancel() }
}

/// Runs its block the first time only.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func run(_ block: () -> Void) {
        let first = lock.withLock {
            defer { done = true }
            return !done
        }
        if first { block() }
    }
}

/// One client connection. A single task reads requests and writes responses in order.
private final class HTTPConnection: @unchecked Sendable {
    private struct Malformed: Error { let status: Int }

    private let connection: NWConnection
    private let queue: DispatchQueue
    private let chunks: AsyncStream<Data>
    private let input: AsyncStream<Data>.Continuation
    private let lock = NSLock()
    private var ended = false
    private var onEnd: (@Sendable () -> Void)?
    private var buffer = Data()

    init(_ connection: NWConnection, queue: DispatchQueue) {
        self.connection = connection
        self.queue = queue
        (chunks, input) = AsyncStream.makeStream()
    }

    func serve(_ handler: @escaping HTTPListener.Handler) async {
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.end()
            default: break
            }
        }
        connection.start(queue: queue)
        receive()
        var iterator = chunks.makeAsyncIterator()
        do {
            while let (request, keepAlive) = try await nextRequest(&iterator) {
                // The client that hangs up cancels its request.
                let task = Task { await handler(request) }
                whenEnded { task.cancel() }
                let response = await task.value
                try await write(response, keepAlive: keepAlive)
                whenEnded(nil)
                if !keepAlive { break }
            }
        } catch let error as Malformed {
            try? await write(HTTPResponse(statusCode: error.status), keepAlive: false)
        } catch {}
        connection.cancel()
    }

    // MARK: Reading

    /// Keeps one read pending all the time, so a disconnect is seen while a request is handled. The end of the
    /// client's side counts as one, as in nginx: nothing else tells that nobody listens to an event stream.
    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 << 10) {
            [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty { self.input.yield(data) }
            if isComplete || error != nil { self.end() } else { self.receive() }
        }
    }

    private func end() {
        let callback = lock.withLock {
            ended = true
            return onEnd
        }
        input.finish()
        callback?()
    }

    private func whenEnded(_ callback: (@Sendable () -> Void)?) {
        let already = lock.withLock {
            onEnd = callback
            return ended
        }
        if already { callback?() }
    }

    private func more(_ iterator: inout AsyncStream<Data>.Iterator) async throws {
        guard let chunk = await iterator.next(isolation: nil) else { throw CancellationError() }
        buffer.append(chunk)
    }

    private func line(_ iterator: inout AsyncStream<Data>.Iterator) async throws -> Data {
        while true {
            if let end = buffer.firstRange(of: Data("\r\n".utf8)) {
                let line = Data(buffer[buffer.startIndex..<end.lowerBound])
                buffer = Data(buffer[end.upperBound...])
                return line
            }
            guard buffer.count < HTTPListener.maximumHead else { throw Malformed(status: 431) }
            try await more(&iterator)
        }
    }

    private func take(_ count: Int, _ iterator: inout AsyncStream<Data>.Iterator) async throws -> Data {
        while buffer.count < count { try await more(&iterator) }
        let head = Data(buffer.prefix(count))
        buffer = Data(buffer.dropFirst(count))
        return head
    }

    private func nextRequest(_ iterator: inout AsyncStream<Data>.Iterator) async throws -> (HTTPRequest, Bool)? {
        if buffer.isEmpty {
            guard let chunk = await iterator.next(isolation: nil) else { return nil }
            buffer = chunk
        }
        let start = String(decoding: try await line(&iterator), as: UTF8.self).split(separator: " ")
        guard start.count == 3, start[2].hasPrefix("HTTP/1.") else { throw Malformed(status: 400) }
        var fields: [(name: String, value: String)] = []
        while true {
            let raw = try await line(&iterator)
            if raw.isEmpty { break }
            let text = String(decoding: raw, as: UTF8.self)
            guard let colon = text.firstIndex(of: ":"), fields.count < 200 else { throw Malformed(status: 400) }
            fields.append(
                (String(text[..<colon]), text[text.index(after: colon)...].trimmingCharacters(in: .whitespaces)))
        }
        func value(_ name: String) -> String? {
            fields.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
        }
        if value("Expect")?.lowercased() == "100-continue" {
            try await send(Data("HTTP/1.1 100 Continue\r\n\r\n".utf8))
        }
        var body: Data?
        if value("Transfer-Encoding")?.lowercased() == "chunked" {
            var whole = Data()
            while true {
                let size = String(decoding: try await line(&iterator), as: UTF8.self)
                    .split(separator: ";").first.flatMap { Int($0.trimmingCharacters(in: .whitespaces), radix: 16) }
                guard let size, size >= 0, whole.count + size <= HTTPListener.maximumBody else {
                    throw Malformed(status: 413)
                }
                if size == 0 { break }
                whole += try await take(size, &iterator)
                _ = try await line(&iterator)
            }
            while try await !line(&iterator).isEmpty {}
            body = whole
        } else if let length = value("Content-Length") {
            guard let count = Int(length), count >= 0 else { throw Malformed(status: 400) }
            guard count <= HTTPListener.maximumBody else { throw Malformed(status: 413) }
            body = try await take(count, &iterator)
        }
        let connectionHeader = value("Connection")?.lowercased()
        let keepAlive = start[2] == "HTTP/1.1" ? connectionHeader != "close" : connectionHeader == "keep-alive"
        let request = HTTPRequest(
            method: String(start[0]), headerFields: fields, body: body,
            path: String(start[1].prefix { $0 != "?" }))
        return (request, keepAlive)
    }

    // MARK: Writing

    private func write(_ response: HTTPResponse, keepAlive: Bool) async throws {
        var head =
            "HTTP/1.1 \(response.statusCode) \(HTTPURLResponse.localizedString(forStatusCode: response.statusCode))\r\n"
        for (name, value) in response.headers where name.caseInsensitiveCompare("Content-Length") != .orderedSame {
            head += "\(name): \(value)\r\n"
        }
        head += keepAlive ? "Connection: keep-alive\r\n" : "Connection: close\r\n"
        switch response.body {
        case .empty:
            try await send(Data((head + "Content-Length: 0\r\n\r\n").utf8))
        case .data(let data):
            try await send(Data((head + "Content-Length: \(data.count)\r\n\r\n").utf8) + data)
        case .stream(let events):
            try await send(Data((head + "Transfer-Encoding: chunked\r\n\r\n").utf8))
            let writing = Task {
                for try await chunk in events where !chunk.isEmpty {
                    try await self.send(Data("\(String(chunk.count, radix: 16))\r\n".utf8) + chunk + Data("\r\n".utf8))
                }
            }
            whenEnded { writing.cancel() }
            try await writing.value
            try await send(Data("0\r\n\r\n".utf8))
        }
    }

    private func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            connection.send(
                content: data,
                completion: .contentProcessed { error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                })
        }
    }
}
