import Foundation
import Testing

@testable import DrowseCore

@Suite(.timeLimit(.minutes(1)))
struct ClientsTests {
    let sandbox: Sandbox
    init() throws { sandbox = try Sandbox() }

    private var clients: Clients {
        Clients(home: sandbox.root, ledger: sandbox.root.appending(path: "ledger.json"), environment: [:])
    }

    @Test(arguments: [ClientKind.claudeCode, .cursor, .antigravity])
    func jsonConfigComesBackExactly(client: ClientKind) throws {
        let paths = [
            ClientKind.cursor: ".cursor/mcp.json", .antigravity: ".gemini/config/mcp_config.json",
        ]
        let file = sandbox.root.appending(path: paths[client] ?? ".claude.json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let text = """
            {"z": [1, {"mcpServers": 1}], "note": "\\"mcpServers\\": {",
              "mcpServers": { "a" : {"command":"npx","args":["-y","}"], "env": {"KEY":"s"}, "disabledTools": ["x"]} ,
                "off": {"command": "npx", "disabled": true},
                "web": {"url": "https://example.com"} }, "last":true}

            """
        try text.write(to: file, atomically: true, encoding: .utf8)
        #expect(try clients.servers().map(\.name) == ["a"])
        #expect(clients.spec(client, "a") == ServerSpec(command: "npx", args: ["-y", "}"], env: ["KEY": "s"]))

        try clients.move(client, "a", to: "a", url: "http://127.0.0.1:1/a/mcp")
        let moved = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        let entry = (moved["mcpServers"] as! [String: [String: Any]])["a"]!
        #expect(entry["url"] as? String == "http://127.0.0.1:1/a/mcp" && entry["command"] == nil)
        #expect(entry["type"] as? String == (client == .claudeCode ? "http" : nil))
        #expect(entry["disabledTools"] as? [String] == ["x"])
        #expect(try clients.servers().first?.shared == "a")

        #expect(try clients.restore(clients.moves()[0]))
        #expect(try String(contentsOf: file, encoding: .utf8) == text)
        #expect(try clients.moves().isEmpty)
    }

    @Test func entryChangedByTheUserIsLeftAlone() throws {
        let file = sandbox.root.appending(path: ".claude.json")
        try #"{"mcpServers":{"a":{"command":"x"}}}"#.write(to: file, atomically: true, encoding: .utf8)
        try clients.move(.claudeCode, "a", to: "a", url: "http://127.0.0.1:1/a/mcp")
        let mine = #"{"mcpServers":{"a":{"command":"mine"}}}"#
        try mine.write(to: file, atomically: true, encoding: .utf8)
        #expect(try !clients.restore(clients.moves()[0]))
        #expect(try String(contentsOf: file, encoding: .utf8) == mine)
    }

    @Test func settingsChangedWhileSharedStay() throws {
        let file = sandbox.root.appending(path: ".gemini/config/mcp_config.json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #"{"mcpServers":{"a":{"command":"x","args":["1"]}}}"#.write(to: file, atomically: true, encoding: .utf8)
        try clients.move(.antigravity, "a", to: "a", url: "http://127.0.0.1:1/a/mcp")
        let text = try String(contentsOf: file, encoding: .utf8)
        try text.replacingOccurrences(of: "{\"url\"", with: "{\"disabled\":true,\"url\"")
            .write(to: file, atomically: true, encoding: .utf8)
        #expect(try clients.servers().first?.shared == "a")
        #expect(try clients.restore(clients.moves()[0]))
        let expected = #"{"mcpServers":{"a":{"args":["1"],"command":"x","disabled":true}}}"#
        #expect(try String(contentsOf: file, encoding: .utf8) == expected)
    }

    @Test func tomlKeepsOtherSettings() throws {
        let text = """
            model = "x" # [mcp_servers.a]
            [mcp_servers."a"]
            command = "npx" # run
            args = [
              "-y", # "]"
              "pkg]",
            ]
            startup_timeout_sec = 20
            [mcp_servers.a.env]
            KEY = "s"
            [mcp_servers.a.tools.read]
            approval_mode = "approve"

            [mcp_servers.ab]
            command = "other"
            """
        let keys: Set = ["command", "args", "env", "cwd"]
        let (moved, cut) = try #require(TOMLText(text).replacing(keys, in: ["mcp_servers", "a"], with: #"url = "u""#))
        #expect(
            moved == """
                model = "x" # [mcp_servers.a]
                [mcp_servers."a"]
                url = "u"
                startup_timeout_sec = 20
                [mcp_servers.a.tools.read]
                approval_mode = "approve"

                [mcp_servers.ab]
                command = "other"
                """)
        #expect(cut.contains("pkg]") && cut.contains("KEY") && !cut.contains("other"))
        #expect(TOMLText(text).replacing(keys, in: ["mcp_servers", "none"], with: "") == nil)

        let back = try #require(TOMLText(moved).replacing(["url"], in: ["mcp_servers", "a"], with: cut)).text
        #expect(
            back == """
                model = "x" # [mcp_servers.a]
                [mcp_servers."a"]
                command = "npx" # run
                args = [
                  "-y", # "]"
                  "pkg]",
                ]
                startup_timeout_sec = 20
                [mcp_servers.a.env]
                KEY = "s"
                [mcp_servers.a.tools.read]
                approval_mode = "approve"

                [mcp_servers.ab]
                command = "other"
                """)
    }

    @Test func originalIsSavedBeforeTheConfigChanges() throws {
        let file = sandbox.root.appending(path: ".claude.json")
        let text = #"{"mcpServers":{"a":{"command":"x"}}}"#
        try text.write(to: file, atomically: true, encoding: .utf8)
        let nowhere = Clients(
            home: sandbox.root, ledger: sandbox.root.appending(path: "no/ledger.json"), environment: [:])
        #expect(throws: (any Error).self) { try nowhere.move(.claudeCode, "a", to: "a", url: "u") }
        #expect(try String(contentsOf: file, encoding: .utf8) == text)
    }

    @Test func sharedServerWorksAndGoesBack() async throws {
        let file = sandbox.root.appending(path: ".claude.json")
        let text =
            #"{"mcpServers":{"fake":{"command":"\#(products.path)/FakeServer","args":["\#(sandbox.root.path)/pids"]},"broken":{"command":"/no/such"}}}"#
        try text.write(to: file, atomically: true, encoding: .utf8)
        try sandbox.paths.prepare()
        var config = Config()
        config.port = UInt16.random(in: 20000..<45000)
        try config.save(sandbox.paths.config)
        let daemon = try Daemon(paths: sandbox.paths, environment: ["PATH": "/usr/bin:/bin"])
        try await daemon.start()
        let control = Control(paths: sandbox.paths)
        let found = try await control.clientServers()
        #expect(found.map(\.name) == ["broken", "fake"])
        // One cannot start; the other has prompts too, which would be lost.
        await #expect(throws: Control.Failure.self) { try await control.share(found[0], force: true) }
        await #expect(throws: Control.Failure.self) { try await control.share(found[1]) }
        #expect(try String(contentsOf: file, encoding: .utf8) == text)

        #expect(try await control.share(found[1], force: true).tools == 7)
        #expect(try await connected(config.port) { try await $0.pid() } > 0)
        #expect(try await control.status().servers.map(\.name) == ["fake"])

        #expect(try await control.unshare().isEmpty)
        #expect(try String(contentsOf: file, encoding: .utf8) == text)
        #expect(try await control.status().servers.isEmpty)

        // A server that the user has set up stays when the client that joined it leaves.
        config.servers = ["mine": sandbox.fake()]
        try config.save(sandbox.paths.config)
        #expect(await eventually { (try? await control.status().servers.map(\.name)) == ["mine"] })
        #expect(try await control.share(found[1], force: true).name == "mine")
        try await control.unshare()
        #expect(try await control.status().servers.map(\.name) == ["mine"])
        await daemon.stop(limit: .zero)
    }
}
