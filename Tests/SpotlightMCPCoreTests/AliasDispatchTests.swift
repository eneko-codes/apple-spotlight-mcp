import Foundation
import Testing

@testable import SpotlightMCPCore

@Suite("Finder aliases through a tool call")
struct AliasDispatchTests {

    private let folder: URL
    private let originals: URL
    private let item: URL
    private let itemAlias: URL
    private let folderAlias: URL

    init() throws {
        let temporary = FileManager.default.temporaryDirectory.appending(path: "spotlight-alias-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary.appending(path: "originals"), withIntermediateDirectories: true)
        folder = temporary.resolvingSymlinksInPath()
        originals = folder.appending(path: "originals", directoryHint: .notDirectory)
        item = folder.appending(path: "originals/invented.txt")
        itemAlias = folder.appending(path: "shortcut.txt")
        folderAlias = folder.appending(path: "folder shortcut", directoryHint: .notDirectory)
        try Data("x".utf8).write(to: item)
        try Self.makeAlias(itemAlias, of: item)
        try Self.makeAlias(folderAlias, of: originals)
    }

    private var chosen: ChosenFolders { ChosenFolders(paths: [folder.path], canWrite: false) }

    private static func makeAlias(_ alias: URL, of original: URL) throws {
        try URL.writeBookmarkData(try original.bookmarkData(options: .suitableForBookmarkFile), to: alias)
    }

    private func store(rows: [String] = []) -> FakeStore {
        let store = FakeStore()
        store.rows = rows.map { ResultRow(path: $0, values: []) }
        store.resultCount = rows.count
        for path in [folder.path, originals.path, itemAlias.path, item.path] { store.folderStates[path] = .reachable }
        return store
    }

    private func query(_ scope: URL, store: FakeStore) async -> ToolOutput {
        await QueryToolTests.call(
            ["predicate": .string(QueryToolTests.predicate), "searchScopes": [.string(scope.path)]], store: store, folders: chosen)
    }

    @Test("A folder alias in searchScopes is searched as its original, and the result says so")
    func scopeFollowed() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = store()
        let output = await query(folderAlias, store: store)
        #expect(!output.isError)
        #expect(output.text.contains("is a Finder alias of"))
        #expect(store.lastResults?.scope.searchScopes == [originals.path])
    }

    @Test("A scope whose original is gone fails with the reason, and Spotlight is not asked")
    func scopeGone() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.removeItem(at: originals)
        let store = store()
        let output = await query(folderAlias, store: store)
        #expect(output.isError)
        #expect(output.text.contains("is a Finder alias whose original cannot be found"))
        #expect(!store.anythingAsked)
    }

    @Test("A readable original outside the chosen folders is never named, as a scope or in a row")
    func outsideTheChosenFolders() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let outward = folder.appending(path: "outward")
        try Self.makeAlias(outward, of: URL(filePath: "/System/Library"))
        let scoped = await query(outward, store: store())
        #expect(scoped.isError && scoped.text.contains("spotlight_choose_folder"))
        #expect(!scoped.text.contains("/System/Library"))
        let listed = await query(folder, store: store(rows: [outward.path]))
        #expect(listed.text.contains("aliasProblem = originalNotReadable"))
        #expect(!listed.text.contains("/System/Library"))
    }

    @Test("A matched alias names its original, and no other row gains a line")
    func rows() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let output = await query(folder, store: store(rows: [itemAlias.path, item.path]))
        #expect(output.text.components(separatedBy: "aliasOf = ").count == 2)
        #expect(output.text.contains("\(itemAlias.path)\n      aliasOf = "))
    }

    @Test("get_item describes the alias itself and says what it is an alias of, or why it cannot")
    func item() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = store()
        store.itemRecord = ItemRecord(path: itemAlias.path, values: [])
        let found = await QueryToolTests.call(
            ["path": .string(itemAlias.path)], tool: ToolCatalog.getItemName, store: store, folders: chosen)
        #expect(store.lastItemPath == itemAlias.path)
        #expect(found.text.contains("aliasOf = "))
        try FileManager.default.removeItem(at: item)
        let gone = await QueryToolTests.call(
            ["path": .string(itemAlias.path)], tool: ToolCatalog.getItemName, store: store, folders: chosen)
        #expect(gone.text.contains("aliasProblem = originalNotFound"))
    }

    @Test("The notice about an alias counts towards the size of a result")
    func noticeCounted() async {
        defer { try? FileManager.default.removeItem(at: folder) }
        var rows = (0..<100).map { "\(originals.path)/\(String(repeating: "r", count: 200))-\($0)" }
        let short = await query(originals, store: store(rows: rows))
        rows[0] += String(repeating: "r", count: ToolStandard.longestResult - short.text.utf16.count - 10)
        let plain = await query(originals, store: store(rows: rows))
        #expect(plain.text.utf16.count == ToolStandard.longestResult - 10)
        let aliased = await query(folderAlias, store: store(rows: rows))
        #expect(aliased.text.contains("is a Finder alias of"))
        #expect(aliased.text.utf16.count <= ToolStandard.longestResult)
    }
}
