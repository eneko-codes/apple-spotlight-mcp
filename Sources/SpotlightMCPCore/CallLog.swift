import Foundation
import Synchronization

public struct CallRecord: Sendable {
    static let longestName = 60
    static let longestExamined = 300
    static let mostObjects = 20

    private let server: String
    private let version: String
    private let toolName: String
    private let effect: ToolEffect?
    private let objectKind: String?
    private let expectedNames: [String]
    private let call = UUID().uuidString.prefix(8).lowercased()
    private let started = ContinuousClock.now

    public init(server: String, version: String, tool: Tool?, call: ToolCall) {
        self.server = server
        self.version = version
        self.toolName = tool?.name ?? "unknown"
        self.effect = tool?.effect
        self.objectKind = tool?.objectKind
        let declared = tool?.inputSchema.objectValue?["properties"]?.objectValue ?? [:]
        let single = declared["expected_name"].flatMap { _ in call.arguments?["expected_name"]?.stringValue }.map { [$0] }
        let several = declared["expected_names"].flatMap { _ in call.arguments?["expected_names"]?.arrayValue }?
            .compactMap(\.stringValue)
        self.expectedNames = single ?? several ?? []
    }

    public func beginning(at date: Date = Date()) -> String? {
        guard effect?.isWrittenBeforeActing == true else { return nil }
        return line(at: date, phase: "begin", objects: expectedNames.map { TouchedObject(name: $0) }, count: expectedNames.count)
    }

    public func ending(_ output: ToolOutput, at date: Date = Date()) -> String {
        let elapsed = (ContinuousClock.now - started).components
        let milliseconds = Int(elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000)
        let named = output.isError && output.objects.isEmpty ? expectedNames.map { TouchedObject(name: $0) } : output.objects
        return line(
            at: date, phase: "end", objects: named, count: output.isError ? 0 : output.count,
            outcome: [
                ("outcome", .string(output.isError ? "failed" : "done")),
                ("error", output.failure.map { .string(Self.legible($0)) }),
                ("milliseconds", .int(milliseconds)),
            ])
    }

    private func line(
        at date: Date, phase: String, objects: [TouchedObject], count: Int, outcome: [(String, Value?)] = []
    ) -> String {
        let shown = objects.prefix(Self.mostObjects).map { object -> Value in
            var fields: [String: Value] = ["name": .string(Self.legible(object.name))]
            if let identifier = object.identifier { fields["identifier"] = .string(Self.withoutControls(identifier)) }
            return .object(fields)
        }
        let fields: [(String, Value?)] =
            [
                ("time", .string(Self.timestamp(date))), ("tool", .string(toolName)),
                ("effect", effect.map { .string($0.rawValue) }), ("phase", .string(phase)),
                ("object", objectKind.map { .string($0) }), ("count", .int(count)), ("objects", .array(Array(shown))),
            ] + outcome + [
                ("call", .string(String(call))), ("server", .string(server)), ("version", .string(version)),
            ]
        return "{" + fields.compactMap { name, value in value.map { "\"\(name)\":\(Self.json($0))" } }.joined(separator: ",") + "}"
    }

    static func legible(_ text: String) -> String {
        let clean = withoutAddresses(withoutControls(String(text.prefix(longestExamined))))
        return clean.count > longestName ? String(clean.prefix(longestName)) + "…" : clean
    }

    static func withoutAddresses(_ text: String) -> String {
        let digits = text.unicodeScalars.filter { ("0"..."9").contains($0) }.count
        let isPhoneNumber =
            digits >= 7 && text.unicodeScalars.allSatisfy { " +-().".unicodeScalars.contains($0) || ("0"..."9").contains($0) }
        guard !isPhoneNumber else { return "a phone number" }
        return text.replacing(/[^\s<>,;:"'()]+@[^\s<>,;:"'()]+\.[^\s<>,;:"'()]+/, with: "an email address")
    }

    private static func withoutControls(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned: return " "
            default: return scalar
            }
        }))
    }

    private static func timestamp(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .current))
    }

    private static func json(_ value: Value) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "null"
    }
}

public final class CallLog: Sendable {
    public static let folder = UserHome.url.appendingPathComponent("Library/Logs/codes.eneko.mcp", isDirectory: true)
    public static let daysKept = 90

    private let server: String
    private let folder: URL
    private let report: @Sendable (String) -> Void
    private let lastDay = Mutex<String?>(nil)

    public init(
        server: String, folder: URL = CallLog.folder,
        report: @escaping @Sendable (String) -> Void = CallLog.reportOnStandardError
    ) {
        self.server = server
        self.folder = folder
        self.report = report
    }

    public func append(_ line: String) { append(line, on: Date()) }

    func append(_ line: String, on date: Date) {
        let day = Self.day(date)
        lastDay.withLock { last in
            guard last != day else { return }
            mkdir(folder.path, S_IRWXU)
            removeExpired(before: date)
            last = day
        }
        let file = open(
            folder.appendingPathComponent("\(server)-\(day).jsonl").path,
            O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard file >= 0 else { return report("call log unavailable errno=\(errno)") }
        defer { close(file) }
        let bytes = Array((line + "\n").utf8)
        if write(file, bytes, bytes.count) != bytes.count { report("call log incomplete errno=\(errno)") }
    }

    private func removeExpired(before date: Date) {
        guard let oldest = Calendar.current.date(byAdding: .day, value: -Self.daysKept, to: date) else { return }
        let firstKept = "\(server)-\(Self.day(oldest)).jsonl"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.count == firstKept.count && name.hasPrefix("\(server)-") && name.hasSuffix(".jsonl") && name < firstKept {
            unlink(folder.appendingPathComponent(name).path)
        }
    }

    static func day(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
    }

    public static let reportOnStandardError: @Sendable (String) -> Void = { event in
        try? FileHandle.standardError.write(contentsOf: Data((event + "\n").utf8))
    }
}
