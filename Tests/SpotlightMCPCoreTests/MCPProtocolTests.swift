import Foundation
import Synchronization
import Testing

@testable import SpotlightMCPCore

@Suite("MCP protocol layer")
struct MCPProtocolTests {
    private struct EchoTools: ToolHandler {
        func handle(_ call: ToolCall) async -> ToolOutput {
            if call.name == "stuck" {
                try? await Task.sleep(for: .seconds(60))
            }
            if call.name == "picture" {
                return ToolOutput(
                    content: [.text("a picture"), .image(data: "AAAA", mimeType: "image/png")],
                    objects: [])
            }
            let token = call.progressToken.map { "\($0)" } ?? "none"
            let text = "\(call.name) token=\(token)"
            return call.name == "fails"
                ? ToolOutput(failure: "Stub.failed", text: text) : ToolOutput(text: text, objects: [])
        }
    }

    private let handler = MCPHandler(
        name: "stub", version: "0.0.1",
        catalog: ["echo", "fails", "picture", "stuck"].map { name in
            Tool(
                name: name, description: "Echoes.",
                inputSchema: ["type": "object", "additionalProperties": false],
                annotations: .init(readOnlyHint: true), effect: .read, on: "echo")
        },
        tools: EchoTools(), log: { _ in })

    private func decode(_ line: String?) throws -> [String: Value] {
        let text = try #require(line)
        #expect(!text.contains("\n"))
        return try #require(try JSONDecoder().decode(Value.self, from: Data(text.utf8)).objectValue)
    }

    private func result(_ line: String?) throws -> [String: Value] {
        try #require(try decode(line)["result"]?.objectValue)
    }

    private static let metadata =
        #""io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{},"io.modelcontextprotocol/clientInfo":{"name":"tests","version":"1"}"#

    private func request(_ id: String, _ method: String, _ parameters: String = "", meta: String = "") -> String {
        let extra = meta.isEmpty ? "" : "," + meta
        let rest = parameters.isEmpty ? "" : "," + parameters
        return #"{"jsonrpc":"2.0","id":\#(id),"method":"\#(method)","params":{"_meta":{\#(Self.metadata)\#(extra)}\#(rest)}}"#
    }

    private func errorCode(_ line: String?) throws -> Value? {
        try decode(line)["error"]?.objectValue?["code"]
    }

    @Test("server/discover names the version, the capabilities and the server")
    func discover() async throws {
        let discovered = try result(await handler.respond(to: request("1", "server/discover")))
        #expect(discovered["resultType"] == "complete")
        #expect(discovered["supportedVersions"] == ["2026-07-28"])
        #expect(discovered["capabilities"] == ["tools": ["listChanged": false]])
        #expect(discovered["instructions"] == nil)
        #expect(discovered["ttlMs"] == .int(MCPHandler.catalogueLifetimeInMilliseconds))
        #expect(discovered["cacheScope"] == "public")
        #expect(discovered["_meta"] == ["io.modelcontextprotocol/serverInfo": ["name": "stub", "version": "0.0.1"]])
    }

    @Test("a request without the protocol fields in _meta is invalid before an initialize handshake")
    func missingMetadata() async throws {
        for line in [
            #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#,
            #"{"jsonrpc":"2.0","id":3,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}}}"#,
            #"{"jsonrpc":"2.0","id":4,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/clientCapabilities":{}}}}"#,
            #"{"jsonrpc":"2.0","id":5,"method":"server/discover","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":[]}}}"#,
        ] {
            let reply = try decode(await handler.respond(to: line))
            #expect(reply["error"]?.objectValue?["code"] == -32602)
            #expect(reply["error"]?.objectValue?["message"]?.stringValue?.contains("2026-07-28") == true)
            #expect(reply["error"]?.objectValue?["message"]?.stringValue?.contains("2025-11-25") == true)
        }
        let nameless =
            #"{"jsonrpc":"2.0","id":6,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{},"io.modelcontextprotocol/clientInfo":{"name":"x"}}}}"#
        #expect(try errorCode(await handler.respond(to: nameless)) == -32602)
    }

