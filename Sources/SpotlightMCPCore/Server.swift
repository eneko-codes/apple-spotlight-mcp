import Foundation

public enum SpotlightMCPServer {

    public static let name = "apple-spotlight-mcp"
    public static let version = "1.0.0"

    /// Returned from `initialize`. It carries what per-tool descriptions cannot state
    /// once: the allow-list, and the fact that Spotlight and the allow-list are two
    /// separate checks.
    public static let instructions = """
        Searches files on this Mac through Spotlight (NSMetadataQuery). No Finder, no \
        Apple events, no network.

        ONE SCOPE. A list of folders that may be searched, chosen by the person who \
        installed the extension. Every path is canonicalised — ~ expanded, .. removed, \
        symlinks followed — and then checked against that list before anything happens. \
        A path outside it is refused and the error names the configured scope. Call \
        spotlight_status first: it reports the list, whether macOS is actually letting \
        this process reach each folder, and whether Spotlight is answering for each — \
        though that last \
        check is a fast, coarse canary, not spotlight_search itself, and it can \
        under-report. A real search's own result always outweighs it: if \
        spotlight_search returns matches, trust them even after a discouraging status. \
        spotlight_status reports \(Configuration.defaultStatusLimit) folders to a page \
        (limit, at most \(Configuration.statusLimitRange.upperBound)); when more are \
        configured, the result gives the offset for the next page.

        spotlight_search asks Spotlight, which has already read the contents of \
        everything it indexed — 'text_contains' is the reason to use this at all: it \
        finds a word inside a PDF, a Pages document or a source file without opening \
        anything. Spotlight answers from its index, though: a file it has not indexed — \
        an excluded volume, a network share, something written seconds ago — is invisible \
        here however plainly it exists, and every query carries a deadline: if it passes, \
        the result holds what had arrived and says it is partial.

        spotlight_search returns one page of matches, \(Configuration.defaultSearchLimit) by default \
        and \(Configuration.searchLimitRange.upperBound) at most per page (limit). When more exist the \
        result says how many and gives the offset for the next page. Matches are ordered by sort \
        (default: most recently modified first), then by path. Dates are from_date and to_date, \
        both included.

        A path this server returns still has to pass whatever allow-list the tool that \
        opens it enforces — apple-filesystem-mcp for a file's contents, apple-pdf-mcp for \
        a PDF's text, apple-vision-mcp for OCR. Spotlight's index and a read allow-list \
        are two separate checks.

        This server never writes anything and has no delete of any kind.
        """

    /// The store is a parameter so the whole server can be driven by a double. Nothing in
    /// this function opens a file by itself.
    public static func run(
        store: any SpotlightStore = SystemSpotlightStore(),
        configuration: Configuration = Configuration()
    ) async {
        Diagnostics.started(version: version)
        await serveStandardStreams(
            handler: handler(tools: SpotlightTools(store: store, configuration: configuration)))
    }

    public static func handler(tools: SpotlightTools) -> MCPHandler {
        MCPHandler(
            name: name, version: version, instructions: instructions,
            catalog: ToolCatalog.all, tools: tools)
    }
}
