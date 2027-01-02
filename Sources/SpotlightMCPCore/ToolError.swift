import Foundation

public enum ToolError: Error, Equatable {
    case notFound(path: String)
    case macOSRefused(reason: String)
    case filePermissionRefused(path: String)
    case noFolderChosen
    case nothingToSearch(reasons: [String])
    case badArgument(name: String, reason: String)
    case unknownArguments([String], allowed: [String])
    case unknownTool(String)
    case timedOut(seconds: Int, advice: String)
    case malformedQuery(String)
    case unknownAttribute(argument: String, name: String)
    case noMetadata(path: String)
    case storeFailure(String)
    case aliasNotFollowed(FinderAlias.Problem)

    public var message: String {
        switch self {
        case .aliasNotFollowed(let problem):
            return FinderAlias.explanation(of: problem, chooser: "spotlight" + ChosenFolders.toolSuffix)

        case .notFound(let path):
            return "Nothing exists at '\(ToolStandard.echo(path))'."

        case .macOSRefused(let reason):
            return reason

        case .filePermissionRefused(let path):
            return """
                The file's own permissions do not let this account read '\(ToolStandard.echo(path))'. macOS reported an \
                ordinary permission error, not a sandbox or privacy refusal, so System Settings is not the fix. Change the \
                permissions of the file or folder, for example in Finder's Get Info → Sharing & Permissions.
                """

        case .noFolderChosen:
            return """
                No folder is chosen for this server yet, so there is nothing to search and Spotlight was not asked. Call \
                spotlight\(ChosenFolders.toolSuffix) so that the person can choose one, then repeat this call.
                """

        case .nothingToSearch(let reasons):
            return """
                No folder could be searched, so Spotlight was not asked.

                \(reasons.joined(separator: "\n"))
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

        case .malformedQuery(let predicate):
            return """
                The predicate is not valid Spotlight query syntax: '\(ToolStandard.echo(predicate))'

                Nothing was run. The form is attribute operator value. Operators: == != < > <= >= and \
                InRange(attribute, minimum, maximum). Text values are in double quotes, with * for any \
                characters and ? for one, and a backslash escapes a quote. A modifier follows the operator \
                or the closing quote: c ignores case, d ignores diacritics, cd both. Join with && and ||, \
                group with parentheses. Dates compare with $time.now, $time.today, $time.yesterday, \
                $time.this_week, $time.this_month, $time.this_year, each with an optional signed number as \
                in $time.today(-7), and $time.iso(2026-01-01T00:00:00Z). Examples:
                \(ToolCatalog.queryExamples.prefix(3).joined(separator: "\n"))
                """

        case .unknownAttribute(let argument, let name):
            return """
                Argument '\(argument)' names an attribute Spotlight's schema does not have: \
                '\(ToolStandard.echo(name))'

                Attribute names are Spotlight's own, such as kMDItemFSName or kMDItemContentType. \
                spotlight_list_attributes lists them.
                """

        case .noMetadata(let path):
            return """
                Spotlight holds no metadata for '\(ToolStandard.echo(path))'.

                Spotlight has not indexed it, or it was written moments ago.
                """

        case .storeFailure(let detail):
            return "Spotlight returned an error: \(ToolStandard.echo(detail))"
        }
    }
}