    private func initialize(_ version: String = "2025-11-25") async throws -> [String: Value] {
        try result(
            await handler.respond(
                to:
                    #"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"\#(version)","capabilities":{},"clientInfo":{"name":"legacy","version":"1"}}}"#
            ))
    }

    @Test("initialize answers with 2025-11-25, the tools capability and the server, whatever version was asked for")
    func legacyInitialize() async throws {
        for asked in ["2025-11-25", "2025-06-18", "2099-01-01"] {
            #expect(
                try await initialize(asked) == [
                    "protocolVersion": "2025-11-25",
                    "capabilities": ["tools": ["listChanged": false]],
                    "serverInfo": ["name": "stub", "version": "0.0.1"],
                ])
        }
    }

    @Test("an initialize without its required fields is invalid and opens no session")
    func legacyInitializeInvalid() async throws {
        for parameters in [
            #"{}"#,
            #"{"protocolVersion":1,"capabilities":{},"clientInfo":{"name":"a","version":"1"}}"#,
            #"{"protocolVersion":"2025-11-25","clientInfo":{"name":"a","version":"1"}}"#,
            #"{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"a"}}"#,
        ] {
            let line = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":\#(parameters)}"#
            let reply = try decode(await handler.respond(to: line))
            #expect(reply["error"]?.objectValue?["code"] == -32602)
            #expect(reply["error"]?.objectValue?["message"]?.stringValue?.hasPrefix("Invalid params for initialize") == true)
        }
        #expect(try errorCode(await handler.respond(to: #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)) == -32602)
    }

    @Test("ping is answered with an empty result without metadata, before and after initialize")
    func legacyPing() async throws {
        #expect(try result(await handler.respond(to: #"{"jsonrpc":"2.0","id":"p","method":"ping"}"#)) == [:])
        _ = try await initialize()
        #expect(try result(await handler.respond(to: #"{"jsonrpc":"2.0","id":"q","method":"ping"}"#)) == [:])
    }

    @Test("after initialize, tools/list and tools/call answer in 2025-11-25 form without modern fields")
    func legacySession() async throws {
        _ = try await initialize()
        #expect(await handler.respond(to: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)

        let listed = try result(await handler.respond(to: #"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#))
        #expect(Set(listed.keys) == ["tools"])
        #expect(listed["tools"]?.arrayValue?.count == 4)
        #expect(listed["tools"]?.arrayValue?.first?.objectValue?["name"] == "echo")

        let called = try result(
            await handler.respond(
                to:
                    #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"fails","arguments":{"a":1},"_meta":{"progressToken":"t"}}}"#
            ))
        #expect(called == ["content": [["type": "text", "text": #"fails token=string("t")"#]], "isError": true])

        let picture = try result(
            await handler.respond(to: #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"picture"}}"#))
        #expect(picture["isError"] == false)
        #expect(picture["content"]?.arrayValue?.count == 2)
    }

    @Test("after initialize, malformed requests and unknown methods are still protocol errors")
    func legacyErrors() async throws {
        _ = try await initialize()
        let unknownMethod = try decode(await handler.respond(to: #"{"jsonrpc":"2.0","id":1,"method":"server/discover"}"#))
        #expect(unknownMethod["error"]?.objectValue?["code"] == -32601)
        #expect(
            try errorCode(await handler.respond(to: #"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{"cursor":"x"}}"#))
                == -32602)
        let unknownTool = try decode(
            await handler.respond(to: #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"nope"}}"#))
        #expect(unknownTool["error"] == ["code": -32602, "message": "Unknown tool: nope"])
        #expect(
            try errorCode(await handler.respond(to: #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{}}"#))
                == -32602)
    }

    @Test("a modern request is served statelessly in the same process after initialize")
    func bothEras() async throws {
        _ = try await initialize()
        let discovered = try result(await handler.respond(to: request("1", "server/discover")))
        #expect(discovered["resultType"] == "complete")
        #expect(discovered["supportedVersions"] == ["2026-07-28"])
        let listed = try result(await handler.respond(to: request("2", "tools/list")))
        #expect(listed["ttlMs"] == .int(MCPHandler.catalogueLifetimeInMilliseconds))
    }

    @Test("an unsupported version is refused with the versions this server speaks")
    func unsupportedVersion() async throws {
        let line =
            #"{"jsonrpc":"2.0","id":"v","method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2025-11-25","io.modelcontextprotocol/clientCapabilities":{}}}}"#
        let reply = try decode(await handler.respond(to: line))
        #expect(reply["id"] == "v")
        #expect(
            reply["error"] == [
                "code": -32022, "message": "Unsupported protocol version",
                "data": ["supported": ["2026-07-28"], "requested": "2025-11-25"],
            ])
    }

    @Test("notifications and client responses get no answer")
    func silence() async {
        #expect(await handler.respond(to: #"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":1}}"#) == nil)
        #expect(await handler.respond(to: #"{"jsonrpc":"2.0","method":"no/such/notification"}"#) == nil)
        #expect(await handler.respond(to: #"{"jsonrpc":"2.0","id":3,"result":{"resultType":"complete"}}"#) == nil)
    }

    @Test("malformed input and unknown methods get JSON-RPC errors")
    func errors() async throws {
        let unparsable = try decode(await handler.respond(to: "not json"))
        #expect(unparsable["error"]?.objectValue?["code"] == -32700)
        #expect(unparsable["id"] == nil)
        #expect(try errorCode(await handler.respond(to: "[1]")) == -32600)
        let nullIdentifier = try decode(await handler.respond(to: #"{"jsonrpc":"2.0","id":null,"method":"tools/list"}"#))
        #expect(nullIdentifier["error"]?.objectValue?["code"] == -32600)
        #expect(nullIdentifier["id"] == nil)
        let unknown = try decode(await handler.respond(to: request(#""a""#, "nope")))
        #expect(unknown["error"]?.objectValue?["code"] == -32601)
        #expect(unknown["id"] == "a")
        #expect(try errorCode(await handler.respond(to: request("5", "ping"))) == -32601)
        #expect(try errorCode(await handler.respond(to: request("6", "tools/list", #""cursor":"x""#))) == -32602)
    }

    @Test("a malformed tools/call is a protocol error, not a tool result")
    func malformedCall() async throws {
        let nameless = try decode(await handler.respond(to: request("4", "tools/call")))
        #expect(nameless["error"]?.objectValue?["code"] == -32602)
        let arguments = try decode(await handler.respond(to: request("5", "tools/call", #""name":"echo","arguments":[1]"#)))
        #expect(arguments["error"]?.objectValue?["code"] == -32602)
        let unknown = try decode(await handler.respond(to: request("6", "tools/call", #""name":"invalid_tool_name""#)))
        #expect(unknown["error"] == ["code": -32602, "message": "Unknown tool: invalid_tool_name"])
    }

    @Test("tools/list sends the catalogue it was given, with caching hints")
    func list() async throws {
        let listed = try result(await handler.respond(to: request("6", "tools/list")))
        #expect(listed["resultType"] == "complete")
        #expect(listed["ttlMs"] == .int(MCPHandler.catalogueLifetimeInMilliseconds))
        #expect(listed["cacheScope"] == "public")
        #expect(listed["nextCursor"] == nil)
        #expect(listed["_meta"] == ["io.modelcontextprotocol/serverInfo": ["name": "stub", "version": "0.0.1"]])
        #expect(listed["tools"]?.arrayValue?.count == 4)
        #expect(
            listed["tools"]?.arrayValue?.first
                ==
                [
                    "name": "echo", "description": "Echoes.",
                    "inputSchema": ["type": "object", "additionalProperties": false],
                    "annotations": ["readOnlyHint": true],
                    "_meta": ["codes.eneko.mcp/effect": "read", "codes.eneko.mcp/object": "echo"],
                ])
    }

    @Test("tools/call returns the tool's blocks and error flag as a complete result")
    func call() async throws {
        let plain = try result(await handler.respond(to: request("7", "tools/call", #""name":"fails","arguments":{"a":1}"#)))
        #expect(plain["resultType"] == "complete")
        #expect(plain["content"] == [["type": "text", "text": "fails token=none"]])
        #expect(plain["isError"] == true)
        #expect(plain["_meta"] == ["io.modelcontextprotocol/serverInfo": ["name": "stub", "version": "0.0.1"]])

        let picture = try result(await handler.respond(to: request("8", "tools/call", #""name":"picture""#)))
        #expect(
            picture["content"] == [
                ["type": "text", "text": "a picture"],
                ["type": "image", "data": "AAAA", "mimeType": "image/png"],
            ])
        #expect(picture["isError"] == false)
    }

    @Test("a progress token reaches the tool only when it is a string or an integer")
    func progressToken() async throws {
        func text(_ token: String) async throws -> String? {
            let reply = try result(
                await handler.respond(to: request("9", "tools/call", #""name":"echo""#, meta: #""progressToken":\#(token)"#)))
            return reply["content"]?.arrayValue?.first?.objectValue?["text"]?.stringValue
        }
        #expect(try await text(#""abc""#) == #"echo token=string("abc")"#)
        #expect(try await text("42") == "echo token=int(42)")
        #expect(try await text(#"{"x":1}"#) == "echo token=none")
    }

    @Test("a progress notification carries the token and only the fields given")
    func progressNotification() throws {
        let full = try decode(MCPHandler.progress(token: "abc", progress: 50, total: 100, message: "half"))
        #expect(full["method"] == "notifications/progress")
        #expect(full["id"] == nil)
        #expect(full["params"] == ["progressToken": "abc", "progress": 50, "total": 100, "message": "half"])

        let bare = try decode(MCPHandler.progress(token: 7, progress: 1))
        #expect(bare["params"] == ["progressToken": 7, "progress": 1])
    }

    @Test("numbers keep their kind through a round trip and read leniently")
    func numbers() throws {
        let decoded = try JSONDecoder().decode(Value.self, from: Data(#"[true, 1, 1.5, 2.0, null]"#.utf8))
        #expect(decoded == [true, 1, 1.5, 2, nil])
        #expect(Value.double(2).intValue == 2)
        #expect(Value.double(2.5).intValue == nil)
        #expect(Value.int(3).doubleValue == 3)
        #expect(Value.bool(true).intValue == nil)
        let name = "x"
        let interpolated: Value = "\(name)y"
        #expect(interpolated == .string("xy"))
    }

    private func served(_ lines: [String], grace: Duration) async -> (written: [String], elapsed: Duration) {
        let written = Mutex<[String]>([])
        let input = AsyncStream<String> { continuation in
            for line in lines { continuation.yield(line) }
            continuation.finish()
        }
        let started = ContinuousClock.now
        await serve(
            lines: input, handler: handler, write: { line in written.withLock { $0.append(line) } },
            grace: grace)
        return (written.withLock { $0 }, ContinuousClock.now - started)
    }

    @Test("calls already running when the input ends are still answered")
    func endOfInputAnswersQuickCalls() async {
        let outcome = await served(
            [
                request("1", "server/discover"),
                #"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":9}}"#,
                request("2", "tools/call", #""name":"echo""#),
            ], grace: .seconds(5))
        #expect(outcome.written.count == 2)
        #expect(outcome.elapsed < .seconds(5))
    }

    @Test("initialize is answered before the next line is read, so requests sent right after it see the session")
    func initializeBeforeNextLine() async throws {
        let outcome = await served(
            [
                #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"legacy","version":"1"}}}"#,
                #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
                #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#,
            ], grace: .seconds(5))
        #expect(outcome.written.count == 2)
        let replies = try outcome.written.map { try decode($0) }
        #expect(replies.first?["id"] == 1)
        let listed = try #require(replies.first(where: { $0["id"] == 2 })?["result"]?.objectValue)
        #expect(listed["tools"]?.arrayValue?.count == 4)
    }

    @Test("a stuck call does not keep the server alive after the input ends")
    func endOfInputAbandonsStuckCalls() async {
        let outcome = await served(
            [
                request("1", "tools/call", #""name":"stuck""#),
                request("2", "server/discover"),
            ], grace: .milliseconds(200))
        #expect(outcome.written.count == 1)
        #expect(outcome.elapsed < .seconds(5))
    }
}
