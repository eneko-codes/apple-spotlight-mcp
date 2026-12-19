import Foundation
import Synchronization
import Testing

@testable import SpotlightMCPCore

@Suite("The log of every call")
struct CallLogTests {

    private static func tool(_ effect: ToolEffect) -> Tool {
        Tool(
            name: "notebook_act",
            inputSchema: ["type": "object", "properties": ["expected_name": [:], "expected_names": [:]]],
            annotations: .init(), effect: effect, on: "page")
    }

    private struct Answering: ToolHandler {
        let output: ToolOutput
        func handle(_ call: ToolCall) async -> ToolOutput { output }
    }

    private func logged(
        _ effect: ToolEffect, arguments: String = "{}", tool: String = "notebook_act", output: ToolOutput
    ) async throws -> [[String: Value]] {
        let lines = Mutex<[String]>([])
        let handler = MCPHandler(
            name: "notebook-mcp", version: "1.0.0", instructions: "", catalog: [Self.tool(effect)],
            tools: Answering(output: output), log: { line in lines.withLock { $0.append(line) } })
        _ = await handler.respond(
            to:
                #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"name":"\#(tool)","arguments":\#(arguments)}}"#)
        return try lines.withLock { $0 }.map { line in
            #expect(!line.contains("\n"))
            return try #require(try JSONDecoder().decode(Value.self, from: Data(line.utf8)).objectValue)
        }
    }

    @Test("every effect leaves a line when it ends", arguments: ToolEffect.allCases)
    func everyEffect(_ effect: ToolEffect) async throws {
        let lines = try await logged(
            effect, output: ToolOutput(text: "secret body", objects: [.init(name: "Page one", identifier: "p1")]))
        let end = try #require(lines.last)
        #expect(lines.count == (effect.isWrittenBeforeActing ? 2 : 1))
        #expect(end["phase"] == "end")
        #expect(end["effect"] == .string(effect.rawValue))
        #expect(end["object"] == "page")
        #expect(end["objects"] == [["name": "Page one", "identifier": "p1"]])
        #expect(end["outcome"] == "done")
        #expect(end["count"] == 1)
        #expect(end["server"] == "notebook-mcp")
    }

    @Test("what deletes, sends or runs is written before it acts, under the expected names")
    func writtenBefore() async throws {
        let one = try await logged(
            .delete, arguments: #"{"expected_name":"Page one"}"#, output: ToolOutput(text: "", objects: []))
        #expect(one.first?["phase"] == "begin")
        #expect(one.first?["objects"] == [["name": "Page one"]])
        #expect(one.first?["call"] == one.last?["call"])
        let several = try await logged(
            .delete, arguments: #"{"expected_names":["One","Two"]}"#, output: ToolOutput(text: "", objects: []))
        #expect(several.first?["count"] == 2)
    }

    @Test("a failure keeps the kind of error and never its text")
    func failure() async throws {
        let lines = try await logged(
            .delete, arguments: #"{"expected_name":"Page one","body":"private words"}"#,
            output: ToolOutput(failure: "ToolError.notFound", text: "no page with the private words"))
        let end = try #require(lines.last)
        #expect(end["outcome"] == "failed")
        #expect(end["error"] == "ToolError.notFound")
        #expect(end["objects"] == [["name": "Page one"]])
        #expect(end["count"] == 0)
        #expect(!"\(lines)".contains("private words"))
    }

    @Test("a failure can say which object it was about")
    func failedObject() async throws {
        let lines = try await logged(
            .read, output: ToolOutput(failure: "ToolError.refused", text: "", objects: [.init(name: "Page two")]))
        #expect(lines.last?["objects"] == [["name": "Page two"]])
        #expect(lines.last?["count"] == 0)
    }

    @Test("a call of a tool that does not exist is refused before the log, so its name never reaches it")
    func unknownTool() async throws {
        let lines = try await logged(.read, tool: "someone's words", output: ToolOutput(text: "", objects: []))
        #expect(lines.isEmpty)
    }

    @Test(
        "a name that is an address of a person does not reach the log",
        arguments: [
            ("+1 555 010 0000", "a phone number"), ("(555) 010-0000", "a phone number"),
            ("Alex <alex@example.com>", "Alex <an email address>"), ("alex@example.com, sam@example.com", "an email address, an email address"),
            ("20260807 181500.m4a", "20260807 181500.m4a"), ("Invoice 2026-0007", "Invoice 2026-0007"), ("12345", "12345"),
        ])
    func addresses(given: String, logged: String) {
        #expect(CallRecord.legible(given) == logged)
    }

    @Test("an expected name the tool does not declare is not logged")
    func strayExpectedName() {
        let plain = Tool(
            name: "notebook_list", inputSchema: ["type": "object"], annotations: .init(), effect: .read, on: "page")
        let record = CallRecord(
            server: "notebook-mcp", version: "1.0.0", tool: plain,
            call: ToolCall(name: "notebook_list", arguments: ["expected_name": "private words"]))
        #expect(!record.ending(ToolOutput(failure: "ToolError.unknownArgument", text: "")).contains("private words"))
    }

    @Test("a name is one clean line of limited length, and a long list is cut but counted")
    func hostileNames() async throws {
        let hostile = "a\n\u{1B}[31mred\u{202E}" + String(repeating: "x", count: 10_000)
        let many = (1...50).map { _ in TouchedObject(name: hostile) }
        let end = try #require(
            try await logged(.read, output: ToolOutput(text: "", objects: many, count: 900)).last)
        let objects = try #require(end["objects"]?.arrayValue)
        #expect(objects.count == CallRecord.mostObjects)
        #expect(end["count"] == 900)
        let name = try #require(objects.first?.objectValue?["name"]?.stringValue)
        #expect(name.count == CallRecord.longestName + 1)
        #expect(name.unicodeScalars.allSatisfy { ![.control, .format].contains($0.properties.generalCategory) })
    }

    private func temporaryFolder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("call-log-\(UUID().uuidString)", isDirectory: true)
    }

    private func permissions(_ path: String) throws -> Int {
        try #require(FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int)
    }

    @Test("lines go to one private file a day")
    func files() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = CallLog(server: "notebook-mcp", folder: folder, report: { _ in Issue.record("reported") })
        let today = Date()
        let tomorrow = today.addingTimeInterval(86_400)
        log.append("one", on: today)
        log.append("two", on: today)
        log.append("three", on: tomorrow)
        let first = folder.appendingPathComponent("notebook-mcp-\(CallLog.day(today)).jsonl")
        #expect(try String(contentsOf: first, encoding: .utf8) == "one\ntwo\n")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
        #expect(try permissions(first.path) == 0o600)
        #expect(try permissions(folder.path) == 0o700)
    }

