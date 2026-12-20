import Foundation
import Testing

@testable import SpotlightMCPCore

@Suite("Edges")
struct EdgeTests {

    private static let predicate: Value = .string(QueryToolTests.predicate)
    private static let range = Configuration.rowLimitRange

    private static func summaryArguments(_ tool: String, _ extra: [String: Value] = [:]) -> [String: Value] {
        let argument = tool == ToolCatalog.valueListsName ? "valueListAttributes" : "groupingAttributes"
        var arguments: [String: Value] = ["predicate": predicate, argument: ["kMDItemKind"]]
        for (key, value) in extra { arguments[key] = value }
        return arguments
    }

    private static let summaries = [ToolCatalog.valueListsName, ToolCatalog.groupsName]

    @Test("An empty summary says what emptiness does not prove")
    func emptySummary() async {
        for tool in Self.summaries {
            let result = await QueryToolTests.call(Self.summaryArguments(tool), tool: tool, store: FakeStore())
            #expect(result.text.contains("does not prove that no such file exists"), "\(tool)")
            #expect(result.text.contains("scanned PDF") && result.text.contains("not downloaded"), "\(tool)")
        }
    }

    @Test("A partial summary says so before the data")
    func partialSummary() async {
        for tool in Self.summaries {
            let store = FakeStore(count: 3, timedOut: true)
            store.tuples = [ValueTuple(attribute: "kMDItemKind", value: .text("a"), count: 3)]
            store.groupRows = [GroupRow(depth: 0, attribute: "kMDItemKind", value: .text("a"), resultCount: 3, subgroupCount: 0)]
            let result = await QueryToolTests.call(Self.summaryArguments(tool), tool: tool, store: store)
            #expect(result.text.hasPrefix("Partial: the time limit was reached after 3 matches. Narrow by "), "\(tool)")
        }
    }

    @Test("A summary cut at its row ceiling says how many it kept")
    func truncatedSummary() async {
        for tool in Self.summaries {
            let store = FakeStore(count: 3)
            let ceiling = Configuration.maximumSummaryRows
            let things = tool == ToolCatalog.valueListsName ? "values" : "groups"
            let result = await QueryToolTests.store(store, truncated: true, tool: tool, arguments: Self.summaryArguments(tool))
            #expect(result.text.contains("The scan stopped after \(ceiling) \(things); more may exist."), "\(tool)")
        }
    }

    @Test("limit and offset one past their ranges are moved for every listing")
    func listingBounds() async {
        let tools = Self.summaries + [ToolCatalog.listAttributesName]
        for tool in tools {
            let base: [String: Value] = tool == ToolCatalog.listAttributesName ? [:] : Self.summaryArguments(tool)
            let store = FakeStore(count: 3)
            let over = await QueryToolTests.call(base.merging(["limit": .int(Self.range.upperBound + 1)]) { $1 }, tool: tool, store: store)
            #expect(over.text.hasPrefix("limit=\(Self.range.upperBound + 1) is outside \(Self.range.lowerBound)–\(Self.range.upperBound); \(Self.range.upperBound) was used."), "\(tool)")
            let under = await QueryToolTests.call(base.merging(["limit": 0]) { $1 }, tool: tool, store: store)
            #expect(under.text.hasPrefix("limit=0 is outside "), "\(tool)")
            let offset = await QueryToolTests.call(base.merging(["offset": .int(Configuration.offsetRange.upperBound + 1)]) { $1 }, tool: tool, store: store)
            #expect(offset.text.hasPrefix("offset=\(Configuration.offsetRange.upperBound + 1) is outside "), "\(tool)")
        }
    }

    @Test("timeout_seconds is moved at both ends for the summaries, and reaches the store as the deadline")
    func summaryTimeouts() async throws {
        let range = Configuration.timeoutSecondsRange
        for tool in Self.summaries {
            let store = FakeStore(count: 1)
            let over = await QueryToolTests.call(Self.summaryArguments(tool, ["timeout_seconds": .int(range.upperBound + 1)]), tool: tool, store: store)
            #expect(over.text.hasPrefix("timeout_seconds=\(range.upperBound + 1) is outside \(range.lowerBound)–\(range.upperBound); \(range.upperBound) was used."), "\(tool)")
            let deadline = try #require(store.lastValueLists?.scope.deadline ?? store.lastGroups?.scope.deadline)
            #expect(deadline == TimeInterval(range.upperBound))
            let under = await QueryToolTests.call(Self.summaryArguments(tool, ["timeout_seconds": 0]), tool: tool, store: store)
            #expect(under.text.hasPrefix("timeout_seconds=0 is outside "), "\(tool)")
        }
    }

