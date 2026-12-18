import Foundation

public enum Value: Sendable, Hashable, Codable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([Value])
    case object([String: Value])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let flag = try? container.decode(Bool.self) {
            self = .bool(flag)
        } else if let number = try? container.decode(Int.self) {
            self = .int(number)
        } else if let number = try? container.decode(Double.self) {
            self = .double(number)
        } else if let text = try? container.decode(String.self) {
            self = .string(text)
        } else if let items = try? container.decode([Value].self) {
            self = .array(items)
        } else if let fields = try? container.decode([String: Value].self) {
            self = .object(fields)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "not a JSON value")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let flag): try container.encode(flag)
        case .int(let number): try container.encode(number)
        case .double(let number): try container.encode(number)
        case .string(let text): try container.encode(text)
        case .array(let items): try container.encode(items)
        case .object(let fields): try container.encode(fields)
        }
    }

    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    public var stringValue: String? {
        if case .string(let text) = self { return text }
        return nil
    }

    public var intValue: Int? {
        switch self {
        case .int(let number):
            return number
        case .double(let number):
            return Int(exactly: number)
        default:
            return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .int(let number):
            return Double(number)
        case .double(let number):
            return number
        default:
            return nil
        }
    }

    public var boolValue: Bool? {
        if case .bool(let flag) = self { return flag }
        return nil
    }

    public var arrayValue: [Value]? {
        if case .array(let items) = self { return items }
        return nil
    }

    public var objectValue: [String: Value]? {
        if case .object(let fields) = self { return fields }
        return nil
    }
}

extension Value: ExpressibleByNilLiteral, ExpressibleByBooleanLiteral,
    ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral, ExpressibleByStringInterpolation,
    ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral
{
    public init(nilLiteral: ()) { self = .null }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .int(value) }
    public init(floatLiteral value: Double) { self = .double(value) }
    public init(stringLiteral value: String) { self = .string(value) }
    public init(stringInterpolation: DefaultStringInterpolation) {
        self = .string(String(stringInterpolation: stringInterpolation))
    }
    public init(arrayLiteral elements: Value...) { self = .array(elements) }

    public init(dictionaryLiteral elements: (String, Value)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { _, last in last }))
    }
}

public enum ToolEffect: String, Sendable, CaseIterable {
    case read
    case create
    case update
    case delete
    case send
    case run

    public var isWrittenBeforeActing: Bool {
        switch self {
        case .delete, .send, .run: return true
        case .read, .create, .update: return false
        }
    }
}

public struct Tool: Sendable {
    public struct Annotations: Sendable {
        public var readOnlyHint: Bool?
        public var destructiveHint: Bool?
        public var idempotentHint: Bool?
        public var openWorldHint: Bool?

        public init(
            readOnlyHint: Bool? = nil, destructiveHint: Bool? = nil, idempotentHint: Bool? = nil,
            openWorldHint: Bool? = nil
        ) {
            self.readOnlyHint = readOnlyHint
            self.destructiveHint = destructiveHint
            self.idempotentHint = idempotentHint
            self.openWorldHint = openWorldHint
        }

        var json: Value {
            var fields: [String: Value] = [:]
            if let readOnlyHint { fields["readOnlyHint"] = .bool(readOnlyHint) }
            if let destructiveHint { fields["destructiveHint"] = .bool(destructiveHint) }
            if let idempotentHint { fields["idempotentHint"] = .bool(idempotentHint) }
            if let openWorldHint { fields["openWorldHint"] = .bool(openWorldHint) }
            return .object(fields)
        }
    }

    public var name: String
    public var title: String?
    public var description: String?
    public var inputSchema: Value
    public var annotations: Annotations
    public var effect: ToolEffect
    public var objectKind: String
    public var unconfirmedBecause: String?

    public init(
        name: String, title: String? = nil, description: String? = nil, inputSchema: Value,
        annotations: Annotations, effect: ToolEffect, on objectKind: String,
        unconfirmedBecause: String? = nil
    ) {
        self.name = name
        self.title = title
        self.description = description
        self.inputSchema = inputSchema
        self.annotations = annotations
        self.effect = effect
        self.objectKind = objectKind
        self.unconfirmedBecause = unconfirmedBecause
    }

    var json: Value {
        var declared: [String: Value] = [
            "codes.eneko.mcp/effect": .string(effect.rawValue),
            "codes.eneko.mcp/object": .string(objectKind),
        ]
        if let unconfirmedBecause {
            declared["codes.eneko.mcp/unconfirmedBecause"] = .string(unconfirmedBecause)
        }
        var fields: [String: Value] = [
            "name": .string(name), "inputSchema": inputSchema, "annotations": annotations.json,
            "_meta": .object(declared),
        ]
        if let title { fields["title"] = .string(title) }
        if let description { fields["description"] = .string(description) }
        return .object(fields)
    }
}

public struct ToolCall: Sendable {
    public var name: String
    public var arguments: [String: Value]?
    public var progressToken: Value?

    public init(name: String, arguments: [String: Value]? = nil, progressToken: Value? = nil) {
        self.name = name
        self.arguments = arguments
        self.progressToken = progressToken
    }
}

public struct TouchedObject: Sendable, Equatable {
    public var name: String
    public var identifier: String?

    public init(name: String, identifier: String? = nil) {
        self.name = name
        self.identifier = identifier
    }
}

public struct ToolOutput: Sendable, Equatable {
    public enum Block: Sendable, Equatable {
        case text(String)
        case image(data: String, mimeType: String)
    }

    public var content: [Block]
    public var objects: [TouchedObject]
    public var count: Int
    public var failure: String?

    public var isError: Bool { failure != nil }

    public init(content: [Block], objects: [TouchedObject], count: Int? = nil) {
        self.content = content
        self.objects = objects
        self.count = count ?? objects.count
        self.failure = nil
    }

    public init(text: String, objects: [TouchedObject], count: Int? = nil) {
        self.init(content: [.text(text)], objects: objects, count: count)
    }

    public init(failure: String, text: String, objects: [TouchedObject] = []) {
        self.content = [.text(text)]
        self.objects = objects
        self.count = 0
        self.failure = failure
    }

    public var text: String {
        content.compactMap { block in
            if case .text(let text) = block { return text }
            return nil
        }.joined(separator: "\n")
    }

    var json: Value {
        .array(
            content.map { block in
                switch block {
                case .text(let text):
                    return ["type": "text", "text": .string(text)]
                case .image(let data, let mimeType):
                    return ["type": "image", "data": .string(data), "mimeType": .string(mimeType)]
                }
            })
    }
}
