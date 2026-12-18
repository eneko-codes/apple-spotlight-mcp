import Foundation
import Testing

@testable import SpotlightMCPCore

@Suite("Bounds")
struct BoundsTests {

    private static let calendar = QueryToolTests.calendar
    private static let predicate: Value = .string(QueryToolTests.predicate)
    private static let defaultLimit = Configuration.defaultQueryLimit
    private static let limits = Configuration.queryLimitRange

    private static func call(
        _ arguments: [String: Value] = ["predicate": predicate],
        tool: String = ToolCatalog.queryName,
        store: any SpotlightStore, timeout: Duration = SpotlightTools.defaultTimeout
    ) async -> ToolOutput {
        let tools = SpotlightTools(store: store, home: "/Users/user", calendar: calendar, timeout: timeout)
        return await tools.handle(ToolCall(name: tool, arguments: arguments))
    }

    private static func query(_ extra: [String: Value]) -> [String: Value] {
        var arguments: [String: Value] = ["predicate": predicate]
        for (key, value) in extra { arguments[key] = value }
        return arguments
    }

    private static func shown(_ text: String, of count: Int) -> [Int] {
        (0..<count).filter { text.contains(FakeStore.name($0)) }
    }

    @Test("A call with only a predicate returns one default page, announced before the data")
    func defaultPage() async {
        let total = Self.defaultLimit + 5
        let result = await Self.call(store: FakeStore(count: total))
        #expect(!result.isError)
        #expect(
            result.text.hasPrefix(
                "Showing 1–\(Self.defaultLimit) of \(total) matches. Pass offset=\(Self.defaultLimit) for the next page.\n\n"))
        #expect(Self.shown(result.text, of: total) == Array(0..<Self.defaultLimit))
        #expect(result.text.utf16.count <= ToolStandard.usualPage)
    }

    @Test("A result that holds every match from the start carries no notice")
    func wholeResultHasNoNotice() async {
        let result = await Self.call(store: FakeStore(count: Self.defaultLimit))
        #expect(Self.shown(result.text, of: Self.defaultLimit).count == Self.defaultLimit)
        #expect(!result.text.contains("Showing"))
        #expect(!result.text.contains("is outside"))
        #expect(!result.text.contains("Partial"))
    }

    @Test("limit at its maximum is used as asked, and a full page of ordinary paths fits a result")
    func limitAtItsMaximum() async {
        let maximum = Self.limits.upperBound
        let total = maximum + 10
        let result = await Self.call(
            Self.query(["limit": .int(maximum)]), store: FakeStore(count: total, pathWidth: 150))
        #expect(!result.text.contains("is outside"))
        #expect(result.text.hasPrefix("Showing 1–\(maximum) of \(total) matches. Pass offset=\(maximum) for the next page.\n\n"))
        #expect(Self.shown(result.text, of: total) == Array(0..<maximum))
        #expect(result.text.utf16.count <= ToolStandard.longestResult)
    }

    @Test("limit one past either end is moved to the nearest value, and the result says which")
    func limitPastItsRange() async {
        let maximum = Self.limits.upperBound
        let total = maximum + 10
        let store = FakeStore(count: total)
        let over = await Self.call(Self.query(["limit": .int(maximum + 1)]), store: store)
        #expect(
            over.text.hasPrefix(
                """
                limit=\(maximum + 1) is outside \(Self.limits.lowerBound)–\(maximum); \(maximum) was used.
                Showing 1–\(maximum) of \(total) matches. Pass offset=\(maximum) for the next page.


                """))
        let under = await Self.call(Self.query(["limit": .int(0)]), store: store)
        #expect(under.text.hasPrefix("limit=0 is outside \(Self.limits.lowerBound)–\(maximum); 1 was used.\nShowing 1–1 of \(total) "))
        #expect(Self.shown(under.text, of: total) == [0])
    }

    @Test("Each page starts where the last one ended, and the last says that is all")
    func pagesChain() async {
        let store = FakeStore(count: 7)
        let first = await Self.call(Self.query(["limit": 3]), store: store)
        #expect(first.text.hasPrefix("Showing 1–3 of 7 matches. Pass offset=3 for the next page.\n\n"))
        let second = await Self.call(Self.query(["limit": 3, "offset": 3]), store: store)
        #expect(second.text.hasPrefix("Showing 4–6 of 7 matches. Pass offset=6 for the next page.\n\n"))
        let last = await Self.call(Self.query(["limit": 3, "offset": 6]), store: store)
        #expect(last.text.hasPrefix("Showing 7–7 of 7 matches. That is all.\n\n"))
        #expect(Self.shown(first.text, of: 7) == [0, 1, 2])
        #expect(Self.shown(second.text, of: 7) == [3, 4, 5])
        #expect(Self.shown(last.text, of: 7) == [6])
    }

    @Test("An offset past the end says so, and an offset past its range is moved")
    func offsetPastTheEnd() async {
        let store = FakeStore(count: 7)
        let past = await Self.call(Self.query(["offset": 40]), store: store)
        #expect(past.text.hasPrefix("Showing 0 of 7 matches: offset=40 is past the end. That is all."))
        let range = Configuration.offsetRange
        let beyond = await Self.call(Self.query(["offset": .int(range.upperBound + 1)]), store: store)
        #expect(beyond.text.hasPrefix("offset=\(range.upperBound + 1) is outside \(range.lowerBound)–\(range.upperBound); \(range.upperBound) was used."))
        let negative = await Self.call(Self.query(["offset": -1]), store: store)
        #expect(negative.text.hasPrefix("offset=-1 is outside "))
    }

    @Test("A page of very long paths holds fewer rows than limit and says where to resume")
    func widePageShrinks() async {
        let maximum = Self.limits.upperBound
        let result = await Self.call(
            Self.query(["limit": .int(maximum)]),
            store: FakeStore(count: maximum + 20, pathWidth: 3_000))
        #expect(result.text.utf16.count <= ToolStandard.longestResult)
        #expect(!result.text.contains("Cut at"))
        let shown = Self.shown(result.text, of: maximum + 20)
        #expect(shown == Array(0..<shown.count))
        #expect(shown.count < maximum)
        #expect(result.text.contains("Showing 1–\(shown.count) of \(maximum + 20) matches. Pass offset=\(shown.count) for the next page."))
    }

    @Test("A long value is clipped in a row, and the result says so and where to read it in full")
    func longValueIsClipped() async {
        let store = FakeStore(count: 1)
        store.rows = [
            ResultRow(
                path: "/Users/user/Documents/a.txt",
                values: [AttributeValue(name: "kMDItemTitle", value: .text(String(repeating: "t", count: 5_000)))])
        ]
        let result = await Self.call(store: store)
        #expect(result.text.hasPrefix("A value is clipped to \(Configuration.valueWidth) characters in each row. Read one in full with \(ToolCatalog.getItemName)."))
        #expect(!result.text.contains(String(repeating: "t", count: Configuration.valueWidth + 1)))
    }

    @Test("Nothing found is said as no matches, not as a page notice")
    func noMatches() async {
        let result = await Self.call(store: FakeStore(count: 0))
        #expect(result.text.contains("(no matches)"))
        #expect(result.text.contains("does not prove"))
        #expect(!result.text.contains("Showing"))
    }

    @Test("A deadline that passes inside Spotlight is announced as partial, before the data")
    func partialResults() async {
        let store = FakeStore(count: 3, timedOut: true)
        let result = await Self.call(store: store)
        #expect(!result.isError)
        #expect(result.text.hasPrefix("Partial: the time limit was reached after 3 matches. Narrow by "))
        #expect(result.text.contains("Spotlight: partial results"))
        #expect(Self.shown(result.text, of: 3) == [0, 1, 2])
        #expect(!result.text.contains("That is all"))
        let paged = await Self.call(Self.query(["limit": 2]), store: store)
        #expect(paged.text.contains("Showing 1–2 matches; more exist. Pass offset=2 for the next page."))
    }

    @Test("timeout_seconds one past either end is moved to the nearest value, and the result says which")
    func timeoutBounds() async throws {
        let range = Configuration.timeoutSecondsRange
        let store = FakeStore(count: 1)
        let over = await Self.call(Self.query(["timeout_seconds": .int(range.upperBound + 1)]), store: store)
        #expect(over.text.hasPrefix("timeout_seconds=\(range.upperBound + 1) is outside \(range.lowerBound)–\(range.upperBound); \(range.upperBound) was used."))
        #expect(try #require(store.lastResults).scope.deadline == TimeInterval(range.upperBound))
        let under = await Self.call(Self.query(["timeout_seconds": 0]), store: store)
        #expect(under.text.hasPrefix("timeout_seconds=0 is outside "))
        #expect(try #require(store.lastResults).scope.deadline == TimeInterval(range.lowerBound))
        #expect(Duration.seconds(range.upperBound) < SpotlightTools.defaultTimeout)
        #expect(SpotlightTools.defaultTimeout <= ToolStandard.timeLimit)
    }

    @Test("Value lists and groups page their rows with the standard notices")
    func summaryPages() async {
        let tuples = (0..<7).map {
            ValueTuple(attribute: "kMDItemKind", value: .text("kind \($0)"), count: 7 - $0)
        }
        let store = FakeStore(count: 7)
        store.tuples = tuples
        store.groupRows = (0..<7).map {
            GroupRow(depth: 0, attribute: "kMDItemKind", value: .text("kind \($0)"), resultCount: 1, subgroupCount: 0)
        }
        for (tool, argument) in [
            (ToolCatalog.valueListsName, "valueListAttributes"), (ToolCatalog.groupsName, "groupingAttributes"),
        ] {
            let things = tool == ToolCatalog.valueListsName ? "values" : "groups"
            let arguments: [String: Value] = ["predicate": Self.predicate, argument: ["kMDItemKind"]]
            let first = await Self.call(arguments.merging(["limit": 3]) { $1 }, tool: tool, store: store)
            #expect(first.text.hasPrefix("Showing 1–3 of 7 \(things). Pass offset=3 for the next page.\n\n"), "\(tool)")
            let last = await Self.call(arguments.merging(["limit": 3, "offset": 6]) { $1 }, tool: tool, store: store)
            #expect(last.text.hasPrefix("Showing 7–7 of 7 \(things). That is all.\n\n"), "\(tool)")
            #expect(last.text.contains("kind 6") && !last.text.contains("kind 5"))
        }
    }

    @Test("get_item returns a window of its text and says where the rest is")
    func itemWindow() async {
        let store = FakeStore()
        store.itemRecord = ItemRecord(
            path: "/Users/user/Documents/a.txt",
            values: (0..<400).map { AttributeValue(name: "attribute\($0)", value: .text(String(repeating: "v", count: 40))) })
        let result = await Self.call(
            ["path": "/Users/user/Documents/a.txt", "max_characters": 1000],
            tool: ToolCatalog.getItemName, store: store)
        #expect(result.text.hasPrefix("Characters 1–1000 of "))
        #expect(result.text.contains("Pass character_offset=1000 for the rest."))
        let second = await Self.call(
            ["path": "/Users/user/Documents/a.txt", "max_characters": 1000, "character_offset": 1000],
            tool: ToolCatalog.getItemName, store: store)
        #expect(second.text.hasPrefix("Characters 1001–2000 of "))
        let wide = await Self.call(
            ["path": "/Users/user/Documents/a.txt", "max_characters": .int(Configuration.windowRange.upperBound + 1)],
            tool: ToolCatalog.getItemName, store: store)
        #expect(wide.text.hasPrefix("max_characters=\(Configuration.windowRange.upperBound + 1) is outside "))
        #expect(wide.text.utf16.count <= ToolStandard.longestResult)
    }

    @Test("The attribute listing pages, and the schema's size fits")
    func attributePages() async {
        let store = FakeStore()
        store.schemaOutcome = SchemaOutcome(
            attributes: (0..<300).map {
                AttributeInfo(name: "kMDItem\($0)", displayName: "Name \($0)", displayDescription: "Description \($0)", isMultiValued: false)
            })
        let first = await Self.call([:], tool: ToolCatalog.listAttributesName, store: store)
        #expect(first.text.hasPrefix("Showing 1–\(Configuration.defaultRowLimit) of 300 attributes. Pass offset=\(Configuration.defaultRowLimit) for the next page.\n\n"))
        let last = await Self.call(["offset": 299], tool: ToolCatalog.listAttributesName, store: store)
        #expect(last.text.hasPrefix("Showing 300–300 of 300 attributes. That is all."))
        let maximum = await Self.call(
            ["limit": .int(Configuration.rowLimitRange.upperBound)],
            tool: ToolCatalog.listAttributesName, store: store)
        #expect(maximum.text.utf16.count <= ToolStandard.longestResult)
    }

    @Test("An argument the schema does not list is refused, naming the ones allowed")
    func unknownArguments() async {
        let store = FakeStore(count: 3)
        let renamed = await Self.call(Self.query(["name_contains": "x"]), store: store)
        #expect(renamed.isError)
        #expect(renamed.text.contains("Not an argument of this tool: 'name_contains'"))
        #expect(renamed.text.contains("predicate"))
        #expect(!store.anythingAsked)
        let status = await Self.call(["folder": "/x"], tool: ToolCatalog.statusName, store: store)
        #expect(status.isError && status.text.contains("this tool takes no arguments"))
        let retired = await Self.call([:], tool: "spotlight_search", store: store)
        #expect(retired.isError && retired.text.contains("is not a tool of this server"))
    }

    @Test("A wrong type is refused with the form expected")
    func wrongTypes() async {
        let limit = await Self.call(Self.query(["limit": "ten"]), store: FakeStore(count: 1))
        #expect(limit.isError && limit.text.contains("a whole number was expected"))
        let timeout = await Self.call(Self.query(["timeout_seconds": "slow"]), store: FakeStore(count: 1))
        #expect(timeout.isError && timeout.text.contains("a whole number was expected"))
    }

    @Test("A call that never comes back is abandoned inside the time limit, with an error saying so")
    func callTimesOut() async {
        let result = await Self.call(
            store: FakeStore(count: 1, delay: .seconds(30)), timeout: .milliseconds(50))
        #expect(result.isError)
        #expect(result.text.contains("did not finish within"))
        #expect(result.text.contains(SpotlightTools.timeoutAdvice(for: ToolCatalog.queryName)))
    }

    @Test("An error repeats at most a short piece of what the caller sent")
    func errorsClipWhatTheyEcho() async {
        let long = String(repeating: "n", count: 5000)
        let tool = await Self.call([:], tool: long, store: FakeStore(count: 1))
        #expect(tool.isError && tool.text.contains("is not a tool of this server"))
        #expect(tool.text.count < ToolStandard.echoWidth + 60)

        let folder = await Self.call(
            Self.query(["searchScopes": [.string("/elsewhere/" + long)]]), store: FakeStore(count: 1))
        #expect(folder.isError && folder.text.utf16.count <= ToolStandard.longestError / 10)
        let name = await Self.call(Self.query([long: 1]), store: FakeStore(count: 1))
        #expect(name.isError && name.text.utf16.count <= ToolStandard.longestError / 10)
        let predicate = await Self.call(["predicate": .string(long)], store: FakeStore(count: 1))
        #expect(predicate.isError && predicate.text.utf16.count <= ToolStandard.longestError / 10)
        let store = FakeStore(count: 1)
        store.unknownAttributes = [long]
        let attribute = await Self.call(Self.query(["attributes": [.string(long)]]), store: store)
        #expect(attribute.isError && attribute.text.utf16.count <= ToolStandard.longestError / 10)
    }

    @Test("Every error this server words is far inside the longest error")
    func errorsAreShort() {
        let long = String(repeating: "n", count: 5000)
        let errors: [ToolError] = [
            .badArgument(name: long, reason: "x"),
            .unknownArguments([long, long, long, long, long], allowed: ["a", "b"]), .unknownTool(long),
            .timedOut(seconds: 60, advice: SpotlightTools.timeoutAdvice(for: ToolCatalog.queryName)),
            .storeFailure(long), .malformedQuery(long), .unknownAttribute(argument: "attributes", name: long),
            .noMetadata(path: long),
            .notFound(path: long), .macOSRefused(path: long), .filePermissionRefused(path: long),
            .nothingToSearch(reasons: (0..<4).map { _ in String(repeating: "r", count: 300) }),
        ]
        for error in errors {
            #expect(error.message.utf16.count <= ToolStandard.longestError / 5, "\(Diagnostics.kind(of: error))")
        }
    }

    @Test("The instructions and every tool description are within the longest a client keeps")
    func textsAreWithinTheLimit() {
        #expect(ToolStandard.overlongTexts(instructions: SpotlightMCPServer.instructions, catalog: ToolCatalog.all).isEmpty)
        #expect(!SpotlightMCPServer.instructions.isEmpty)
    }

    private func properties(of tool: Tool) -> [String: [String: Value]] {
        guard case .object(let schema) = tool.inputSchema,
            case .object(let properties)? = schema["properties"]
        else { return [:] }
        return properties.compactMapValues(\.objectValue)
    }

    @Test("The schema states the ranges and defaults the code enforces, and the texts quote the same figures")
    func schemaAgreesWithTheCode() throws {
        let fields = properties(of: ToolCatalog.query)
        let limit = try #require(fields["limit"])
        #expect(limit["minimum"]?.intValue == Self.limits.lowerBound)
        #expect(limit["maximum"]?.intValue == Self.limits.upperBound)
        #expect(limit["default"]?.intValue == Self.defaultLimit)
        let offset = try #require(fields["offset"])
        #expect(offset["minimum"]?.intValue == Configuration.offsetRange.lowerBound)
        #expect(offset["maximum"]?.intValue == Configuration.offsetRange.upperBound)
        let timeout = try #require(fields["timeout_seconds"])
        #expect(timeout["minimum"]?.intValue == Configuration.timeoutSecondsRange.lowerBound)
        #expect(timeout["maximum"]?.intValue == Configuration.timeoutSecondsRange.upperBound)
        #expect(timeout["default"]?.intValue == Configuration.defaultTimeoutSeconds)
        #expect(fields["searchScopes"]?["maxItems"]?.intValue == Configuration.maximumSearchScopes)
        #expect(fields["attributes"]?["maxItems"]?.intValue == Configuration.maximumAttributes)
        #expect(fields["sortDescriptors"]?["maxItems"]?.intValue == Configuration.maximumSortDescriptors)
        let description = try #require(ToolCatalog.query.description)
        #expect(description.contains("A page holds \(Self.defaultLimit) files by default, at most \(Self.limits.upperBound)"))
        for tool in ToolCatalog.all {
            #expect(Set(ToolCatalog.argumentNames(of: tool)) == Set(properties(of: tool).keys))
        }
        let summaries = [
            (ToolCatalog.valueLists, "valueListAttributes", Configuration.maximumValueListAttributes),
            (ToolCatalog.groups, "groupingAttributes", Configuration.maximumGroupingAttributes),
        ]
        for (tool, argument, maximum) in summaries {
            let fields = properties(of: tool)
            #expect(fields[argument]?["maxItems"]?.intValue == maximum)
            #expect(fields["limit"]?["maximum"]?.intValue == Configuration.rowLimitRange.upperBound)
            #expect(fields["limit"]?["default"]?.intValue == Configuration.defaultRowLimit)
            #expect(tool.description?.contains("\(Configuration.defaultRowLimit) ") == true)
        }
        #expect(properties(of: ToolCatalog.status).isEmpty)
        let window = properties(of: ToolCatalog.getItem)
        #expect(window["max_characters"]?["maximum"]?.intValue == Configuration.windowRange.upperBound)
        #expect(window["max_characters"]?["default"]?.intValue == Configuration.defaultWindow)
    }
}
