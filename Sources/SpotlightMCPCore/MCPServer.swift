import Foundation
import Synchronization

public protocol ToolHandler: Sendable {
    func handle(_ call: ToolCall) async -> ToolOutput
}

public struct MCPHandler: Sendable {
    public static let protocolVersion = "2026-07-28"
    static let supportedVersions = [protocolVersion]
    static let catalogueLifetimeInMilliseconds = 3_600_000

    private let name: String
    private let version: String
    private let instructions: String
    private let catalog: [Tool]
    private let tools: any ToolHandler
    private let log: @Sendable (String) -> Void

    public init(
        name: String, version: String, instructions: String, catalog: [Tool],
        tools: any ToolHandler, log: @escaping @Sendable (String) -> Void
    ) {
        self.name = name
        self.version = version
        self.instructions = instructions
        self.catalog = catalog
        self.tools = tools
        self.log = log
    }

    private struct Failure {
        let code: Int
        let message: String
        var data: Value?

        static let parse = Failure(code: -32700, message: "Parse error")
        static let invalidRequest = Failure(code: -32600, message: "Invalid request")
        static let methodNotFound = Failure(code: -32601, message: "Method not found")
        static let missingMetadata = Failure(
            code: -32602,
            message:
                "Invalid params: every request carries _meta with io.modelcontextprotocol/protocolVersion and io.modelcontextprotocol/clientCapabilities, and this server speaks MCP \(MCPHandler.protocolVersion) only"
        )
        static let invalidClientInfo = Failure(
            code: -32602, message: "Invalid params: io.modelcontextprotocol/clientInfo needs a name and a version")
        static let invalidCursor = Failure(code: -32602, message: "Invalid cursor")
        static let namelessCall = Failure(code: -32602, message: "Invalid params for tools/call: 'name' must be a string")
        static let argumentsNotObject = Failure(
            code: -32602, message: "Invalid params for tools/call: 'arguments' must be an object")

        static func unknownTool(_ name: String) -> Failure {
            Failure(code: -32602, message: "Unknown tool: \(name)")
        }

        static func unsupportedVersion(_ requested: String) -> Failure {
            Failure(
                code: -32022, message: "Unsupported protocol version",
                data: .object([
                    "supported": .array(MCPHandler.supportedVersions.map { .string($0) }),
                    "requested": .string(requested),
                ]))
        }
    }

    public func respond(to line: String) async -> String? {
        guard let message = try? JSONDecoder().decode(Value.self, from: Data(line.utf8)) else {
            return Self.encode(error: .parse, id: nil)
        }
        guard let fields = message.objectValue else {
            return Self.encode(error: .invalidRequest, id: nil)
        }
        guard let method = fields["method"]?.stringValue else {
            return fields["id"] == nil ? Self.encode(error: .invalidRequest, id: nil) : nil
        }
        guard let id = fields["id"] else { return nil }
        switch id {
        case .string, .int: break
        default: return Self.encode(error: .invalidRequest, id: nil)
        }
        guard let parameters = fields["params"]?.objectValue,
            let metadata = parameters["_meta"]?.objectValue,
            let requested = metadata["io.modelcontextprotocol/protocolVersion"]?.stringValue,
            metadata["io.modelcontextprotocol/clientCapabilities"]?.objectValue != nil
        else {
            return Self.encode(error: .missingMetadata, id: id)
        }
        if let clientInfo = metadata["io.modelcontextprotocol/clientInfo"] {
            guard let identity = clientInfo.objectValue, identity["name"]?.stringValue != nil,
                identity["version"]?.stringValue != nil
            else {
                return Self.encode(error: .invalidClientInfo, id: id)
            }
        }
        guard Self.supportedVersions.contains(requested) else {
            return Self.encode(error: .unsupportedVersion(requested), id: id)
        }

        switch method {
        case "server/discover":
            return encode(
                result: [
                    "supportedVersions": .array(Self.supportedVersions.map { .string($0) }),
                    "capabilities": .object(["tools": .object(["listChanged": .bool(false)])]),
                    "instructions": .string(instructions),
                    "ttlMs": .int(Self.catalogueLifetimeInMilliseconds),
                    "cacheScope": .string("public"),
                ], id: id)
        case "tools/list":
            guard parameters["cursor"] == nil else { return Self.encode(error: .invalidCursor, id: id) }
            return encode(
                result: [
                    "tools": .array(catalog.map(\.json)),
                    "ttlMs": .int(Self.catalogueLifetimeInMilliseconds),
                    "cacheScope": .string("public"),
                ], id: id)
        case "tools/call":
            guard let toolName = parameters["name"]?.stringValue else {
                return Self.encode(error: .namelessCall, id: id)
            }
            let arguments = parameters["arguments"]
            guard arguments == nil || arguments?.objectValue != nil else {
                return Self.encode(error: .argumentsNotObject, id: id)
            }
            guard let tool = catalog.first(where: { $0.name == toolName }) else {
                return Self.encode(error: .unknownTool(toolName), id: id)
            }
            let call = ToolCall(
                name: toolName, arguments: arguments?.objectValue, progressToken: Self.progressToken(metadata))
            let record = CallRecord(server: name, version: version, tool: tool, call: call)
            if let beginning = record.beginning() { log(beginning) }
            let output = await tools.handle(call).withinTheStandard()
            log(record.ending(output))
            return encode(result: ["content": output.json, "isError": .bool(output.isError)], id: id)
        default:
            return Self.encode(error: .methodNotFound, id: id)
        }
    }

