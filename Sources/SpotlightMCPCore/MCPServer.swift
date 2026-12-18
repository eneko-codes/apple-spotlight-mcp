import Foundation
import Synchronization

public protocol ToolHandler: Sendable {
    func handle(_ call: ToolCall) async -> ToolOutput
}

public struct MCPHandler: Sendable {
    static let supportedVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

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

    private enum Failure {
        static let parse = (code: -32700, message: "Parse error")
        static let invalidRequest = (code: -32600, message: "Invalid request")
        static let methodNotFound = (code: -32601, message: "Method not found")
        static let invalidParameters = (code: -32602, message: "Invalid params")
    }

    public func respond(to line: String) async -> String? {
        guard let message = try? JSONDecoder().decode(Value.self, from: Data(line.utf8)) else {
            return Self.encode(error: Failure.parse, id: .null)
        }
        guard let fields = message.objectValue else {
            return Self.encode(error: Failure.invalidRequest, id: .null)
        }
        guard let method = fields["method"]?.stringValue else {
            return fields["id"] == nil ? Self.encode(error: Failure.invalidRequest, id: .null) : nil
        }
        guard let id = fields["id"] else { return nil }

        let parameters = fields["params"]?.objectValue
        switch method {
        case "initialize":
            return Self.encode(result: initialize(parameters), id: id)
        case "ping":
            return Self.encode(result: .object([:]), id: id)
        case "tools/list":
            return Self.encode(result: .object(["tools": .array(catalog.map(\.json))]), id: id)
        case "tools/call":
            guard let toolName = parameters?["name"]?.stringValue else {
                return Self.encode(error: Failure.invalidParameters, id: id)
            }
            let call = ToolCall(
                name: toolName, arguments: parameters?["arguments"]?.objectValue,
                progressToken: Self.progressToken(parameters))
            let record = CallRecord(
                server: name, version: version, tool: catalog.first { $0.name == toolName }, call: call)
            if let beginning = record.beginning() { log(beginning) }
            let output = await tools.handle(call).withinTheStandard()
            log(record.ending(output))
            return Self.encode(
                result: .object(["content": output.json, "isError": .bool(output.isError)]),
                id: id)
        default:
            return Self.encode(error: Failure.methodNotFound, id: id)
        }
    }

    private func initialize(_ parameters: [String: Value]?) -> Value {
        let requested = parameters?["protocolVersion"]?.stringValue ?? ""
        let negotiated = Self.supportedVersions.contains(requested) ? requested : Self.supportedVersions[0]
        return .object([
            "protocolVersion": .string(negotiated),
            "capabilities": .object(["tools": .object(["listChanged": .bool(false)])]),
            "serverInfo": .object(["name": .string(name), "version": .string(version)]),
            "instructions": .string(instructions),
        ])
    }

    private static func progressToken(_ parameters: [String: Value]?) -> Value? {
        switch parameters?["_meta"]?.objectValue?["progressToken"] {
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

    private static func encode(result: Value, id: Value) -> String? {
        line(["jsonrpc": .string("2.0"), "id": id, "result": result])
    }

    private static func encode(error: (code: Int, message: String), id: Value) -> String? {
        line([
            "jsonrpc": .string("2.0"), "id": id,
            "error": .object(["code": .int(error.code), "message": .string(error.message)]),
        ])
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