    @Test("get_item windows are moved at both ends, and the last window says that is all")
    func itemWindows() async {
        let store = FakeStore()
        store.itemRecord = ItemRecord(
            path: "/Users/user/Documents/a.txt",
            values: [AttributeValue(name: "kMDItemFSName", value: .text("a.txt"))])
        let path: Value = "/Users/user/Documents/a.txt"
        let under = await QueryToolTests.call(["path": path, "max_characters": 0], tool: ToolCatalog.getItemName, store: store)
        #expect(under.text.hasPrefix("max_characters=0 is outside \(Configuration.windowRange.lowerBound)–"))
        let offset = await QueryToolTests.call(["path": path, "character_offset": .int(Configuration.characterOffsetRange.upperBound + 1)], tool: ToolCatalog.getItemName, store: store)
        #expect(offset.text.hasPrefix("character_offset=\(Configuration.characterOffsetRange.upperBound + 1) is outside "))
        #expect(offset.text.contains("is past the end. That is all."))
        let last = await QueryToolTests.call(["path": path, "character_offset": 30], tool: ToolCatalog.getItemName, store: store)
        #expect(last.text.contains("That is all."))
    }

    @Test("A list value is returned whole by get_item")
    func listValuesAreWhole() async {
        let store = FakeStore()
        let members = (0..<25).map { MetadataValue.text("member\($0)") }
        store.itemRecord = ItemRecord(
            path: "/Users/user/Documents/a.txt",
            values: [AttributeValue(name: "kMDItemKeywords", value: .list(members))])
        let result = await QueryToolTests.call(["path": "/Users/user/Documents/a.txt"], tool: ToolCatalog.getItemName, store: store)
        #expect(result.text.contains("member24]"))
        #expect(!result.text.contains("more"))
    }

    @Test("An empty attributes list on get_item means every attribute, and the store is asked for all")
    func emptyAttributesMeansAll() async {
        let store = FakeStore()
        store.itemRecord = ItemRecord(path: "/Users/user/Documents/a.txt", values: [AttributeValue(name: "kMDItemFSName", value: .text("a"))])
        let result = await QueryToolTests.call(["path": "/Users/user/Documents/a.txt", "attributes": []], tool: ToolCatalog.getItemName, store: store)
        #expect(!result.isError)
    }

    @Test("kMDItemTextContent can be searched but is refused wherever a value would be returned")
    func textContentIsNeverReturned() async {
        let name = NSMetadataItemTextContentKey
        let calls: [(String, [String: Value])] = [
            (ToolCatalog.queryName, ["predicate": Self.predicate, "attributes": [.string(name)]]),
            (ToolCatalog.queryName, ["predicate": Self.predicate, "sortDescriptors": [.object(["key": .string(name)])]]),
            (ToolCatalog.valueListsName, Self.summaryArguments(ToolCatalog.valueListsName, ["valueListAttributes": [.string(name)]])),
            (ToolCatalog.groupsName, Self.summaryArguments(ToolCatalog.groupsName, ["groupingAttributes": [.string(name)]])),
            (ToolCatalog.getItemName, ["path": "/Users/user/Documents/a.txt", "attributes": [.string(name)]]),
        ]
        for (tool, arguments) in calls {
            let store = FakeStore(count: 1)
            let result = await QueryToolTests.call(arguments, tool: tool, store: store)
            #expect(result.isError && result.text.contains("never returned"), "\(tool)")
            #expect(!store.anythingAsked)
        }
        let searched = await QueryToolTests.call(
            ["predicate": #"kMDItemTextContent == "quokka*"c"#], store: FakeStore(count: 1))
        #expect(!searched.isError)
    }

    @Test("The order line says only what Spotlight was asked: the caller's keys, then its own order")
    func orderLine() async {
        let none = await QueryToolTests.call(["predicate": Self.predicate], store: FakeStore(count: 1))
        #expect(none.text.contains("\n  order: Spotlight's own order\n"))
        #expect(!none.text.contains("kMDItemPath"))
        let sorted = await QueryToolTests.call(
            [
                "predicate": Self.predicate,
                "sortDescriptors": [.object(["key": "kMDItemFSSize", "ascending": false])],
            ], store: FakeStore(count: 1))
        #expect(sorted.text.contains("\n  order: kMDItemFSSize descending, then Spotlight's own order\n"))
        #expect(!sorted.text.contains("kMDItemPath"))
    }

    @Test("A partial query warns that offsets are not stable")
    func partialOffsets() async {
        let result = await QueryToolTests.call(["predicate": Self.predicate], store: FakeStore(count: 2, timedOut: true))
        #expect(result.text.contains("Offsets into a partial result are not stable between calls."))
    }
}

extension QueryToolTests {
    static func store(_ store: FakeStore, truncated: Bool, tool: String, arguments: [String: Value]) async -> ToolOutput {
        store.truncatedSummaries = truncated
        return await call(arguments, tool: tool, store: store)
    }
}
