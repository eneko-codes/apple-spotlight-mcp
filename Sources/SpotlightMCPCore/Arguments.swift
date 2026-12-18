import Foundation

public final class Arguments {
    private let values: [String: Value]

    public private(set) var notices: [String] = []

    public init(_ values: [String: Value]?) {
        self.values = values ?? [:]
    }

    public func refuseUnknown(allowed: [String]) throws {
        let unknown = values.keys.filter { !allowed.contains($0) }.sorted()
        guard !unknown.isEmpty else { return }
        throw ToolError.unknownArguments(unknown, allowed: allowed.sorted())
    }

    private func given(_ name: String) -> Value? {
        guard let raw = values[name], !raw.isNull else { return nil }
        return raw
    }

    private func wholeNumber(_ name: String) throws -> Int? {
        guard let raw = given(name) else { return nil }
        guard let number = raw.intValue else {
            throw ToolError.badArgument(name: name, reason: "a whole number was expected")
        }
        return number
    }

    public func optionalString(_ name: String) throws -> String? {
        guard let raw = given(name) else { return nil }
        guard let text = raw.stringValue else {
            throw ToolError.badArgument(name: name, reason: "text was expected")
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func int(_ name: String, default fallback: Int, in range: ClosedRange<Int>) throws
        -> Int
    {
        guard let number = try wholeNumber(name) else { return fallback }
        return ToolStandard.clamp(number, to: range, argument: name, notices: &notices)
    }

    public func page(defaultLimit: Int, limits: ClosedRange<Int>) throws -> (limit: Int, offset: Int) {
        (
            try int("limit", default: defaultLimit, in: limits),
            try int("offset", default: 0, in: Configuration.offsetRange)
        )
    }

    public func requiredString(_ name: String) throws -> String {
        guard let text = try optionalString(name) else {
            throw ToolError.badArgument(name: name, reason: "it is required and was empty or missing")
        }
        return text
    }

    public func stringList(_ name: String, maximum: Int) throws -> [String]? {
        guard let raw = given(name) else { return nil }
        guard let items = raw.arrayValue else {
            throw ToolError.badArgument(name: name, reason: "a list of text was expected")
        }
        guard items.count <= maximum else {
            throw ToolError.badArgument(
                name: name, reason: "it holds \(items.count) entries; at most \(maximum) are allowed")
        }
        var texts: [String] = []
        for item in items {
            guard let text = item.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                !text.isEmpty
            else {
                throw ToolError.badArgument(name: name, reason: "every entry must be non-empty text")
            }
            guard !texts.contains(text) else { continue }
            texts.append(text)
        }
        return texts
    }

    public func sortDescriptors(_ name: String, maximum: Int) throws -> [SortKey]? {
        guard let raw = given(name) else { return nil }
        guard let items = raw.arrayValue else {
            throw ToolError.badArgument(
                name: name, reason: "a list of {\"key\": text, \"ascending\": true|false} was expected")
        }
        guard items.count <= maximum else {
            throw ToolError.badArgument(
                name: name, reason: "it holds \(items.count) entries; at most \(maximum) are allowed")
        }
        return try items.map { item in
            guard let fields = item.objectValue else {
                throw ToolError.badArgument(
                    name: name, reason: "every entry must be {\"key\": text, \"ascending\": true|false}")
            }
            let unknown = fields.keys.filter { $0 != "key" && $0 != "ascending" }.sorted()
            guard unknown.isEmpty else {
                throw ToolError.badArgument(
                    name: name,
                    reason: "an entry takes only key and ascending, not \(unknown.map(ToolStandard.echo).joined(separator: ", "))")
            }
            guard let key = fields["key"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                !key.isEmpty
            else {
                throw ToolError.badArgument(name: name, reason: "every entry needs a non-empty text key")
            }
            let ascending: Bool
            switch fields["ascending"] {
            case nil, .some(.null): ascending = true
            case .some(let flag):
                guard let flag = flag.boolValue else {
                    throw ToolError.badArgument(name: name, reason: "ascending must be true or false")
                }
                ascending = flag
            }
            return SortKey(key: key, ascending: ascending)
        }
    }
}
