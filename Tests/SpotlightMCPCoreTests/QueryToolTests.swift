import Foundation
import Testing

@testable import SpotlightMCPCore

@Suite("Tools")
struct QueryToolTests {

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    static let folders = ["/Users/user/Desktop", "/Users/user/Documents", "/Users/user/Downloads"]
    static let chosen = ChosenFolders(paths: folders, canWrite: false)
    static let predicate = #"kMDItemFSName == "invented*""#

    static func call(
        _ arguments: [String: Value], tool: String = ToolCatalog.queryName,
        store: any SpotlightStore, folders: ChosenFolders = chosen
    ) async -> ToolOutput {
        let tools = SpotlightTools(store: store, folders: folders, calendar: calendar)
        return await tools.handle(ToolCall(name: tool, arguments: arguments))
    }

    @Test("A match is its path, then each attribute asked for with Spotlight's own name")
    func matchRow() async {
        let store = FakeStore(count: 1)
        let result = await Self.call(["predicate": .string(Self.predicate)], store: store)
        #expect(!result.isError)
        let row = FakeStore.row(0, pathWidth: 60)
        #expect(
            result.text.contains(
                "  \(row.path)\n      kMDItemFSSize = 1234567\n      kMDItemKind = Plain Text"))
        #expect(result.text.hasPrefix("Spotlight: resultCount 1\n"))
    }

    @Test("Everything the caller chose reaches the query Spotlight is asked")
    func argumentsReachTheQuery() async throws {
        let store = FakeStore(count: 1)
        _ = await Self.call(
            [
                "predicate": .string(Self.predicate),
                "searchScopes": ["/Users/user/Documents/project"],
                "sortDescriptors": [
                    .object(["key": "kMDItemFSSize", "ascending": false]),
                    .object(["key": "kMDItemFSName"]),
                ],
                "attributes": ["kMDItemKind", "kMDItemFSName"],
                "timeout_seconds": 7, "limit": 5, "offset": 2,
            ], store: store)
        let request = try #require(store.lastResults)
        #expect(request.scope.predicate == Self.predicate)
        #expect(request.scope.searchScopes == ["/Users/user/Documents/project"])
        #expect(request.scope.deadline == 7)
        #expect(
            request.sortDescriptors == [
                SortKey(key: "kMDItemFSSize", ascending: false),
                SortKey(key: "kMDItemFSName", ascending: true),
            ])
        #expect(request.attributes == ["kMDItemKind", "kMDItemFSName"])
        #expect(request.limit == 5 && request.offset == 2)
    }

    @Test("With no searchScopes, or an empty list, every chosen folder is searched and the list is never empty")
    func defaultScopesAreTheChosenFolders() async throws {
        for scopes: Value? in [nil, .array([])] {
            let store = FakeStore(count: 1)
            var arguments: [String: Value] = ["predicate": .string(Self.predicate)]
            arguments["searchScopes"] = scopes
            _ = await Self.call(arguments, store: store)
            #expect(try #require(store.lastResults).scope.searchScopes == Self.folders)
        }
    }

    @Test("Without an attributes list the default attributes are returned; an empty list returns paths only")
    func attributeDefaults() async throws {
        let store = FakeStore(count: 1)
        _ = await Self.call(["predicate": .string(Self.predicate)], store: store)
        #expect(try #require(store.lastResults).attributes == Configuration.defaultAttributes)
        _ = await Self.call(["predicate": .string(Self.predicate), "attributes": []], store: store)
        #expect(try #require(store.lastResults).attributes == [])
    }

    @Test("A search scope macOS refuses is an error naming it, and Spotlight is never asked", arguments: [
        "/Users/user/Library", "/", "/Users/user/Documents/../Library", "kMDQueryScopeComputer",
        "NSMetadataQueryLocalComputerScope", "~",
    ])
    func scopeOutsideIsRefused(scope: String) async {
        let store = FakeStore(count: 1)
        let result = await Self.call(
            ["predicate": .string(Self.predicate), "searchScopes": [.string(scope)]], store: store)
        #expect(result.isError)
        #expect(!store.anythingAsked)
    }

    @Test("A scope outside the chosen folders names them and the tool that lets the person choose")
    func outsideScopeNamesTheFolders() async {
        let result = await Self.call(
            ["predicate": .string(Self.predicate), "searchScopes": ["/Users/user/Library"]], store: FakeStore(count: 1))
        #expect(result.text.contains("outside the folders the person chose"))
        #expect(result.text.contains(Self.folders.joined(separator: ", ")))
        #expect(result.text.contains("spotlight_choose_folder"))
    }

    @Test("One scope macOS refuses refuses the whole call, even beside an allowed one")
    func mixedScopesAreRefused() async {
        let store = FakeStore(count: 1)
        let result = await Self.call(
            [
                "predicate": .string(Self.predicate),
                "searchScopes": ["/Users/user/Documents", "/Users/user/Library"],
            ], store: store)
        #expect(result.isError)
        #expect(result.text.contains("outside the folders"))
        #expect(!store.anythingAsked)
    }

    @Test("A chosen folder macOS refuses is left out of the search and named with where to look")
    func refusedDefaultFolderIsReported() async throws {
        let store = FakeStore(count: 1)
        store.folderStates["/Users/user/Desktop"] = .macOSRefused
        store.folderStates["/Users/user/Downloads"] = .missing
        let result = await Self.call(["predicate": .string(Self.predicate)], store: store)
        #expect(!result.isError)
        #expect(try #require(store.lastResults).scope.searchScopes == ["/Users/user/Documents"])
        #expect(result.text.contains("searched: /Users/user/Documents\n"))
        #expect(result.text.contains("Not searched: macOS refused access to '/Users/user/Desktop' although the person chose its folder."))
        #expect(result.text.contains("Privacy & Security → Files & Folders"))
        #expect(result.text.contains("/Users/user/Downloads does not exist."))
    }

    @Test("When no folder is open nothing is searched and every reason is given")
    func nothingToSearch() async {
        let store = FakeStore(count: 1)
        for path in Self.folders { store.folderStates[path] = .macOSRefused }
        store.folderStates["/Users/user/Downloads"] = .modeRefused
        let result = await Self.call(["predicate": .string(Self.predicate)], store: store)
        #expect(result.isError)
        #expect(!store.anythingAsked)
        #expect(result.text.contains("No folder could be searched"))
        #expect(result.text.contains("macOS refused access to '/Users/user/Documents'"))
        #expect(result.text.contains("/Users/user/Downloads: its own permissions do not let this account read it."))
    }

    @Test("An empty result names the searched folders and says what its emptiness does not prove")
    func emptyResultCaveat() async {
        let result = await Self.call(["predicate": .string(Self.predicate)], store: FakeStore(count: 0))
        #expect(result.text.contains("searched: /Users/user/Desktop, /Users/user/Documents, /Users/user/Downloads"))
        #expect(result.text.contains("(no matches)"))
        #expect(result.text.contains("does not prove that no such file exists"))
        #expect(result.text.contains("no error for a folder macOS refuses"))
        #expect(result.text.contains("spotlight_choose_folder lets the person choose another"))
    }

    @Test("With no folder chosen every search says so instead of coming back empty, and Spotlight is never asked")
    func noFolderChosen() async {
        let none = ChosenFolders(paths: [], canWrite: false)
        for (tool, argument) in [
            (ToolCatalog.queryName, "attributes"), (ToolCatalog.valueListsName, "valueListAttributes"),
            (ToolCatalog.groupsName, "groupingAttributes"),
        ] {
            let store = FakeStore(count: 0)
            let result = await Self.call(
                ["predicate": .string(Self.predicate), argument: ["kMDItemKind"]], tool: tool, store: store, folders: none)
            #expect(result.failure == "ToolError.noFolderChosen", "\(tool)")
            #expect(result.text.contains("No folder is chosen for this server yet"))
            #expect(result.text.contains("spotlight_choose_folder"))
            #expect(!result.text.contains("(no "))
            #expect(!store.anythingAsked)
        }
    }

    @Test("A folder the sandbox leaves open is still refused when the person did not choose it")
    func openButNotChosen() async {
        let store = FakeStore(count: 1)
        store.folderStates["/Applications"] = .reachable
        let result = await Self.call(
            ["predicate": .string(Self.predicate), "searchScopes": ["/Applications"]], store: store)
        #expect(result.failure == "ToolError.macOSRefused")
        #expect(!store.anythingAsked)
    }

    @Test("A call touches the files it returned, and the folders when it returns none")
    func objects() async {
        let query = await Self.call(["predicate": .string(Self.predicate)], store: FakeStore(count: 2))
        #expect(query.objects.map(\.name) == [FakeStore.name(0), FakeStore.name(1)])
        #expect(query.objects.first?.identifier == FakeStore.row(0, pathWidth: 60).path)
        let summary = await Self.call(
            ["predicate": .string(Self.predicate), "valueListAttributes": ["kMDItemKind"]],
            tool: ToolCatalog.valueListsName, store: FakeStore(count: 1))
        #expect(summary.objects.map(\.name) == ["Desktop", "Documents", "Downloads"])
    }

    @Test("A malformed predicate is an error naming the form, and Spotlight is never asked", arguments: [
        "", "   ", "kMDItemFSName ==", "foo bar", "(((", #"kMDItemFSName == "a" &&"#,
        "kMDItemFSSize InRange(1,2)", "%@ %K", "\u{0}", ")", "&&",
    ])
    func malformedPredicate(predicate: String) async {
        let store = FakeStore(count: 1)
        let result = await Self.call(["predicate": .string(predicate)], store: store)
        #expect(result.isError)
        #expect(!store.anythingAsked)
        #expect(result.text.contains("not valid") || result.text.contains("required"))
    }

    @Test("A predicate is required, and must be text")
    func predicateRequired() async {
        let missing = await Self.call([:], store: FakeStore(count: 1))
        #expect(missing.isError && missing.text.contains("'predicate'"))
        let wrong = await Self.call(["predicate": 5], store: FakeStore(count: 1))
        #expect(wrong.isError && wrong.text.contains("text was expected"))
    }

    @Test("An attribute Spotlight's schema lacks is refused wherever it is named")
    func unknownAttributes() async {
        let store = FakeStore(count: 1)
        store.unknownAttributes = ["nonsense"]
        for (argument, value): (String, Value) in [
            ("attributes", ["nonsense"]), ("sortDescriptors", [.object(["key": "nonsense"])]),
        ] {
            let result = await Self.call(
                ["predicate": .string(Self.predicate), argument: value], store: store)
            #expect(result.isError && result.text.contains("'nonsense'"), "\(argument)")
        }
        #expect(!store.anythingAsked)
    }

    @Test("Malformed sortDescriptors and lists are refused with the form expected")
    func malformedLists() async {
        let store = FakeStore(count: 1)
        let cases: [(String, Value)] = [
            ("sortDescriptors", "kMDItemFSName"), ("sortDescriptors", ["kMDItemFSName"]),
            ("sortDescriptors", [.object(["ascending": true])]),
            ("sortDescriptors", [.object(["key": "x", "ascending": "yes"])]),
            ("sortDescriptors", [.object(["key": "x", "direction": "up"])]),
            ("attributes", "kMDItemKind"), ("attributes", [5]), ("attributes", [""]),
            ("searchScopes", "/Users/user/Documents"),
        ]
        for (argument, value) in cases {
            let result = await Self.call(
                ["predicate": .string(Self.predicate), argument: value], store: store)
            #expect(result.isError && result.text.contains("'\(argument)'"), "\(argument)")
        }
        #expect(!store.anythingAsked)
    }

    @Test("A list longer than its maximum is refused before Spotlight is asked", arguments: [
        ("searchScopes", Configuration.maximumSearchScopes),
        ("attributes", Configuration.maximumAttributes),
        ("sortDescriptors", Configuration.maximumSortDescriptors),
    ])
    func listsOverTheirMaximum(argument: String, maximum: Int) async {
        let store = FakeStore(count: 1)
        let entries: [Value] =
            argument == "sortDescriptors"
            ? (0...maximum).map { .object(["key": .string("kMDItem\($0)")]) }
            : (0...maximum).map { .string("/Users/user/Documents/n\($0)") }
        let result = await Self.call(
            ["predicate": .string(Self.predicate), argument: .array(entries)], store: store)
        #expect(result.isError && result.text.contains("at most \(maximum)"), "\(argument)")
        #expect(!store.anythingAsked)
    }

    @Test("The searched line names a few folders and counts the rest")
    func scopeLineIsBounded() async {
        let few = Configuration.fewNames
        let scopes = (0..<(few + 3)).map { "/Users/user/Documents/folder\($0)" }
        let result = await Self.call(
            ["predicate": .string(Self.predicate), "searchScopes": .array(scopes.map { .string($0) })],
            store: FakeStore(count: 1))
        let named = scopes.prefix(few).joined(separator: ", ")
        #expect(result.text.contains("searched: \(named) and 3 more\n"))
        #expect(!result.text.contains(scopes[few]))
    }

    @Test("A store failure is an error that says Spotlight failed")
    func storeFailureIsAnError() async {
        let store = FakeStore(count: 1)
        store.failure = .storeFailure("Spotlight did not start the query")
        let result = await Self.call(["predicate": .string(Self.predicate)], store: store)
        #expect(result.isError)
        #expect(result.text == ToolError.storeFailure("Spotlight did not start the query").message)
    }

    @Test("Value lists reach the store with their attributes and come back as attribute, value and count")
    func valueLists() async throws {
        let store = FakeStore(count: 3)
        store.tuples = [
            ValueTuple(attribute: "kMDItemContentType", value: .text("public.plain-text"), count: 2),
            ValueTuple(attribute: "kMDItemContentType", value: .text("public.swift-source"), count: 1),
        ]
        let result = await Self.call(
            ["predicate": .string(Self.predicate), "valueListAttributes": ["kMDItemContentType"]],
            tool: ToolCatalog.valueListsName, store: store)
        #expect(!result.isError)
        #expect(try #require(store.lastValueLists).valueListAttributes == ["kMDItemContentType"])
        #expect(result.text.contains("Spotlight value lists over 3 results"))
        #expect(result.text.contains("  kMDItemContentType = public.plain-text (count 2)"))
        #expect(result.text.contains("  kMDItemContentType = public.swift-source (count 1)"))
    }

    @Test("Value lists and groups need their attributes, at most the allowed number", arguments: [
        (ToolCatalog.valueListsName, "valueListAttributes", Configuration.maximumValueListAttributes),
        (ToolCatalog.groupsName, "groupingAttributes", Configuration.maximumGroupingAttributes),
    ])
    func attributeLists(tool: String, argument: String, maximum: Int) async {
        let store = FakeStore(count: 1)
        let missing = await Self.call(["predicate": .string(Self.predicate)], tool: tool, store: store)
        #expect(missing.isError && missing.text.contains("'\(argument)'"))
        let empty = await Self.call(
            ["predicate": .string(Self.predicate), argument: []], tool: tool, store: store)
        #expect(empty.isError && empty.text.contains("at least one"))
        let tooMany = await Self.call(
            ["predicate": .string(Self.predicate), argument: .array((0...maximum).map { .string("a\($0)") })],
            tool: tool, store: store)
        #expect(tooMany.isError && tooMany.text.contains("at most \(maximum)"))
        #expect(!store.anythingAsked)
    }

    @Test("Groups come back depth first with their resultCount and subgroup count, indented by level")
    func groups() async throws {
        let store = FakeStore(count: 3)
        store.groupRows = [
            GroupRow(depth: 0, attribute: "kMDItemContentType", value: .text("public.plain-text"), resultCount: 2, subgroupCount: 1),
            GroupRow(depth: 1, attribute: "kMDItemFSSize", value: .number("48"), resultCount: 2, subgroupCount: 0),
        ]
        let result = await Self.call(
            [
                "predicate": .string(Self.predicate),
                "groupingAttributes": ["kMDItemContentType", "kMDItemFSSize"],
            ], tool: ToolCatalog.groupsName, store: store)
        #expect(!result.isError)
        #expect(try #require(store.lastGroups).groupingAttributes == ["kMDItemContentType", "kMDItemFSSize"])
        #expect(result.text.contains("\n  kMDItemContentType = public.plain-text (resultCount 2, subgroups 1)\n"))
        #expect(result.text.contains("\n    kMDItemFSSize = 48 (resultCount 2, subgroups 0)"))
    }

    @Test("Value lists and groups refuse a scope macOS refuses")
    func summariesAreScoped() async {
        for (tool, argument) in [
            (ToolCatalog.valueListsName, "valueListAttributes"),
            (ToolCatalog.groupsName, "groupingAttributes"),
        ] {
            let store = FakeStore(count: 1)
            let result = await Self.call(
                [
                    "predicate": .string(Self.predicate), argument: ["kMDItemKind"],
                    "searchScopes": ["/Users/user/Library"],
                ], tool: tool, store: store)
            #expect(result.isError && result.text.contains("outside the folders"))
            #expect(!store.anythingAsked)
        }
    }

    @Test("An item is read inside the folders only, and its values come back one line each")
    func getItem() async throws {
        let store = FakeStore()
        store.itemRecord = ItemRecord(
            path: "/Users/user/Documents/a.txt",
            values: [
                AttributeValue(name: "kMDItemFSName", value: .text("a.txt")),
                AttributeValue(name: "kMDItemFSSize", value: .number("48")),
            ])
        let result = await Self.call(
            ["path": "/Users/user/Documents/a.txt"], tool: ToolCatalog.getItemName, store: store)
        #expect(!result.isError)
        #expect(result.text == "/Users/user/Documents/a.txt\n\n  kMDItemFSName = a.txt\n  kMDItemFSSize = 48")

        let outside = FakeStore()
        let refused = await Self.call(
            ["path": "/Users/user/Library/a.txt"], tool: ToolCatalog.getItemName, store: outside)
        #expect(refused.isError && refused.text.contains("outside the folders"))
        #expect(outside.lastItemPath == nil)
    }

    @Test("An item that is missing, refused by macOS or refused by its mode says which, with the file named")
    func getItemRefusals() async {
        let cases: [(FolderState, String)] = [
            (.missing, "Nothing exists at"), (.macOSRefused, "although the person chose its folder"),
            (.modeRefused, "own permissions"),
        ]
        for (state, text) in cases {
            let store = FakeStore()
            store.folderStates["/Users/user/Documents/a.txt"] = state
            let result = await Self.call(["path": "/Users/user/Documents/a.txt"], tool: ToolCatalog.getItemName, store: store)
            #expect(result.isError && result.text.contains(text), "\(state)")
            #expect(result.objects == [TouchedObject(name: "a.txt", identifier: "/Users/user/Documents/a.txt")])
            #expect(store.lastItemPath == nil)
        }
    }

    @Test("An item Spotlight has nothing on is an error, and a missing path is refused")
    func getItemWithoutMetadata() async {
        let result = await Self.call(
            ["path": "/Users/user/Documents/none.txt"], tool: ToolCatalog.getItemName,
            store: FakeStore())
        #expect(result.isError && result.text.contains("holds no metadata"))
        let missing = await Self.call([:], tool: ToolCatalog.getItemName, store: FakeStore())
        #expect(missing.isError && missing.text.contains("'path'"))
    }

    @Test("The schema is listed with display names and descriptions, and an unknown content type is said")
    func listAttributes() async {
        let store = FakeStore()
        store.schemaOutcome = SchemaOutcome(attributes: [
            AttributeInfo(name: "kMDItemFSSize", displayName: "File size", displayDescription: "Logical size of the file on disk in bytes", isMultiValued: false),
            AttributeInfo(name: "kMDItemAuthors", displayName: "Authors", displayDescription: nil, isMultiValued: true),
        ])
        let result = await Self.call([:], tool: ToolCatalog.listAttributesName, store: store)
        #expect(result.text.contains("  kMDItemFSSize — File size\n      Logical size of the file on disk in bytes"))
        #expect(result.text.contains("  kMDItemAuthors — Authors, multi-valued"))

        store.schemaOutcome = SchemaOutcome(attributes: [], contentTypeKnown: false)
        let unknown = await Self.call(
            ["contentType": "x.invented"], tool: ToolCatalog.listAttributesName, store: store)
        #expect(unknown.text.contains("does not know the content type 'x.invented'"))
    }

    @Test("Status names the chosen folders, opens nothing and asks Spotlight nothing")
    func status() async {
        let store = FakeStore()
        let result = await Self.call([:], tool: ToolCatalog.statusName, store: store)
        #expect(!result.isError)
        #expect(result.text.contains("can read the folders the person chose: " + Self.folders.joined(separator: ", ")))
        #expect(result.text.contains("spotlight_choose_folder"))
        #expect(result.objects.isEmpty)
        #expect(!store.anythingAsked)
    }

    @Test("Status takes no argument")
    func statusTakesNone() async {
        let result = await Self.call(["limit": 5], tool: ToolCatalog.statusName, store: FakeStore())
        #expect(result.isError && result.text.contains("this tool takes no arguments"))
    }
}
