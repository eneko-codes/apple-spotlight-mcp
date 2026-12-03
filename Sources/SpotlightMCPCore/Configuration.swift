import Foundation

/// The one setting the person installing the extension chooses, and the fixed limits of
/// the tools.
///
/// The setting arrives as command-line arguments because that is how a Claude extension
/// passes `user_config`: the manifest substitutes `${user_config.key}` into
/// `mcp_config.args`. Parsing is hand-rolled rather than pulling in an argument-parsing
/// package — the whole surface is one flag, and every dependency in this repo has to earn
/// its place.
public struct Configuration: Sendable, Equatable {

    /// Folders Claude may search inside. Not a default a caller can widen — a boundary.
    ///
    /// **Empty means nothing is reachable, not everything.** This server never writes,
    /// so there is no second, narrower list the way `apple-filesystem-mcp` has — but the
    /// same fail-closed default applies: a server that does nothing until it is
    /// configured is a nuisance for one minute; one that starts with the home directory
    /// in scope is a different kind of program entirely.
    public var readRoots: [String] = []

    public init() {}

    /// A row is a path (usually under 150 characters) and one line of facts, so a default
    /// page of this many rows is about `ToolStandard.usualPage` characters, and the most
    /// a page holds stays well inside `ToolStandard.longestResult`.
    public static let defaultSearchLimit = 50
    public static let searchLimitRange = 1...100

    /// Folders `spotlight_status` reports in one page. Each row is a path, perhaps the path
    /// it resolves to, and two states, so the default page stays inside
    /// `ToolStandard.usualPage` and the largest well inside `ToolStandard.longestResult`.
    /// Every folder on a page gets its own Spotlight query, run side by side.
    public static let defaultStatusLimit = 25
    public static let statusLimitRange = 1...100

    /// Bytes. A terabyte is above any file on this Mac; the bound exists so a size is a
    /// quantity that is moved and reported like every other, not an unbounded number.
    public static let sizeRange = 0...1_000_000_000_000

    /// Paging ceiling. Declared here so the advertised schema and the enforced clamp
    /// cannot drift: both read this one value. It is far above the number of files an
    /// index holds, because a lower one would make the matches past it unreachable while
    /// the next-page notice kept pointing at it.
    public static let offsetRange = 0...100_000_000

    /// How many folders a result or an error names before it counts the rest: the list is
    /// the person's own configuration and may be long.
    public static let fewNames = 5

    /// True when an argument is an unsubstituted manifest placeholder.
    ///
    /// Claude Desktop leaves `${user_config.key}` untouched when the person left that
    /// setting empty, so the literal text arrives as an argument. Observed live in the
    /// calendar server: an empty `multiple: true` list produced a bare
    /// `${user_config.calendars}`.
    ///
    /// Taking those at face value is worse than ignoring them: a read-root list would
    /// come to contain one folder nobody has, and every real path would fall out of
    /// scope with an error blaming the caller.
    static func isPlaceholder(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("${") && trimmed.hasSuffix("}")
    }

    /// `--read-roots`, then every bare argument until the next flag. Unknown flags are
    /// ignored rather than fatal — a server that will not launch is much harder to
    /// diagnose than one running on a default.
    public static func parse(_ arguments: [String]) -> Configuration {
        var configuration = Configuration()
        var index = 0

        while index < arguments.count {
            switch arguments[index] {
            case "--read-roots":
                var values: [String] = []
                var cursor = index + 1
                while cursor < arguments.count, !arguments[cursor].hasPrefix("--") {
                    let value = arguments[cursor].trimmingCharacters(in: .whitespacesAndNewlines)
                    if !value.isEmpty && !isPlaceholder(value) { values.append(value) }
                    cursor += 1
                }
                configuration.readRoots = values
                index = cursor

            default:
                index += 1
            }
        }
        return configuration
    }
}
