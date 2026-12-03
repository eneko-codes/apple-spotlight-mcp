import Foundation

/// The catalogue is the authorisation surface: a tool that is not listed here cannot be
/// called, and the name it is listed under is the label on the permission switch in
/// Claude Desktop.
public enum ToolCatalog {

    public static let statusName = "spotlight_status"
    public static let searchName = "spotlight_search"

    public static let all = [status, search]

    /// The names a call may use, read from the schema so the two cannot drift apart.
    static func argumentNames(of tool: Tool) -> [String] {
        guard case .object(let schema) = tool.inputSchema,
            case .object(let properties)? = schema["properties"]
        else { return [] }
        return Array(properties.keys)
    }

    // MARK: Schema helpers

    private static func object(properties: [String: Value], required: [String] = []) -> Value {
        var schema: [String: Value] = [
            "type": .string("object"),
            "properties": .object(properties),
        ]
        if !required.isEmpty {
            schema["required"] = .array(required.map { .string($0) })
        }
        schema["additionalProperties"] = .bool(false)
        return .object(schema)
    }

    /// `type` is the single string `"string"`, never `["string", "null"]`. Claude
    /// Desktop's schema sanitiser drops a property whose `type` is a union and hands the
    /// model a bare `{}` in its place.
    private static func string(_ description: String) -> Value {
        .object(["type": .string("string"), "description": .string(description)])
    }

    private static func integer(
        _ description: String, minimum: Int, maximum: Int, default def: Int?
    ) -> Value {
        var schema: [String: Value] = [
            "type": .string("integer"), "description": .string(description),
            "minimum": .int(minimum), "maximum": .int(maximum),
        ]
        if let def { schema["default"] = .int(def) }
        return .object(schema)
    }

    private static let pathHelp = """
        Absolute path, or one starting with ~. It is canonicalised — ~ expanded, .. \
        removed, symlinks followed — and then checked against the configured folders \
        before anything happens.
        """

    private static let dateHelp = """
        Accepts 2026-08-12 (that whole day), 2026-08-12T09:00 (local time), or \
        2026-08-12T09:00:00+02:00 (explicit offset).
        """

    private static let offset = integer(
        "Number of rows to skip; pass the offset the result gives for the next page.",
        minimum: Configuration.offsetRange.lowerBound,
        maximum: Configuration.offsetRange.upperBound, default: 0)

    // MARK: Tools

    static let status = Tool(
        name: statusName,
        title: "Spotlight scope and permissions",
        description: """
            Checks which folders this server may search, whether macOS actually lets it \
            reach them, and whether Spotlight is answering for them. It reads no file \
            contents. The third check is a fast, narrow query, not a search: it has been \
            seen to report as unresponsive a folder that a real search then answered.

            Returns the three states for each configured folder, which tell a path outside \
            the configured scope from one that macOS refused and from a Spotlight that is \
            slow or unresponsive.
            """,
        inputSchema: object(properties: [
            "limit": integer(
                "Number of folders in the page.",
                minimum: Configuration.statusLimitRange.lowerBound,
                maximum: Configuration.statusLimitRange.upperBound,
                default: Configuration.defaultStatusLimit),
            "offset": offset,
        ]),
        annotations: .init(
            readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)
    )

    static let search: Tool = {
        let limits = Configuration.searchLimitRange
        let sizes = Configuration.sizeRange
        return Tool(
            name: searchName,
            title: "Search files with Spotlight",
            description: """
                Searches Spotlight's index of the configured folders. A file Spotlight has \
                not indexed (an excluded volume, a network share, a file written seconds \
                ago) is not in the index, however plainly it exists. The filters combine, \
                and at least one is required: 'name_contains', 'text_contains' (text inside \
                the file, which Spotlight has already read for every PDF, Pages document, \
                mail message and source file it indexed), 'kind', 'content_type' (a UTI), \
                'from_date' and 'to_date' (modification time, both included), 'min_size' \
                and 'max_size' (bytes), 'tag' (a Finder tag) and 'folder'.

                Returns \(Configuration.defaultSearchLimit) files to a page, most recently modified \
                first unless 'sort' says created, name or size, with ties ordered by path, \
                each as its path with its size, modification time and kind. When Spotlight \
                has not finished at its deadline, it returns what had arrived, marked partial.

                Refuses a call with no filter.
                """,
            inputSchema: object(properties: [
                "name_contains": string("Substring of the file name."),
                "text_contains": string(
                    "Words to find INSIDE the file, using Spotlight's indexed contents."),
                "kind": string(
                    """
                    Finder's own kind description, matched as a substring: "PDF", \
                    "Folder", "Pages", "JPEG image".
                    """),
                "content_type": string(
                    """
                    A UTI matched against the type tree, so "public.image" finds a PNG and \
                    a HEIC, and "com.adobe.pdf" finds PDFs.
                    """),
                "tag": string("A Finder tag name, matched exactly."),
                "from_date": string(
                    "Only files modified at or after this, included. \(dateHelp)"),
                "to_date": string(
                    """
                    Only files modified up to and including this: a plain day covers the \
                    whole day. \(dateHelp)
                    """),
                "min_size": integer(
                    "Smallest file size in bytes.", minimum: sizes.lowerBound,
                    maximum: sizes.upperBound, default: nil),
                "max_size": integer(
                    "Largest file size in bytes.", minimum: sizes.lowerBound,
                    maximum: sizes.upperBound, default: nil),
                "folder": string(
                    "Restrict the search to this folder and everything under it. \(pathHelp) "
                        + "Omit to search every configured readable folder."),
                "sort": .object([
                    "type": .string("string"),
                    "enum": .array(SearchSort.allCases.map { .string($0.rawValue) }),
                    "default": .string(SearchSort.modified.rawValue),
                    "description": .string(
                        """
                        Order of the matches: modified, created and size put the newest or \
                        largest first; name goes A to Z. Ties are ordered by path.
                        """),
                ]),
                "limit": integer(
                    "Number of files in the page.",
                    minimum: limits.lowerBound, maximum: limits.upperBound,
                    default: Configuration.defaultSearchLimit),
                "offset": offset,
            ]),
            annotations: .init(
                readOnlyHint: true, destructiveHint: false, idempotentHint: true,
                openWorldHint: false)
        )
    }()
}
