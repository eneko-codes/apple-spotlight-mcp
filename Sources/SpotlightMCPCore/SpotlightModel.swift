import Foundation

public enum MetadataValue: Sendable, Equatable {
    case text(String)
    case number(String)
    case flag(Bool)
    case date(Date)
    case bytes(Int)
    case list([MetadataValue])
    case unsupported(String)
    case absent

    public init(_ raw: Any) {
        switch raw {
        case is NSNull: self = .absent
        case let text as String: self = .text(text)
        case let url as URL: self = .text(url.absoluteString)
        case let date as Date: self = .date(date)
        case let data as Data: self = .bytes(data.count)
        case let items as [Any]: self = .list(items.map(MetadataValue.init))
        case let number as NSNumber:
            self =
                CFGetTypeID(number) == CFBooleanGetTypeID()
                ? .flag(number.boolValue) : .number(number.stringValue)
        default: self = .unsupported(String(describing: type(of: raw)))
        }
    }
}

public struct SortKey: Sendable, Equatable {
    public let key: String
    public let ascending: Bool

    public init(key: String, ascending: Bool) {
        self.key = key
        self.ascending = ascending
    }
}

public struct QueryScope: Sendable, Equatable {
    public let predicate: String
    public let searchScopes: [String]
    public let deadline: TimeInterval

    public init(predicate: String, searchScopes: [String], deadline: TimeInterval) {
        self.predicate = predicate
        self.searchScopes = searchScopes
        self.deadline = deadline
    }
}

public struct ResultsRequest: Sendable, Equatable {
    public let scope: QueryScope
    public let sortDescriptors: [SortKey]
    public let attributes: [String]
    public let limit: Int
    public let offset: Int

    public init(
        scope: QueryScope, sortDescriptors: [SortKey], attributes: [String], limit: Int, offset: Int
    ) {
        self.scope = scope
        self.sortDescriptors = sortDescriptors
        self.attributes = attributes
        self.limit = limit
        self.offset = offset
    }
}

public struct ValueListsRequest: Sendable, Equatable {
    public let scope: QueryScope
    public let valueListAttributes: [String]

    public init(scope: QueryScope, valueListAttributes: [String]) {
        self.scope = scope
        self.valueListAttributes = valueListAttributes
    }
}

public struct GroupsRequest: Sendable, Equatable {
    public let scope: QueryScope
    public let groupingAttributes: [String]

    public init(scope: QueryScope, groupingAttributes: [String]) {
        self.scope = scope
        self.groupingAttributes = groupingAttributes
    }
}

public struct AttributeValue: Sendable, Equatable {
    public let name: String
    public let value: MetadataValue?

    public init(name: String, value: MetadataValue?) {
        self.name = name
        self.value = value
    }
}

public struct ResultRow: Sendable, Equatable {
    public let path: String
    public let values: [AttributeValue]

    public init(path: String, values: [AttributeValue]) {
        self.path = path
        self.values = values
    }
}

public struct ResultsPage: Sendable, Equatable {
    public let rows: [ResultRow]
    public let resultCount: Int
    public let timedOut: Bool

    public init(rows: [ResultRow], resultCount: Int, timedOut: Bool = false) {
        self.rows = rows
        self.resultCount = resultCount
        self.timedOut = timedOut
    }
}

public struct ValueTuple: Sendable, Equatable {
    public let attribute: String
    public let value: MetadataValue?
    public let count: Int

    public init(attribute: String, value: MetadataValue?, count: Int) {
        self.attribute = attribute
        self.value = value
        self.count = count
    }
}

public struct ValueListsOutcome: Sendable, Equatable {
    public let tuples: [ValueTuple]
    public let resultCount: Int
    public let timedOut: Bool
    public let truncated: Bool

    public init(
        tuples: [ValueTuple], resultCount: Int, timedOut: Bool = false, truncated: Bool = false
    ) {
        self.tuples = tuples
        self.resultCount = resultCount
        self.timedOut = timedOut
        self.truncated = truncated
    }
}

public struct GroupRow: Sendable, Equatable {
    public let depth: Int
    public let attribute: String
    public let value: MetadataValue?
    public let resultCount: Int
    public let subgroupCount: Int

    public init(
        depth: Int, attribute: String, value: MetadataValue?, resultCount: Int, subgroupCount: Int
    ) {
        self.depth = depth
        self.attribute = attribute
        self.value = value
        self.resultCount = resultCount
        self.subgroupCount = subgroupCount
    }
}

public struct GroupsOutcome: Sendable, Equatable {
    public let rows: [GroupRow]
    public let resultCount: Int
    public let timedOut: Bool
    public let truncated: Bool

    public init(
        rows: [GroupRow], resultCount: Int, timedOut: Bool = false, truncated: Bool = false
    ) {
        self.rows = rows
        self.resultCount = resultCount
        self.timedOut = timedOut
        self.truncated = truncated
    }
}

public struct ItemRecord: Sendable, Equatable {
    public let path: String
    public let values: [AttributeValue]

    public init(path: String, values: [AttributeValue]) {
        self.path = path
        self.values = values
    }
}

public struct AttributeInfo: Sendable, Equatable {
    public let name: String
    public let displayName: String?
    public let displayDescription: String?
    public let isMultiValued: Bool?

    public init(
        name: String, displayName: String?, displayDescription: String?, isMultiValued: Bool?
    ) {
        self.name = name
        self.displayName = displayName
        self.displayDescription = displayDescription
        self.isMultiValued = isMultiValued
    }
}

public struct SchemaOutcome: Sendable, Equatable {
    public let attributes: [AttributeInfo]
    public let contentTypeKnown: Bool

    public init(attributes: [AttributeInfo], contentTypeKnown: Bool = true) {
        self.attributes = attributes
        self.contentTypeKnown = contentTypeKnown
    }
}

public enum FolderState: String, Sendable, Equatable {
    case reachable
    case missing
    case macOSRefused
    case modeRefused
}

public struct SkippedFolder: Sendable, Equatable {
    public let path: String
    public let state: FolderState

    public init(path: String, state: FolderState) {
        self.path = path
        self.state = state
    }
}

public struct SearchPlan: Sendable, Equatable {
    public let searched: [String]
    public let skipped: [SkippedFolder]

    public init(searched: [String], skipped: [SkippedFolder]) {
        self.searched = searched
        self.skipped = skipped
    }
}
