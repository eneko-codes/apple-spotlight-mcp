import Foundation
import Testing

@testable import SpotlightMCPCore

/// What each tool returns and refuses, driven through the tool layer against invented
/// stores. Every path, name and size in here is invented.
@Suite("Tools")
struct SearchToolTests {

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    private static let roots = ["/Users/user/Documents", "/Users/user/Code"]

    private static func call(
        _ arguments: [String: Value], tool: String = ToolCatalog.searchName,
        store: any SpotlightStore, roots: [String] = roots
    ) async -> ToolOutput {
        var configuration = Configuration()
        configuration.readRoots = roots
        let tools = SpotlightTools(store: store, configuration: configuration, calendar: calendar)
        return await tools.handle(ToolCall(name: tool, arguments: arguments))
    }

    // MARK: spotlight_search

    @Test("A match is one row: its path, then its size, modification time and kind")
    func matchRow() async {
        let store = ListingStore(count: 1)
        let result = await Self.call(["name_contains": "invented"], store: store)
        #expect(!result.isError)
        let hit = ListingStore.hit(0, pathWidth: 60)
        #expect(
            result.text.contains(
                "  \(hit.path)\n      1.2 MB · 2023-11-14 17:13 · Plain Text"))
        #expect(result.text.hasPrefix("Spotlight: 1 match\n"))
    }

    @Test("Every filter reaches the query Spotlight is asked")
    func filtersReachTheQuery() async throws {
        let store = ListingStore(count: 1)
        _ = await Self.call(
            [
                "name_contains": "report", "text_contains": "invoice", "kind": "PDF",
                "content_type": "com.adobe.pdf", "tag": "Red", "min_size": 10, "max_size": 20,
            ], store: store)
        let query = try #require(store.lastQuery)
        #expect(query.nameContains == "report")
        #expect(query.textContains == "invoice")
        #expect(query.kind == "PDF")
        #expect(query.contentType == "com.adobe.pdf")
        #expect(query.tag == "Red")
        #expect(query.minimumSizeBytes == 10 && query.maximumSizeBytes == 20)
        #expect(query.scopes == Self.roots)
    }

    @Test("A call with no filter is refused, and Spotlight is never asked")
    func noFilterIsRefused() async {
        let store = ListingStore(count: 3)
        for arguments: [String: Value] in [[:], ["limit": 5, "sort": "name"], ["name_contains": "  "]] {
            let result = await Self.call(arguments, store: store)
            #expect(result.isError)
            #expect(result.text == ToolError.emptySearch.message)
        }
        #expect(store.lastQuery == nil)
    }

    @Test("A folder alone is a filter: the search runs over that folder only")
    func folderAloneIsAFilter() async throws {
        let store = ListingStore(count: 2)
        let result = await Self.call(["folder": "/Users/user/Code/project"], store: store)
        #expect(!result.isError)
        let query = try #require(store.lastQuery)
        #expect(query.scopes == ["/Users/user/Code/project"])
        #expect(query.isEmpty)
        #expect(result.text.contains("scope: /Users/user/Code/project\n"))
    }

    @Test("A folder outside the configured scope is refused, and Spotlight is never asked")
    func folderOutsideScopeIsRefused() async {
        let store = ListingStore(count: 1)
        let result = await Self.call(
            ["name_contains": "x", "folder": "/Users/user/Library"], store: store)
        #expect(result.isError)
        #expect(
            result.text
                == ToolError.pathOutOfScope(
                    requested: "/Users/user/Library", resolved: "/Users/user/Library",
                    readRoots: Self.roots
                ).message)
        #expect(store.lastQuery == nil)
    }

    @Test("A relative folder is refused under the folder argument's own name")
    func relativeFolderIsRefused() async {
        let result = await Self.call(["name_contains": "x", "folder": "Code"], store: ListingStore(count: 1))
        #expect(result.isError)
        #expect(result.text.hasPrefix("Argument 'folder' is not valid: 'Code' is not absolute."))
    }

    @Test("With no folder configured, a search is refused")
    func noRootsRefusesSearch() async {
        let store = ListingStore(count: 1)
        let result = await Self.call(["name_contains": "x"], store: store, roots: [])
        #expect(result.text == ToolError.noReadRootsConfigured.message)
        #expect(store.lastQuery == nil)
    }

    @Test("The scope line names a few folders and counts the rest")
    func scopeLineIsBounded() async {
        let few = Configuration.fewNames
        let roots = (0..<(few + 3)).map { "/Users/user/folder\($0)" }
        let result = await Self.call(["name_contains": "x"], store: ListingStore(count: 1), roots: roots)
        let named = roots.prefix(few).joined(separator: ", ")
        #expect(result.text.contains("scope: \(named) and 3 more\n"))
        #expect(!result.text.contains(roots[few]))
    }

    @Test("A store failure is an error that says Spotlight failed")
    func storeFailureIsAnError() async {
        let result = await Self.call(["name_contains": "x"], store: FailingStore())
        #expect(result.isError)
        #expect(result.text == ToolError.storeFailure("Spotlight did not start the query").message)
    }

    // MARK: spotlight_status

    private static func status(
        _ arguments: [String: Value] = [:], store: StatusStore, roots: [String]
    ) async -> ToolOutput {
        await call(arguments, tool: ToolCatalog.statusName, store: store, roots: roots)
    }

    @Test("Status gives every folder its own permission and Spotlight state")
    func statusRowPerFolder() async {
        let store = StatusStore(indexStates: ["/Users/user/Archive": .empty])
        let result = await Self.status(
            store: store, roots: ["/Users/user/Documents", "/Users/user/Archive"])
        #expect(!result.isError)
        #expect(result.text.hasPrefix("Spotlight scope: 2 read root(s).\n"))
        #expect(result.text.contains("\n  /Users/user/Documents — reachable, spotlight responding\n"))
        #expect(result.text.contains("\n  /Users/user/Archive — reachable, spotlight empty"))
        #expect(result.text.contains("for /Users/user/Archive. That can mean"))
        #expect(store.asked == ["/Users/user/Archive", "/Users/user/Documents"])
    }

    @Test("A folder macOS refuses is not asked about, and the remedy names it")
    func statusNotPermitted() async {
        let store = StatusStore(rootStates: ["/Users/user/Desktop": .notPermitted])
        let result = await Self.status(store: store, roots: ["/Users/user/Desktop"])
        #expect(result.text.contains("\n  /Users/user/Desktop — notPermitted, spotlight not asked"))
        #expect(result.text.contains("macOS refuses /Users/user/Desktop. That is a system permission"))
        #expect(result.text.contains("Privacy & Security → Files and Folders"))
        #expect(store.asked.isEmpty)
    }

    @Test("A missing folder is not asked about and gets no permission remedy")
    func statusMissing() async {
        let store = StatusStore(rootStates: ["/Users/user/Gone": .missing])
        let result = await Self.status(store: store, roots: ["/Users/user/Gone"])
        #expect(result.text.contains("\n  /Users/user/Gone — missing, spotlight not asked"))
        #expect(!result.text.contains("Privacy & Security"))
        #expect(!result.text.contains("canary"))
        #expect(store.asked.isEmpty)
    }

    @Test("A folder whose index check timed out gets the canary caveat, naming it")
    func statusTimedOut() async {
        let store = StatusStore(indexStates: ["/Volumes/Share": .timedOut])
        let result = await Self.status(store: store, roots: ["/Volumes/Share"])
        #expect(result.text.contains("\n  /Volumes/Share — reachable, spotlight timed out"))
        #expect(result.text.contains("for /Volumes/Share. That can mean"))
        #expect(result.text.contains("try the real search"))
    }

    @Test("A folder where Spotlight refused to start says searches there fail too")
    func statusFailed() async {
        let store = StatusStore(indexStates: ["/Users/user/Code": .failed])
        let result = await Self.status(store: store, roots: ["/Users/user/Code"])
        #expect(result.text.contains("\n  /Users/user/Code — reachable, spotlight failed"))
        #expect(result.text.contains("Spotlight refused to start a query for /Users/user/Code, so"))
        #expect(!result.text.contains("canary"))
    }

    @Test("Status with nothing configured says nothing is reachable, without asking Spotlight or hedging")
    func statusWithNoRoots() async {
        let store = StatusStore()
        let result = await Self.status(store: store, roots: [])
        #expect(!result.isError)
        #expect(result.text.hasPrefix("Spotlight scope: NOTHING configured"))
        #expect(result.text.contains("(none configured — nothing is reachable)"))
        #expect(!result.text.contains("canary"))
        #expect(store.asked.isEmpty)
    }

    @Test("A status call that runs out of time advises a smaller page, not a narrower search")
    func statusTimeoutAdvice() async {
        var configuration = Configuration()
        configuration.readRoots = ["/Users/user/Documents"]
        let tools = SpotlightTools(
            store: StatusStore(delay: .seconds(30)), configuration: configuration,
            calendar: Self.calendar, timeout: .milliseconds(50))
        let result = await tools.handle(ToolCall(name: ToolCatalog.statusName, arguments: [:]))
        #expect(result.isError)
        #expect(result.text.contains(SpotlightTools.timeoutAdvice(for: ToolCatalog.statusName)))
        #expect(!result.text.contains("Narrow the search"))
    }

    // MARK: Configuration

    @Test("The folder list drops empty values and unsubstituted placeholders, and stops at the next flag")
    func configurationParsing() {
        let configuration = Configuration.parse([
            "--read-roots", "/Users/user/Documents", " ", "${user_config.read_roots}",
            "/Users/user/Code", "--unknown", "/Users/user/Elsewhere",
        ])
        #expect(configuration.readRoots == ["/Users/user/Documents", "/Users/user/Code"])
        #expect(Configuration.parse(["--read-roots", "${user_config.read_roots}"]).readRoots.isEmpty)
    }
}

