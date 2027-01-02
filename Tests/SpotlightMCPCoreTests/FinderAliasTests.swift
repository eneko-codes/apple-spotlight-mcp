import Foundation
import Testing

@testable import SpotlightMCPCore

struct FinderAliasTests {
    private let root: URL

    init() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("alias-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent("originals/folder"), withIntermediateDirectories: true)
        root = URL(
            fileURLWithPath: try #require(directory.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath),
            isDirectory: true)
        try Data("invented".utf8).write(to: url("originals/folder/note.txt"))
        try alias("note alias", of: "originals/folder/note.txt")
        try alias("folder alias", of: "originals/folder")
    }

    private func url(_ name: String) -> URL { root.appendingPathComponent(name) }

    private func alias(_ name: String, of original: String) throws {
        let data = try url(original).bookmarkData(options: .suitableForBookmarkFile)
        try URL.writeBookmarkData(data, to: url(name))
    }

    @Test func followsAnAliasAndSaysSo() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let trail = FinderAlias.Trail()
        let paths = try FinderAlias.$trail.withValue(trail) {
            [
                try FinderAlias.following(url("note alias").path),
                try FinderAlias.following(url("folder alias/note.txt").path),
            ]
        }
        let original = url("originals/folder/note.txt").path
        #expect(paths == [original, original])
        #expect(trail.notices.count == 2)
    }

    @Test func countsTheAliasesThatDoNotFitInTheNotices() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let trail = FinderAlias.Trail()
        let names = (1...100).map { "note alias \($0)" }
        try FinderAlias.$trail.withValue(trail) {
            for name in names {
                try alias(name, of: "originals/folder/note.txt")
                _ = try FinderAlias.following(url(name).path)
            }
        }
        let notices = trail.notices
        let listed = notices.dropLast()
        #expect(listed.reduce(0) { $0 + $1.utf16.count } <= FinderAlias.Trail.longestNotices)
        #expect(!listed.isEmpty && listed.count < names.count)
        #expect(notices.last == "Finder aliases followed without being listed here: \(names.count - listed.count).")
    }

    @Test func leavesTheLastAliasWhenAskedTo() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        for suffix in ["", "/", "/."] {
            let path = url("note alias").path + suffix
            #expect(try FinderAlias.following(path, includingLast: false) == path)
        }
    }

    @Test func leavesLinksAndPlainFilesAsGiven() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createSymbolicLink(
            at: url("link"), withDestinationURL: url("originals/folder/note.txt"))
        for name in ["link", "originals/folder/note.txt", "missing/file"] {
            #expect(try FinderAlias.following(url(name).path) == url(name).path)
        }
    }

    @Test func neverNamesAnOriginalItCannotRead() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let path = url("note alias").path
        #expect(throws: FinderAlias.Problem.originalNotReadable(alias: path)) {
            try FinderAlias.following(path) { _ in false }
        }
        #expect(FinderAlias.fields(forItemAt: path) { _ in false } == ["aliasProblem": "originalNotReadable"])
    }

    @Test func saysHowToOpenTheOriginalsFolderOnlyWhenThatCanHelp() {
        let closed = FinderAlias.explanation(of: .originalNotReadable(alias: "/a"), chooser: "invented_choose_folder")
        let gone = FinderAlias.explanation(of: .originalNotFound(alias: "/a"), chooser: "invented_choose_folder")
        #expect(closed.contains("invented_choose_folder"))
        #expect(!gone.contains("invented_choose_folder"))
    }

    @Test func saysWhenTheOriginalIsGone() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.removeItem(at: url("originals/folder/note.txt"))
        let path = url("note alias").path
        #expect(throws: FinderAlias.Problem.originalNotFound(alias: path)) {
            try FinderAlias.following(path)
        }
        #expect(FinderAlias.fields(forItemAt: path) == ["aliasProblem": "originalNotFound"])
    }
}
