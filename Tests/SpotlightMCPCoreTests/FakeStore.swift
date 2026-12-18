import Foundation

@testable import SpotlightMCPCore

final class FakeStore: SpotlightStore, @unchecked Sendable {
    private let lock = NSLock()
    private var recordedResults: ResultsRequest?
    private var recordedValueLists: ValueListsRequest?
    private var recordedGroups: GroupsRequest?
    private var recordedItemPath: String?
    private var recordedSchemaContentType: String??

    var rows: [ResultRow]
    var resultCount: Int
    var timedOut: Bool
    var delay: Duration?
    var tuples: [ValueTuple] = []
    var groupRows: [GroupRow] = []
    var itemRecord: ItemRecord?
    var schemaOutcome = SchemaOutcome(attributes: [])
    var unknownAttributes: Set<String> = []
    var folderStates: [String: FolderState] = [:]
    var failure: ToolError?
    var truncatedSummaries = false

    init(count: Int = 0, pathWidth: Int = 60, timedOut: Bool = false, delay: Duration? = nil) {
        rows = (0..<count).map { Self.row($0, pathWidth: pathWidth) }
        resultCount = count
        self.timedOut = timedOut
        self.delay = delay
    }

    static func name(_ index: Int) -> String { "invented-\(String(format: "%04d", index)).txt" }

    static func row(_ index: Int, pathWidth: Int, folder: String = "/Users/user/Documents/")
        -> ResultRow
    {
        let leaf = name(index)
        let padding = String(repeating: "d", count: max(0, pathWidth - folder.count - leaf.count - 1))
        let path = padding.isEmpty ? folder + leaf : folder + padding + "/" + leaf
        return ResultRow(
            path: path,
            values: [
                AttributeValue(name: "kMDItemFSSize", value: .number("1234567")),
                AttributeValue(name: "kMDItemKind", value: .text("Plain Text")),
            ])
    }

    var lastResults: ResultsRequest? { lock.withLock { recordedResults } }
    var lastValueLists: ValueListsRequest? { lock.withLock { recordedValueLists } }
    var lastGroups: GroupsRequest? { lock.withLock { recordedGroups } }
    var lastItemPath: String? { lock.withLock { recordedItemPath } }
    var anythingAsked: Bool {
        lock.withLock {
            recordedResults != nil || recordedValueLists != nil || recordedGroups != nil
                || recordedItemPath != nil || recordedSchemaContentType != nil
        }
    }

    func canonicalise(_ path: String) -> String { (path as NSString).standardizingPath }
    func probe(_ path: String) -> FolderState {
        if let state = folderStates[path] { return state }
        let inside = Folders.reachable(home: "/Users/user").contains { path == $0.path || path.hasPrefix($0.path + "/") }
        return inside ? .reachable : .macOSRefused
    }
    func isValidQuery(_ predicate: String) -> Bool { SystemSpotlightStore.isValid(predicate) }
    func knowsAttribute(_ name: String) -> Bool { !unknownAttributes.contains(name) }

    private func settle() async throws {
        if let delay { try await Task.sleep(for: delay) }
        if let failure { throw failure }
    }

    func query(_ request: ResultsRequest) async throws -> ResultsPage {
        lock.withLock { recordedResults = request }
        try await settle()
        return ResultsPage(
            rows: Array(rows.dropFirst(request.offset).prefix(request.limit)),
            resultCount: resultCount, timedOut: timedOut)
    }

    func valueLists(_ request: ValueListsRequest) async throws -> ValueListsOutcome {
        lock.withLock { recordedValueLists = request }
        try await settle()
        return ValueListsOutcome(tuples: tuples, resultCount: resultCount, timedOut: timedOut, truncated: truncatedSummaries)
    }

    func groups(_ request: GroupsRequest) async throws -> GroupsOutcome {
        lock.withLock { recordedGroups = request }
        try await settle()
        return GroupsOutcome(rows: groupRows, resultCount: resultCount, timedOut: timedOut, truncated: truncatedSummaries)
    }

    func item(atPath path: String, attributes: [String]?) throws -> ItemRecord? {
        lock.withLock { recordedItemPath = path }
        return itemRecord
    }

    func schema(contentType: String?) throws -> SchemaOutcome {
        lock.withLock { recordedSchemaContentType = .some(contentType) }
        return schemaOutcome
    }
}
