import Foundation
import Testing

@testable import SpotlightMCPCore

/// `Format.status` is a pure function of `RootProbe` values, so the wording around each
/// state can be checked without ever touching a real Spotlight query.
@Suite("Status rendering")
struct FormatTests {

    private static let format = Format(calendar: Calendar(identifier: .gregorian))

    private static func status(_ probes: [RootProbe], total: Int? = nil) -> String {
        format.status(probes: probes, total: total ?? probes.count, binaryPath: "/bin/x")
    }

    @Test("A reachable, responding folder is one row with both states and no caveat")
    func respondingIsUnremarkable() {
        let text = Self.status([
            RootProbe(path: "/Users/x/Documents", state: .reachable, index: .responding)
        ])
        #expect(text.contains("\n  /Users/x/Documents — reachable, spotlight responding"))
        #expect(!text.contains("canary"))
        #expect(!text.contains("Privacy & Security"))
        #expect(!text.contains("refused to start"))
    }

    @Test("An empty or timed-out index is a hedged hint that names its folders, and only those")
    func quietIndexIsHedgedAndNamed() {
        let text = Self.status([
            RootProbe(path: "/Users/x/Documents", state: .reachable, index: .responding),
            RootProbe(path: "/Users/x/Archive", state: .reachable, index: .empty),
            RootProbe(path: "/Volumes/Share", state: .reachable, index: .timedOut),
        ])
        #expect(text.contains("  /Users/x/Archive — reachable, spotlight empty"))
        #expect(text.contains("  /Volumes/Share — reachable, spotlight timed out"))
        #expect(text.contains("for /Users/x/Archive, /Volumes/Share. That can mean"))
        #expect(!text.contains("for /Users/x/Documents"))
        #expect(text.contains("try the real search"))
    }

    @Test("A Spotlight that refused to start names its folder and says searches fail too, without the canary hedge")
    func failedIsStatedPlainly() {
        let text = Self.status([RootProbe(path: "/Users/x/Code", state: .reachable, index: .failed)])
        #expect(text.contains("  /Users/x/Code — reachable, spotlight failed"))
        #expect(text.contains("Spotlight refused to start a query for /Users/x/Code, so"))
        #expect(!text.contains("canary"))
    }

    @Test("A refused root names itself in the steps to grant access; a relative one says it is left out")
    func rootStatesExplainThemselves() {
        let text = Self.status([
            RootProbe(path: "/Users/x/Desktop", state: .notPermitted),
            RootProbe(path: "x/Documents", state: .notAbsolute),
        ])
        #expect(text.contains("  /Users/x/Desktop — notPermitted, spotlight not asked"))
        #expect(text.contains("macOS refuses /Users/x/Desktop. That is a system permission"))
        #expect(text.contains("Privacy & Security → Files and Folders"))
        #expect(text.contains("  x/Documents — notAbsolute, spotlight not asked"))
        #expect(text.contains("left out of every search: x/Documents."))
        #expect(!text.contains("canary"))
    }

    @Test("Nothing configured says so, with no Spotlight state and no caveat")
    func nothingConfigured() {
        let text = Self.status([])
        #expect(text.hasPrefix("Spotlight scope: NOTHING configured"))
        #expect(text.contains("(none configured — nothing is reachable)"))
        #expect(!text.contains("spotlight "))
        #expect(!text.contains("canary"))
    }

    @Test("A page past the end of the folders says none are on it")
    func emptyPage() {
        let text = Self.status([], total: 3)
        #expect(text.hasPrefix("Spotlight scope: 3 read root(s)."))
        #expect(text.contains("(none on this page)"))
    }
}
