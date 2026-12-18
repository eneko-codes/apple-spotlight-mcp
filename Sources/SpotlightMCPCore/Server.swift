import Foundation

public enum SpotlightMCPServer {
    public static let name = "apple-spotlight-mcp"
    public static let version = "1.0.0"

    public static let instructions = """
        Queries Spotlight on this Mac, read only: file metadata and the text of files macOS \
        has indexed. It reaches ~/Desktop, ~/Documents, ~/Downloads and ~/Code and nothing else. \
        Each tool's description holds what it needs.

        Spotlight answers from its index and gives no error for a folder macOS refuses this \
        server, so an empty result does not prove that a file is absent: every result names the \
        folders it searched.

        A path found here is read with the filesystem, PDF or Vision server.
        """

    public static func run(store: any SpotlightStore = SystemSpotlightStore()) async {
        Diagnostics.started(version: version)
        await serveStandardStreams(
            handler: handler(tools: SpotlightTools(store: store), log: CallLog(server: name).append))
    }

    public static func handler(tools: SpotlightTools, log: @escaping @Sendable (String) -> Void) -> MCPHandler {
        MCPHandler(
            name: name, version: version, instructions: instructions,
            catalog: ToolCatalog.all, tools: tools, log: log)
    }
}
