import Foundation
import Testing

@testable import SpotlightMCPCore

@Suite("What every repository of a server keeps to")
struct RepositoryTests {

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func files(under folder: String, extensions: Set<String>) -> [URL] {
        let found = FileManager.default.enumerator(
            at: Self.root.appending(path: folder), includingPropertiesForKeys: nil)
        return (found?.allObjects as? [URL] ?? []).filter { extensions.contains($0.pathExtension) }
    }

    @Test("No comment stands in the code: a name, a type, a test or the commit message says it")
    func noComments() throws {
        let kinds: [(folder: String, extensions: Set<String>, markers: [String], read: [String])] = [
            ("Sources", ["swift", "m", "h"], ["//", "/*"], []),
            ("Tests", ["swift"], ["//", "/*"], []),
            ("scripts", ["sh", "swift"], ["#", "//"], ["#!", "#if", "#endif", "#else"]),
            (".github", ["yml", "yaml"], ["#"], []),
            ("Resources", ["plist"], ["<!--"], []),
        ]
        var found: [String] = []
        for kind in kinds {
            for file in files(under: kind.folder, extensions: kind.extensions) {
                let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
                for (number, line) in lines.enumerated() {
                    let text = line.trimmingCharacters(in: .whitespaces)
                    guard kind.markers.contains(where: text.hasPrefix), !kind.read.contains(where: text.hasPrefix) else { continue }
                    found.append("\(file.lastPathComponent):\(number + 1)")
                }
            }
        }
        let package = try String(contentsOf: Self.root.appending(path: "Package.swift"), encoding: .utf8)
        for (number, line) in package.components(separatedBy: "\n").enumerated() {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("//"), !text.hasPrefix("// swift-tools-version") { found.append("Package.swift:\(number + 1)") }
        }
        #expect(found.isEmpty, "Delete these comments and say it in a name or a test: \(found)")
    }

    @Test("No entitlement opens the whole disk, and the log folder is open")
    func entitlements() throws {
        let file = Self.root.appending(path: "Resources/entitlements.plist")
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let granted = try #require(
            try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any])
        let folders = granted.values.compactMap { $0 as? [String] }.flatMap { $0 }
        #expect(!folders.contains("/"), "Name the folders the tools use")
        #expect(folders.contains("/Library/Logs/codes.eneko.mcp/"), "The server cannot write its log without it")
    }
}
