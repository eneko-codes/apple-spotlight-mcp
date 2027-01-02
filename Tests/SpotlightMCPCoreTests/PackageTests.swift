import Foundation
import Testing

@testable import SpotlightMCPCore

@Suite("Package")
struct PackageTests {

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    @Test("The package declares no third-party dependency")
    func noDependencies() throws {
        let package = try String(
            contentsOf: Self.root.appending(path: "Package.swift"), encoding: .utf8)
        #expect(!package.contains(".package("), "Package.swift declares a dependency")
        #expect(!package.contains(".product("))
    }

    private func manifest() throws -> [String: Any] {
        let data = try Data(contentsOf: Self.root.appending(path: "extension/manifest.json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test("The manifest, the server constant and Info.plist carry the same version")
    func versionsAgree() throws {
        let manifestVersion = try #require(try manifest()["version"] as? String)
        let plistData = try Data(contentsOf: Self.root.appending(path: "Resources/Info.plist"))
        let plist = try #require(
            try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any])
        #expect(manifestVersion == SpotlightMCPServer.version)
        #expect(plist["CFBundleShortVersionString"] as? String == SpotlightMCPServer.version)
    }

    @Test("The manifest lists exactly the tools offered and describes each as the server does")
    func manifestAgreesWithTheCatalogue() throws {
        let listed = try #require(try manifest()["tools"] as? [[String: Any]])
        #expect(Set(listed.compactMap { $0["name"] as? String }) == Set(ToolCatalog.all.map(\.name)))
        for tool in ToolCatalog.all {
            let entry = try #require(listed.first { $0["name"] as? String == tool.name })
            let description = try #require(entry["description"] as? String)
            #expect(description == tool.description, "\(tool.name)")
        }
    }

    private func property(_ path: String) throws -> [String: Any] {
        let data = try Data(contentsOf: Self.root.appending(path: path))
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    @Test("The entitlements hold the sandbox, the folders the person chooses, read only, and the log folder")
    func entitlements() throws {
        let entitlements = try property("Resources/entitlements.plist")
        #expect(
            Set(entitlements.keys) == [
                "com.apple.security.app-sandbox",
                "com.apple.security.files.user-selected.read-only",
                "com.apple.security.files.bookmarks.app-scope",
                "com.apple.security.temporary-exception.files.home-relative-path.read-write",
            ])
        #expect(
            entitlements["com.apple.security.temporary-exception.files.home-relative-path.read-write"] as? [String]
                == ["/Library/Logs/codes.eneko.mcp/"])
    }

    @Test("The manifest has no folder setting and passes the program no arguments")
    func manifestHasNoFolderSettings() throws {
        let manifest = try manifest()
        #expect(manifest["user_config"] == nil)
        let server = try #require(manifest["server"] as? [String: Any])
        let configuration = try #require(server["mcp_config"] as? [String: Any])
        #expect(configuration["args"] == nil)
    }

    @Test("No code, script or text names a folder list or a root")
    func noRoots() throws {
        let sources = ["README.md", "CLAUDE.md", "extension/manifest.json", "Package.swift"].map { Self.root.appending(path: $0) }
        let code = ((FileManager.default.enumerator(at: Self.root.appending(path: "Sources"), includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? [])
            .filter { $0.pathExtension == "swift" }
        for file in sources + code where !file.hasDirectoryPath {
            let text = try String(contentsOf: file, encoding: .utf8)
            for word in ["read_roots", "readRoots", "--read-roots", "Folders Claude may"] {
                #expect(!text.contains(word), "\(file.lastPathComponent): \(word)")
            }
        }
    }
}
