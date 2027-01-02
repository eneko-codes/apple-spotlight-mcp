import Foundation

public enum SpotlightMCPServer {
    public static let name = "apple-spotlight-mcp"
    public static let version = "3.0.0"

    public static func run(store: any SpotlightStore = SystemSpotlightStore()) async {
        Diagnostics.started(version: version)
        await serveStandardStreams(
            handler: handler(tools: SpotlightTools(store: store), log: CallLog(server: name).append))
    }

    public static func handler(tools: SpotlightTools, log: @escaping @Sendable (String) -> Void) -> MCPHandler {
        MCPHandler(
            name: name, version: version,
            catalog: ToolCatalog.all, tools: FolderChoosing(tools, server: name), log: log)
    }
}
