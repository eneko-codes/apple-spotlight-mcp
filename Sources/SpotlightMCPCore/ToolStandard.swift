import Foundation
import Synchronization

public enum ToolStandard {
    public static let longestResult = 40_000

    public static let usualPage = 10_000

    public static let longestDescription = 4_000

    public static let longestError = 10_000

    public static let timeLimit = Duration.seconds(200)

    public static func clamp(
        _ asked: Int, to range: ClosedRange<Int>, argument: String, notices: inout [String]
    ) -> Int {
        let used = Swift.min(Swift.max(asked, range.lowerBound), range.upperBound)
        if used != asked {
            notices.append(Notice.adjusted(argument: argument, asked: asked, range: range, used: used))
        }
        return used
    }

    public static func window(
        of text: String, characterOffset: Int, maxCharacters: Int, label: String? = nil
    ) -> (text: String, notice: String?) {
        let total = text.count
        let asked = Swift.max(characterOffset, 0)
        let start = text.index(text.startIndex, offsetBy: Swift.min(asked, total))
        let end = text.index(start, offsetBy: Swift.max(maxCharacters, 0), limitedBy: text.endIndex) ?? text.endIndex
        let part = String(text[start..<end])
        return (part, Notice.window(offset: asked, count: part.count, total: total, label: label))
    }

    public static func withNotices(_ notices: [String], _ text: String) -> String {
        notices.isEmpty ? text : notices.joined(separator: "\n") + "\n\n" + text
    }

    public static func fitting(_ size: Int, render: (Int) -> String) -> String {
        var size = size
        var text = render(size)
        while text.utf16.count > longestResult, size > 1 {
            size /= 2
            text = render(size)
        }
        return text
    }

    public static func page<Row>(
        of rows: [Row], limit: Int, offset: Int, things: String, notices: [String],
        render: ([Row]) -> String
    ) -> String {
        fitting(limit) { size in
            let page = Array(rows.dropFirst(offset).prefix(size))
            let position = Notice.page(offset: offset, count: page.count, total: rows.count, things: things)
            return withNotices(notices + [position].compactMap { $0 }, render(page))
        }
    }

    public static let echoWidth = 80

    public static func echo(_ text: String) -> String {
        text.count > echoWidth ? String(text.prefix(echoWidth)) + "…" : text
    }

    public static func overlongTexts(instructions: String, catalog: [Tool]) -> [String] {
        var names: [String] = []
        if instructions.utf16.count > longestDescription { names.append("instructions") }
        for tool in catalog where (tool.description ?? "").utf16.count > longestDescription {
            names.append(tool.name)
        }
        return names
    }
}

public enum Notice {
    public static func page(offset: Int, count: Int, total: Int?, things: String) -> String? {
        let last = offset + count
        guard let total else {
            guard count > 0 else { return "Showing 0 \(things): offset=\(offset) is past the end. That is all." }
            return "Showing \(offset + 1)–\(last) \(things); more exist. Pass offset=\(last) for the next page."
        }
        guard offset > 0 || last < total else { return nil }
        guard count > 0 else {
            return "Showing 0 of \(total) \(things): offset=\(offset) is past the end. That is all."
        }
        let shown = "Showing \(offset + 1)–\(last) of \(total) \(things)."
        return last < total ? "\(shown) Pass offset=\(last) for the next page." : "\(shown) That is all."
    }

    public static func window(offset: Int, count: Int, total: Int, label: String? = nil) -> String? {
        let last = offset + count
        guard offset > 0 || last < total else { return nil }
        let characters = label.map { "\($0): characters" } ?? "Characters"
        guard count > 0 else {
            return "\(characters) 0 of \(total): character_offset=\(offset) is past the end. That is all."
        }
        let shown = "\(characters) \(offset + 1)–\(last) of \(total)."
        return last < total ? "\(shown) Pass character_offset=\(last) for the rest." : "\(shown) That is all."
    }

    public static func notShown(count: Int, things: String, pass argument: String) -> String {
        "\(count) \(things) are not shown. Pass \(argument) to include them."
    }

    public static func clipped(field: String, width: Int, tool: String) -> String {
        "\(field) is clipped to \(width) characters in each row. Read one in full with \(tool)."
    }

    public static func scanStopped(after count: Int, things: String, narrowBy argument: String) -> String {
        "The scan stopped after \(count) \(things); more may exist. Narrow by \(argument)."
    }

    public static func partial(after count: Int, things: String, narrowBy argument: String) -> String {
        "Partial: the time limit was reached after \(count) \(things). Narrow by \(argument)."
    }

    public static func adjusted(argument: String, asked: Int, range: ClosedRange<Int>, used: Int) -> String {
        "\(argument)=\(asked) is outside \(range.lowerBound)–\(range.upperBound); \(used) was used."
    }

    public static func adjusted(argument: String, asked: Double, range: ClosedRange<Double>, used: Double) -> String {
        "\(argument)=\(asked) is outside \(range.lowerBound)–\(range.upperBound); \(used) was used."
    }

    public static func pages(first: Int, last: Int, total: Int) -> String? {
        guard first > 1 || last < total else { return nil }
        let shown = "Pages \(first)–\(last) of \(total)."
        return last < total ? "\(shown) Pass first_page=\(last + 1) for the next pages." : "\(shown) That is all."
    }

    public static func cutForGood(limit: Int, total: Int) -> String {
        "Cut at \(limit) of \(total) characters; the rest cannot be read again."
    }

    public static func cut(limit: Int, total: Int) -> String {
        "Cut at \(limit) of \(total) characters. Narrow the call."
    }
}

extension ToolOutput {
    public func withinTheStandard() -> ToolOutput {
        let limit = isError ? ToolStandard.longestError : ToolStandard.longestResult
        let total = content.reduce(0) { sum, block in
            if case .text(let text) = block { return sum + text.utf16.count }
            return sum
        }
        guard total > limit else { return self }

        let notice = Notice.cut(limit: limit, total: total)
        var room = limit - notice.utf16.count
        var kept: [Block] = [.text(notice)]
        for block in content {
            guard case .text(let text) = block else {
                kept.append(block)
                continue
            }
            guard room > 0 else { continue }
            if text.utf16.count <= room {
                kept.append(block)
                room -= text.utf16.count
            } else {
                kept.append(.text(Self.cut(text, to: room)))
                room = 0
            }
        }
        var fitting = self
        fitting.content = kept
        return fitting
    }

    private static func cut(_ text: String, to room: Int) -> String {
        let units = text.utf16
        var head = String(units.prefix(room)) ?? String(units.prefix(room - 1)) ?? ""
        if let lineBreak = head.lastIndex(where: \.isNewline) { head = String(head[..<lineBreak]) }
        return head
    }
}

enum Deadline {
    private final class Outcome<Value: Sendable>: Sendable {
        private let continuation: Mutex<CheckedContinuation<Value?, Never>?>

        init(_ continuation: CheckedContinuation<Value?, Never>) {
            self.continuation = Mutex(continuation)
        }

        func resume(returning value: Value?) {
            continuation.withLock { pending in
                pending?.resume(returning: value)
                pending = nil
            }
        }
    }

    static func run<Value: Sendable>(
        within limit: Duration, _ work: @escaping @Sendable () async -> Value
    ) async -> Value? {
        let seconds = Double(limit.components.seconds) + Double(limit.components.attoseconds) / 1e18
        return await withCheckedContinuation { continuation in
            let outcome = Outcome<Value>(continuation)
            let task = Task {
                outcome.resume(returning: await work())
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
                outcome.resume(returning: nil)
                task.cancel()
            }
        }
    }
}
