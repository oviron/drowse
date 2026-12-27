// A stdio MCP server for the tests. It reads requests on one thread, so a blocking tool blocks it whole.
// Arguments: a folder where each start leaves a file, and optionally a file with a new name for `die`.
import Foundation

let arguments = CommandLine.arguments
FileManager.default.createFile(atPath: "\(arguments[1])/\(getpid())", contents: nil)
let renamed = arguments.count > 2 ? (try? String(contentsOfFile: arguments[2], encoding: .utf8)) : nil
let environment = ProcessInfo.processInfo.environment
Thread.sleep(forTimeInterval: Double(environment["FAKE_DELAY"] ?? "0")!)

let writing = NSLock()

@Sendable func send(_ message: [String: Any]) {
    let data = try! JSONSerialization.data(withJSONObject: message.merging(["jsonrpc": "2.0"]) { $1 })
    writing.withLock { FileHandle.standardOutput.write(data + Data("\n".utf8)) }
}

while let line = readLine() {
    guard let message = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
        let method = message["method"] as? String, let id = message["id"].map({ "\($0)" })
    else { continue }
    let isNumber = message["id"] is Int
    @Sendable func reply(_ result: [String: Any]) {
        send(["id": isNumber ? Int(id)! as Any : id as Any, "result": result])
    }
    @Sendable func text(_ text: String) { reply(["content": [["type": "text", "text": text]]]) }
    let parameters = message["params"] as? [String: Any] ?? [:]
    let input = parameters["arguments"] as? [String: Any] ?? [:]
    let token = (parameters["_meta"] as? [String: Any])?["progressToken"].map { "\($0)" }

    switch method {
    case "initialize":
        reply([
            "protocolVersion": "2025-06-18", "capabilities": ["tools": [String: Any](), "prompts": [String: Any]()],
            "serverInfo": ["name": "fake", "version": "1.2.3"], "instructions": "how to use fake",
        ])
    case "tools/list":
        let names = ["pid", "slow", renamed ?? "die", "hang", "wait", "block", "farewell"]
        reply(["tools": names.map { ["name": $0, "inputSchema": ["type": "object"], "x-extra": 1] as [String: Any] }])
    case "prompts/list": reply(["prompts": [["name": "greet"]]])
    case "ping": reply([:])
    case "tools/call" where (parameters["_meta"] as? [String: Any])?.keys.contains { $0.hasPrefix("io.model") } == true:
        // As the official Python SDK does on a connection that began with a handshake.
        send(["id": isNumber ? Int(id)! as Any : id as Any, "error": ["code": -32600, "message": "wrong era"]])
    case "tools/call":
        switch parameters["name"] as? String {
        case "pid": text("\(getpid())")
        case "die": exit(1)
        case "farewell":
            text("bye")
            exit(0)
        case "hang":
            Thread.sleep(forTimeInterval: 30)
            text("late")
        case "block":
            Thread.sleep(forTimeInterval: input["seconds"] as! Double)
            text("done")
        case "wait": DispatchQueue.global().asyncAfter(deadline: .now() + 20) { text("late") }
        case "slow":
            if let token {
                send([
                    "method": "notifications/progress",
                    "params": ["progressToken": token, "progress": 1, "total": 2, "message": "half"],
                ])
            }
            let path = input["path"] as! String
            FileManager.default.createFile(atPath: path + ".begun", contents: nil)
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                FileManager.default.createFile(atPath: path, contents: nil)
                text("done")
            }
        default: reply(["content": [[String: Any]](), "isError": true])
        }
    default:
        send(["id": isNumber ? Int(id)! as Any : id as Any, "error": ["code": -32601, "message": "no \(method)"]])
    }
}

// The end of input: finish the work, which takes time.
if let folder = environment["FAKE_LAST_WORK"] {
    let work = "\(folder)/work-\(getpid())"
    FileManager.default.createFile(atPath: work + ".begun", contents: nil)
    Thread.sleep(forTimeInterval: 5)
    FileManager.default.createFile(atPath: work, contents: nil)
}