    private static func progressToken(_ metadata: [String: Value]) -> Value? {
        switch metadata["progressToken"] {
        case .string(let token)?: return .string(token)
        case .int(let token)?: return .int(token)
        default: return nil
        }
    }

    public static func progress(
        token: Value, progress: Double, total: Double? = nil, message: String? = nil
    ) -> String? {
        var parameters: [String: Value] = ["progressToken": token, "progress": .double(progress)]
        if let total { parameters["total"] = .double(total) }
        if let message { parameters["message"] = .string(message) }
        return line([
            "jsonrpc": .string("2.0"), "method": .string("notifications/progress"),
            "params": .object(parameters),
        ])
    }

    private func encode(result: [String: Value], id: Value) -> String? {
        var result = result
        result["resultType"] = .string("complete")
        result["_meta"] = .object([
            "io.modelcontextprotocol/serverInfo": .object(["name": .string(name), "version": .string(version)])
        ])
        return Self.line(["jsonrpc": .string("2.0"), "id": id, "result": .object(result)])
    }

    private static func encode(error: Failure, id: Value?) -> String? {
        var body: [String: Value] = ["code": .int(error.code), "message": .string(error.message)]
        if let data = error.data { body["data"] = data }
        var fields: [String: Value] = ["jsonrpc": .string("2.0"), "error": .object(body)]
        if let id { fields["id"] = id }
        return line(fields)
    }

    private static func line(_ fields: [String: Value]) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return (try? encoder.encode(Value.object(fields))).map { String(decoding: $0, as: UTF8.self) }
    }
}

public func serve<Lines: AsyncSequence>(
    lines: Lines, handler: MCPHandler, write: @escaping @Sendable (String) -> Void,
    grace: Duration = .seconds(2)
) async where Lines.Element == String {
    let calls = CallsInFlight()
    do {
        for try await line in lines {
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            calls.started()
            Task {
                if let reply = await handler.respond(to: line) { write(reply) }
                calls.finished()
            }
        }
    } catch {
    }
    await calls.drain(within: grace)
}

private final class CallsInFlight: Sendable {
    private struct State {
        var running = 0
        var waiter: CheckedContinuation<Void, Never>?
    }

    private let state = Mutex(State())

    func started() {
        state.withLock { $0.running += 1 }
    }

    func finished() {
        let waiter = state.withLock { state -> CheckedContinuation<Void, Never>? in
            state.running -= 1
            guard state.running == 0 else { return nil }
            defer { state.waiter = nil }
            return state.waiter
        }
        waiter?.resume()
    }

    func drain(within grace: Duration) async {
        let seconds = Double(grace.components.seconds) + Double(grace.components.attoseconds) / 1e18
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let idle = state.withLock { state -> Bool in
                if state.running == 0 { return true }
                state.waiter = continuation
                return false
            }
            if idle {
                continuation.resume()
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
                let waiter = self.state.withLock { state -> CheckedContinuation<Void, Never>? in
                    defer { state.waiter = nil }
                    return state.waiter
                }
                waiter?.resume()
            }
        }
    }
}

public func serveStandardStreams(handler: MCPHandler) async {
    await serve(
        lines: FileHandle.standardInput.bytes.lines, handler: handler,
        write: writeStandardOutput)
}

private let standardOutputLock = Mutex(())

@Sendable public func writeStandardOutput(_ line: String) {
    let data = Data((line + "\n").utf8)
    standardOutputLock.withLock { _ in try? FileHandle.standardOutput.write(contentsOf: data) }
}
