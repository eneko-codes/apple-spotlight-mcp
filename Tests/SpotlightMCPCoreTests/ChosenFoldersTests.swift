import Foundation
import Testing

@testable import SpotlightMCPCore

@Suite("Folders the person chooses, and none that the code names")
struct ChosenFoldersTests {

    private struct Echo: ToolHandler {
        func handle(_ call: ToolCall) async -> ToolOutput { ToolOutput(text: "passed on \(call.name)", objects: []) }
    }

    private static let root = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func choosing(
        _ folders: ChosenFolders = ChosenFolders(paths: [], canWrite: true), limit: Duration = .seconds(30),
        ask: @escaping @Sendable (URL?) async -> ChosenFolders.Answer
    ) -> FolderChoosing {
        FolderChoosing(Echo(), server: "invented-mcp", folders: folders, limit: limit, ask: ask)
    }

    @Test("A path is inside a chosen folder by whole components")
    func containment() {
        let folders = ChosenFolders(paths: ["/Users/user/Work"], canWrite: true)
        #expect(folders.contains("/Users/user/Work"))
        #expect(folders.contains("/Users/user/Work/a/b.txt"))
        #expect(!folders.contains("/Users/user/Workshop/a.txt"))
        #expect(!folders.contains("/Users/user"))
        #expect(ChosenFolders(paths: ["/"], canWrite: false).contains("/a"))
    }

    @Test("The folder chosen last is the one files are saved in")
    func destination() {
        #expect(ChosenFolders(paths: [], canWrite: true).destination == nil)
        #expect(ChosenFolders(paths: ["/a", "/b"], canWrite: true).destination?.path == "/b")
    }

    @Test("Choosing a folder keeps the others, one that cannot be reached now included")
    func keepsUnreachable() {
        let unreachable = ChosenFolders.Choice(path: nil, bookmark: Data([1]))
        let other = ChosenFolders.Choice(path: "/b", bookmark: Data([2]))
        let renewed = ChosenFolders.Choice(path: "/a", bookmark: Data([4]))
        let before = [unreachable, ChosenFolders.Choice(path: "/a", bookmark: Data([3])), other]
        #expect(ChosenFolders.adding(renewed, to: before) == [unreachable, other, renewed])
    }

    @Test("Only the choosing tool opens the panel; every other call goes on to its tool")
    func passesOn() async {
        let handler = choosing { _ in .cancelled }
        #expect(await handler.handle(ToolCall(name: "invented_status")).text == "passed on invented_status")
        #expect(await handler.handle(ToolCall(name: "invented_choose_folder")).failure == "cancelled")
    }

    @Test("The panel opens at the folder that holds the given file")
    func startingFolder() async throws {
        let folder = URL.temporaryDirectory.appending(path: "chosen-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(FolderChoosing.folder(holding: folder.path).path == folder.path)
        #expect(FolderChoosing.folder(holding: folder.path + "/absent.txt").path == folder.path)
        let handler = choosing { start in .chosen([start?.path ?? "none"]) }
        let output = await handler.handle(
            ToolCall(name: "invented_choose_folder", arguments: ["path": .string(folder.path + "/absent.txt")]))
        #expect(output.objects.map(\.identifier) == [folder.path])
    }

    @Test("A relative path, a path of another type and an unlisted argument are refused before the panel opens")
    func badArguments() async {
        let handler = choosing { _ in .chosen(["/never"]) }
        for arguments: [String: Value] in [["path": "relative"], ["path": 3], ["folder": "/a"]] {
            let output = await handler.handle(ToolCall(name: "invented_choose_folder", arguments: arguments))
            #expect(output.isError)
            #expect(!output.text.contains("/never"))
        }
    }

    @Test("A panel nobody answers ends the call and says that the answer still counts")
    func unanswered() async {
        let handler = choosing(limit: .milliseconds(20)) { _ in
            try? await Task.sleep(for: .seconds(3600))
            return .cancelled
        }
        let output = await handler.handle(ToolCall(name: "invented_choose_folder"))
        #expect(output.failure == "timedOut")
        #expect(output.text.contains("still open"))
    }

    @Test("A client that leaves is noticed, so its server does not stay behind with an open panel")
    func departure() throws {
        let pipe = Pipe()
        let reading = pipe.fileHandleForReading.fileDescriptor
        #expect(!ChosenFolders.isClosed(reading))
        try pipe.fileHandleForWriting.write(contentsOf: Data("unread".utf8))
        #expect(!ChosenFolders.isClosed(reading))
        try pipe.fileHandleForWriting.close()
        #expect(ChosenFolders.isClosed(reading))
    }

    @Test("A refusal names the tool that lets the person choose, and a chosen folder is not asked for again")
    func refusals() {
        let none = ChosenFolders(paths: [], canWrite: true)
        #expect(none.refusal(path: "/a/b", prefix: "invented").contains("invented_choose_folder"))
        #expect(none.summary.contains("No folder is chosen yet"))
        let some = ChosenFolders(paths: ["/a"], canWrite: false)
        #expect(!some.refusal(path: "/a/b", prefix: "invented").contains("invented_choose_folder"))
        #expect(some.summary.contains("can read the folders the person chose: /a"))
        #expect(ChosenFolders.noneChosen(prefix: "invented").contains("invented_choose_folder"))
    }

    @Test("The entitlements open no folder of the person's: the panel does")
    func entitlementsNameNoFolder() throws {
        let data = try Data(contentsOf: Self.root.appending(path: "Resources/entitlements.plist"))
        let granted = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(granted["com.apple.security.files.bookmarks.app-scope"] as? Bool == true)
        #expect(granted.keys.contains { $0.hasPrefix("com.apple.security.files.user-selected.") })
        let standard = granted.keys.filter {
            $0.hasPrefix("com.apple.security.files.downloads.") || $0.hasPrefix("com.apple.security.assets.")
        }
        #expect(standard.isEmpty, "Remove these and let the person choose the folder: \(standard)")
        let named = granted.filter { $0.key.contains("temporary-exception.files.") }
            .flatMap { $0.value as? [String] ?? [] }.filter { !$0.hasPrefix("/Library/") }
        #expect(named.isEmpty, "Remove these and let the person choose the folder: \(named)")
    }

    @Test("No source names a folder of the person's")
    func sourcesNameNoFolder() throws {
        let sources = FileManager.default.enumerator(at: Self.root.appending(path: "Sources"), includingPropertiesForKeys: nil)
        let named = /["\/](Desktop|Documents|Downloads|Code)["\/]|~\/(Desktop|Documents|Downloads|Code|Music|Movies|Pictures)\b|(desktop|document|downloads)Directory\b/
        for case let file as URL in sources ?? .init() where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for line in text.components(separatedBy: "\n") where line.contains(named) {
                Issue.record("\(file.lastPathComponent): use ChosenFolders instead of a fixed folder: \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
    }
}