/// A store whose Spotlight never starts a query.
private struct FailingStore: SpotlightStore {
    func canonicalise(_ path: String) -> String { path }
    func probe(_ path: String) -> RootState { .reachable }
    func indexState(scope: String) async -> IndexState { .failed }
    func search(_ query: SpotlightQuery) async throws -> SearchPage {
        throw ToolError.storeFailure("Spotlight did not start the query")
    }
}

/// A store for status: each root's permission state and index state come from a map,
/// defaulting to reachable and responding, and every folder the index is asked about is
/// recorded.
final class StatusStore: SpotlightStore, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []
    let rootStates: [String: RootState]
    let indexStates: [String: IndexState]
    let delay: Duration?

    init(
        rootStates: [String: RootState] = [:], indexStates: [String: IndexState] = [:],
        delay: Duration? = nil
    ) {
        self.rootStates = rootStates
        self.indexStates = indexStates
        self.delay = delay
    }

    /// Sorted, because the folders are asked about side by side.
    var asked: [String] { lock.withLock { recorded.sorted() } }

    func canonicalise(_ path: String) -> String { path }
    func probe(_ path: String) -> RootState { rootStates[path] ?? .reachable }
    func indexState(scope: String) async -> IndexState {
        lock.withLock { recorded.append(scope) }
        if let delay { try? await Task.sleep(for: delay) }
        return indexStates[scope] ?? .responding
    }
    func search(_ query: SpotlightQuery) async throws -> SearchPage {
        throw ToolError.storeFailure("a status test reached search")
    }
}
