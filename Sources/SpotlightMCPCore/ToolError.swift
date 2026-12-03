import Foundation

public enum ToolError: Error, Equatable {
    case noReadRootsConfigured
    case pathOutOfScope(requested: String, resolved: String, readRoots: [String])
    case badArgument(name: String, reason: String)
    case badDate(argument: String, value: String)
    case nonexistentDate(argument: String, value: String)
    case rangeEndsBeforeItStarts(from: String, to: String)
    case unknownArguments([String], allowed: [String])
    case unknownTool(String)
    case timedOut(seconds: Int, advice: String)
    case emptySearch
    case storeFailure(String)

    public var message: String {
        switch self {
        case .noReadRootsConfigured:
            return """
                This server has no read roots configured, so it can see nothing at all.

                That is the safe default, not a fault: an unconfigured server would
                otherwise start with the whole disk in reach. Name the folders Claude
                may search inside in:
                  Claude Desktop → Settings → Extensions → Spotlight → Folders Claude may search

                Nothing outside that list can be found or read.
                """

        case .pathOutOfScope(let requested, let resolved, let readRoots):
            let scope = readRoots.isEmpty ? "(none configured)" : Format.someOf(readRoots)
            let resolution =
                resolved == requested
                ? "" : "\n\nIt resolves to:\n  \(ToolStandard.echo(resolved))\n(symlinks and .. are followed before the check, always)."
            return """
                Path '\(ToolStandard.echo(requested))' is outside the scope this extension was configured with.\
                \(resolution)

                Readable folders: \(scope)

                This is not something to work around: the person installing the extension
                chose those folders in its settings, deliberately keeping everything else
                out of reach. Change them in Claude Desktop → Settings → Extensions.
                """

        case .badArgument(let name, let reason):
            return "Argument '\(ToolStandard.echo(name))' is not valid: \(reason)"

        case .unknownArguments(let names, let allowed):
            let shown = names.prefix(3).map { "'\(ToolStandard.echo($0))'" }.joined(separator: ", ")
            let others = names.count > 3 ? " and \(names.count - 3) more" : ""
            let list = allowed.isEmpty ? "none: this tool takes no arguments" : allowed.joined(separator: ", ")
            return """
                Not an argument of this tool: \(shown)\(others). Nothing was run.

                Allowed arguments: \(list)
                """

        case .unknownTool(let name):
            return "'\(ToolStandard.echo(name))' is not a tool of this server."

        case .timedOut(let seconds, let advice):
            return """
                The call did not finish within \(seconds) seconds and was abandoned. This \
                server only reads, so nothing was changed.

                \(advice)
                """

        case .nonexistentDate(let argument, let value):
            return """
                Argument '\(argument)' names a day or a time that does not exist: \
                '\(ToolStandard.echo(value))'

                Check the day of the month, and that the time is not one the clocks skip when \
                they go forward. Nothing was moved to a nearby date.
                """

        case .rangeEndsBeforeItStarts(let from, let to):
            return """
                The range ends before it starts: \(from) is after \(to). Pass a range that \
                starts before it ends, for example from_date=2026-08-01 and to_date=2026-08-31; \
                both days are included.
                """

        case .badDate(let argument, let value):
            return """
                Argument '\(argument)' is not a date this server accepts: '\(ToolStandard.echo(value))'

                Use one of:
                \(DateParsing.acceptedForms)
                """

        case .emptySearch:
            return """
                spotlight_search was given no filter, so it would return every indexed
                file in scope in arbitrary order.

                Pass at least one of: name_contains, text_contains, kind, content_type,
                tag, from_date, to_date, min_size, max_size, folder.
                """

        case .storeFailure(let detail):
            return "Spotlight returned an error: \(ToolStandard.echo(detail))"
        }
    }
}
