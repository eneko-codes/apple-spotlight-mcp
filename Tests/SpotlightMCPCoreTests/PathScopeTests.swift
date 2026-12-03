import Foundation
import Testing

@testable import SpotlightMCPCore

/// A `SpotlightStore` for the scope: it canonicalises from a map and answers every probe
/// with `probed`.
///
/// `search` throws rather than returning something plausible — a scope test that
/// accidentally reached a live Spotlight index should fail loudly, not quietly pass.
///
/// Canonicalisation is modelled rather than performed: the map below says what each raw
/// path resolves to, which is how a symlink pointing out of the allow-list can be
/// expressed without creating one on the real filesystem.
struct StubStore: SpotlightStore {

    /// raw path → where it really lands. Anything absent resolves to itself.
    var resolutions: [String: String] = [:]
    var probed: RootState = .reachable

    func canonicalise(_ path: String) -> String {
        resolutions[path] ?? (path as NSString).standardizingPath
    }

    func probe(_ path: String) -> RootState { probed }
    func indexState(scope: String) async -> IndexState { .responding }

    func search(_ query: SpotlightQuery) async throws -> SearchPage {
        throw ToolError.storeFailure("a scope test reached a file, which it must never do")
    }
}

/// The safety property this whole server exists for: a path outside the configured roots
/// must never resolve, however it is spelled.
@Suite("Path scope")
struct PathScopeTests {

    private func scope(
        read: [String] = ["/Users/invented/Documents", "/Users/invented/Code"],
        resolutions: [String: String] = [:]
    ) -> PathScope {
        var configuration = Configuration()
        configuration.readRoots = read
        return PathScope(configuration: configuration, store: StubStore(resolutions: resolutions))
    }

    @Test("A path inside a read root resolves")
    func insideReadRootResolves() throws {
        let resolved = try scope().resolve("/Users/invented/Documents/notes.md", argument: "folder")
        #expect(resolved.path == "/Users/invented/Documents/notes.md")
    }

    @Test("A read root itself resolves")
    func rootItselfResolves() throws {
        let resolved = try scope().resolve("/Users/invented/Documents", argument: "folder")
        #expect(resolved.path == "/Users/invented/Documents")
    }

    @Test("A path outside every read root is refused")
    func outsideReadRootIsRefused() {
        #expect(throws: Self.outOfScope("/Users/invented/Library/Keychains")) {
            try scope().resolve("/Users/invented/Library/Keychains", argument: "folder")
        }
    }

    /// The reason canonicalisation happens before comparison. Compared raw, this string
    /// starts with a read root and would pass a prefix test while landing in the home
    /// directory.
    @Test("Dot-dot cannot climb out of a read root")
    func dotDotCannotEscape() {
        let raw = "/Users/invented/Documents/../../../etc/passwd"
        #expect(throws: Self.outOfScope(raw, resolved: "/etc/passwd")) {
            try scope().resolve(raw, argument: "folder")
        }
    }

    /// The other half of the same rule. A symlink inside an allowed root that points
    /// somewhere else entirely must be judged by where it lands, not by its own path.
    @Test("A symlink pointing out of the scope is judged by where it lands")
    func symlinkOutOfScopeIsRefused() {
        let escaping = scope(resolutions: [
            "/Users/invented/Documents/shortcut": "/Users/invented/Library/Secrets"
        ])
        let raw = "/Users/invented/Documents/shortcut"
        #expect(throws: Self.outOfScope(raw, resolved: "/Users/invented/Library/Secrets")) {
            try escaping.resolve(raw, argument: "folder")
        }
    }

    /// `/tmp` is a symlink to `/private/tmp` on macOS, so a root compared in its raw form
    /// would reject every path that resolved through it. The roots are canonicalised too.
    @Test("A root that is itself a symlink still governs its subtree")
    func symlinkedRootStillGoverns() throws {
        var configuration = Configuration()
        configuration.readRoots = ["/tmp/invented"]
        let store = StubStore(resolutions: [
            "/tmp/invented": "/private/tmp/invented",
            "/tmp/invented/file.txt": "/private/tmp/invented/file.txt",
        ])
        let pathScope = PathScope(configuration: configuration, store: store)

        let resolved = try pathScope.resolve("/tmp/invented/file.txt", argument: "folder")
        #expect(resolved.path == "/private/tmp/invented/file.txt")
    }

    /// A sibling whose name merely begins with a root's name is not inside it.
    @Test("A prefix match on the name alone is not containment")
    func siblingWithSharedPrefixIsRefused() {
        #expect(throws: Self.outOfScope("/Users/invented/Documents-private/secret")) {
            try scope().resolve("/Users/invented/Documents-private/secret", argument: "folder")
        }
    }

    @Test("With no read roots nothing resolves at all")
    func noReadRootsRefusesEverything() {
        let empty = scope(read: [])
        #expect(throws: ToolError.noReadRootsConfigured) {
            try empty.resolve("/Users/invented", argument: "folder")
        }
    }

    @Test("An empty path is refused, naming the argument it came from")
    func emptyPathIsRefused() {
        #expect(throws: ToolError.badArgument(name: "folder", reason: "it is empty")) {
            try scope().resolve("   ", argument: "folder")
        }
    }

    /// A relative path would be read against whatever working directory the client
    /// spawned the server in.
    @Test("A relative path is refused, naming the argument it came from")
    func relativePathIsRefused() {
        #expect {
            try scope().resolve("Documents/notes.md", argument: "folder")
        } throws: { error in
            guard case .badArgument(let name, let reason) = error as? ToolError else { return false }
            return name == "folder" && reason.contains("is not absolute")
        }
    }

    @Test("~ is expanded before the check")
    func tildeIsExpanded() throws {
        let home = NSHomeDirectory()
        let resolved = try scope(read: [home + "/invented"]).resolve("~/invented/a.txt", argument: "folder")
        #expect(resolved.path == home + "/invented/a.txt")
    }

    @Test("A relative root governs nothing, and the status probe says it is not absolute")
    func relativeRootGovernsNothing() {
        var configuration = Configuration()
        configuration.readRoots = ["invented/Documents", "/Users/invented/Code"]
        let pathScope = PathScope(configuration: configuration, store: StubStore())
        #expect(pathScope.searchScopes == ["/Users/invented/Code"])
        #expect(
            pathScope.probeRoots(offset: 0, limit: 10) == [
                RootProbe(path: "invented/Documents", state: .notAbsolute),
                RootProbe(path: "/Users/invented/Code", state: .reachable),
            ])
    }

    @Test("A probe reports each root's state and, when it differs, where it resolves to")
    func probeCarriesTheCanonicalPath() {
        var configuration = Configuration()
        configuration.readRoots = ["/tmp/invented"]
        let store = StubStore(
            resolutions: ["/tmp/invented": "/private/tmp/invented"], probed: .notPermitted)
        #expect(
            PathScope(configuration: configuration, store: store).probeRoots(offset: 0, limit: 10) == [
                RootProbe(
                    path: "/tmp/invented", state: .notPermitted,
                    canonicalPath: "/private/tmp/invented")
            ])
    }

    private static func outOfScope(_ raw: String, resolved: String? = nil) -> ToolError {
        .pathOutOfScope(
            requested: raw, resolved: resolved ?? raw,
            readRoots: ["/Users/invented/Documents", "/Users/invented/Code"])
    }
}
