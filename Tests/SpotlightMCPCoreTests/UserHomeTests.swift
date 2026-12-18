import Foundation
import Testing

@testable import SpotlightMCPCore

@Suite("The user's home folder, not the sandbox container")
struct UserHomeTests {

    @Test("A tilde expands to the account's home folder")
    func tilde() {
        #expect(UserHome.expandingTilde(in: "~") == UserHome.path)
        #expect(UserHome.expandingTilde(in: "~/Documents") == UserHome.path + "/Documents")
        #expect(UserHome.expandingTilde(in: "/Users/user/file") == "/Users/user/file")
        #expect(!UserHome.path.contains("/Library/Containers/"))
    }

    @Test("No source asks Foundation for the home folder, which is the container inside a sandbox")
    func onlyOneSourceOfTruth() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let banned = ["NSHomeDirectory()", "homeDirectoryForCurrentUser", "expandingTildeInPath", "URL.homeDirectory"]
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        for case let file as URL in files
        where file.pathExtension == "swift" && file.lastPathComponent != "UserHome.swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for name in banned {
                #expect(!text.contains(name), "\(file.lastPathComponent): use UserHome instead of \(name)")
            }
        }
    }
}
