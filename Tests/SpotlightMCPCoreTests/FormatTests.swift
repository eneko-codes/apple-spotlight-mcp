import Foundation
import Testing

@testable import SpotlightMCPCore

@Suite("Folder wording")
struct FormatTests {

    private static let format = Format(
        calendar: Calendar(identifier: .gregorian), folders: QueryToolTests.chosen)

    @Test("A chosen folder macOS refuses is named with where to look")
    func refusedFolder() {
        let lines = Self.format.skippedLines([SkippedFolder(path: "/Users/user/Desktop", state: .macOSRefused)])
        #expect(lines.count == 1)
        #expect(lines[0].hasPrefix("macOS refused access to '/Users/user/Desktop' although the person chose its folder"))
        #expect(lines[0].contains("Files & Folders"))
    }

    @Test("A missing folder and a folder refused by its mode get no System Settings steps")
    func otherReasons() {
        let lines = Self.format.skippedLines([
            SkippedFolder(path: "/Users/user/Documents", state: .missing),
            SkippedFolder(path: "/Users/user/Downloads", state: .modeRefused),
        ])
        #expect(
            lines == [
                "/Users/user/Documents does not exist.",
                "/Users/user/Downloads: its own permissions do not let this account read it.",
            ])
    }
}