    @Test("calls that start the day together all leave their line")
    func firstCallsOfTheDay() async throws {
        for _ in 1...50 {
            let folder = temporaryFolder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let log = CallLog(server: "notebook-mcp", folder: folder, report: { _ in Issue.record("reported") })
            let now = Date()
            await withTaskGroup(of: Void.self) { group in
                for number in 1...16 { group.addTask { log.append("\(number)", on: now) } }
            }
            let file = folder.appendingPathComponent("notebook-mcp-\(CallLog.day(now)).jsonl")
            #expect(try String(contentsOf: file, encoding: .utf8).split(separator: "\n").count == 16)
        }
    }

    @Test("files older than the days kept go, and nobody else's")
    func expiry() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let now = Date()
        let calendar = Calendar.current
        let expired = CallLog.day(try #require(calendar.date(byAdding: .day, value: -CallLog.daysKept - 1, to: now)))
        let kept = CallLog.day(try #require(calendar.date(byAdding: .day, value: -CallLog.daysKept, to: now)))
        let names = [
            "notebook-mcp-\(expired).jsonl", "notebook-mcp-\(kept).jsonl", "notebook-mcp-extra-\(expired).jsonl",
            "other-mcp-\(expired).jsonl",
        ]
        for name in names { try Data().write(to: folder.appendingPathComponent(name)) }
        CallLog(server: "notebook-mcp", folder: folder, report: { _ in }).append("line", on: now)
        let left = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
        #expect(left == Set(names.dropFirst()).union(["notebook-mcp-\(CallLog.day(now)).jsonl"]))
    }

    @Test("a log that cannot be written is reported, without a name")
    func unavailable() {
        let reports = Mutex<[String]>([])
        let log = CallLog(
            server: "notebook-mcp", folder: URL(fileURLWithPath: "/dev/null/nowhere"),
            report: { event in reports.withLock { $0.append(event) } })
        log.append("Page one")
        #expect(reports.withLock { $0.count } == 1)
        #expect(reports.withLock { !$0.joined().contains("Page one") })
    }
}
