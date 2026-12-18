import Foundation
import Testing

@testable import SpotlightMCPCore

@Suite("Folder wording")
struct FormatTests {

    private static let format = Format(
        calendar: Calendar(identifier: .gregorian), folders: Folders.reachable(home: "/Users/user"))

    @Test("A refused protected folder names itself in the steps to grant access")
    func refusedFolder() {
        let lines = Self.format.skippedLines([SkippedFolder(path: "/Users/user/Desktop", state: .macOSRefused)])
        #expect(lines.count == 1)
        #expect(lines[0].hasPrefix("~/Desktop: macOS refuses this server access; open System Settings"))
        #expect(lines[0].contains("turn on Desktop"))
    }

    @Test("A missing folder and a folder refused by its mode get no System Settings steps")
    func otherStates() {
        let lines = Self.format.skippedLines([
            SkippedFolder(path: "/Users/user/Code", state: .missing),
            SkippedFolder(path: "/Users/user/Downloads", state: .modeRefused),
        ])
        #expect(lines == ["~/Code does not exist.", "~/Downloads: its own permissions do not let this account read it."])
    }

    @Test("A folder is called by its short name, and a subfolder by its full path")
    func naming() {
        #expect(Self.format.named("/Users/user/Documents") == "~/Documents")
        #expect(Self.format.named("/Users/user/Documents/x") == "/Users/user/Documents/x")
    }

    @Test("The four folders are fixed and only ~/Code needs no privacy permission")
    func folders() {
        let all = Folders.reachable(home: "/Users/user")
        #expect(all.map(\.name) == ["Desktop", "Documents", "Downloads", "Code"])
        #expect(all.filter { !$0.isProtectedByPrivacy }.map(\.name) == ["Code"])
        #expect(Folders.containing("/Users/user/Code/a/b", in: all)?.name == "Code")
        #expect(Folders.containing("/Users/user/CodeOther/a", in: all) == nil)
    }
}
