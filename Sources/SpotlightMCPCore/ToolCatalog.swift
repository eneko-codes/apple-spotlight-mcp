import Foundation

public enum ToolCatalog {

    public static let statusName = "spotlight_status"
    public static let queryName = "spotlight_query"
    public static let valueListsName = "spotlight_query_value_lists"
    public static let groupsName = "spotlight_query_groups"
    public static let getItemName = "spotlight_get_item"
    public static let listAttributesName = "spotlight_list_attributes"

    public static let all = [status, query, valueLists, groups, getItem, listAttributes]

    static func argumentNames(of tool: Tool) -> [String] {
        guard case .object(let schema) = tool.inputSchema,
            case .object(let properties)? = schema["properties"]
        else { return [] }
        return Array(properties.keys)
    }

    public static let queryExamples = [
        #"kMDItemFSName == "*report*"c"#,
        #"kMDItemTextContent == "quokka*"c && kMDItemContentType == "public.plain-text""#,
        #"kMDItemFSSize > 1000 && kMDItemFSContentChangeDate > $time.today(-7)"#,
        #"InRange(kMDItemFSSize, 100, 5000)"#,
        #"(kMDItemKind == "PDF*" || kMDItemKind == "Markdown*") && kMDItemFSName != "*draft*"c"#,
        #"kMDItemContentTypeTree == "public.image""#,
        #"kMDItemFSContentChangeDate >= $time.iso(2026-01-01T00:00:00Z)"#,
    ]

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

    private static func strings(_ description: String, maximum: Int) -> Value {
        .object([
            "type": .string("array"), "description": .string(description),
            "items": .object(["type": .string("string")]), "maxItems": .int(maximum),
        ])
    }

    private static let predicateHelp = """
        Spotlight query string: attribute operator value, for example \
        kMDItemFSName == "*report*"c. Operators: == != < > <= >= and \
        InRange(attribute, minimum, maximum). Text values are in double quotes, with \
        * for any characters and ? for one, and a backslash escapes a quote. Modifiers \
        go after the operator or after the closing quote: c ignores case, d ignores \
        diacritics, cd both, as in == "résumé"cd. Join with && and ||, group with \
        parentheses. Dates compare with $time.now, $time.today, $time.yesterday, \
        $time.this_week, $time.this_month, $time.this_year (each optionally with a \
        signed number, as in $time.today(-7)) and $time.iso(2026-01-01T00:00:00Z). \
        kMDItemTextContent can be searched but never read.
        """

    private static let searchScopesHelp = """
        Folders to search, each an absolute path or one starting with ~, inside ~/Desktop, \
        ~/Documents, ~/Downloads or ~/Code. Omit for all four. A folder macOS refuses is \
        named in the result when omitted and is an error when named here.
        """

    private static let timeout = integer(
        "Seconds Spotlight may take to gather results before the call returns what it has.",
        minimum: Configuration.timeoutSecondsRange.lowerBound,
        maximum: Configuration.timeoutSecondsRange.upperBound,
        default: Configuration.defaultTimeoutSeconds)

    private static let offset = integer(
        "Number of rows to skip; pass the offset the result gives for the next page.",
        minimum: Configuration.offsetRange.lowerBound,
        maximum: Configuration.offsetRange.upperBound, default: 0)

    private static func limit(_ things: String, range: ClosedRange<Int>, default def: Int) -> Value {
        integer(
            "Number of \(things) in the page.", minimum: range.lowerBound,
            maximum: range.upperBound, default: def)
    }

    private static let readOnly = Tool.Annotations(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)

    static let status = Tool(
        name: statusName,
        title: "Spotlight folders and permissions",
        description: """
            Reports the folders this server can search and the path of its program. It opens \
            no folder, reads no file and asks Spotlight nothing, so it shows no macOS \
            permission dialog and cannot tell whether macOS lets the server into a folder.

            Returns a header naming the four folders (~/Desktop, ~/Documents, ~/Downloads and \
            ~/Code, all read only), the program's path, its process ID and the time zone, then \
            one row per folder with the path and whether macOS asks for permission, then the \
            steps in System Settings to grant a refused folder.
            """,
        inputSchema: object(properties: [:]),
        annotations: readOnly, effect: .read, on: "folder")

    static let query = Tool(
        name: queryName,
        title: "Query Spotlight",
        description: """
            Runs a Spotlight metadata query (NSMetadataQuery) over ~/Desktop, ~/Documents, ~/Downloads and ~/Code (or the searchScopes given), opening each folder first, and \
            returns the matching files with chosen attribute values. The predicate is \
            Spotlight's own query string, built with NSPredicate(fromMetadataQueryString:), \
            so any attribute Spotlight indexes can be matched, including text inside files \
            (kMDItemTextContent).

            Syntax: attribute operator value. Operators: == != < > <= >= and \
            InRange(attribute, minimum, maximum). Text is in double quotes; * matches any \
            characters and ? one, so "*report*" contains and "report*" begins; a backslash \
            escapes a quote. Modifiers follow the operator or the quote: c ignores case, d \
            ignores diacritics, cd both. Join with && and ||, group with parentheses. Dates \
            compare with $time.now, $time.today, $time.yesterday, $time.this_week, \
            $time.this_month, $time.this_year, each with an optional signed number \
            ($time.today(-7) is a week ago, $time.now(-3600) an hour ago), and \
            $time.iso(2026-01-01T00:00:00Z). A query string is evaluated once when the call \
            starts. Attribute names are Spotlight's (kMDItemFSName, kMDItemFSSize, \
            kMDItemContentType, kMDItemContentTypeTree, kMDItemKind, kMDItemUserTags, \
            kMDItemFSContentChangeDate, kMDItemFSCreationDate, kMDItemPath, kMDItemTextContent \
            ...); kMDItemFSSize is in bytes and kMDItemPath is a file's full path. \
            Examples:
            \(queryExamples.joined(separator: "\n"))

            Returns the folders searched and those skipped with the reason, resultCount, then one entry per file on the page: its path and the \
            value of each attribute asked for (attributes, default \
            \(Configuration.defaultAttributes.joined(separator: ", "))), ordered by \
            sortDescriptors; matches with equal values, and every match when there are \
            none, come in Spotlight's own order. A page holds \(Configuration.defaultQueryLimit) \
            files by default, at most \(Configuration.queryLimitRange.upperBound). \
            NSMetadataQueryResultContentRelevanceAttribute can be named in attributes; \
            Spotlight supplies it only when it has computed one.

            Refuses a predicate that is not valid query syntax, an attribute name Spotlight's \
            schema does not have, and a search scope macOS does not let this server open.
            """,
        inputSchema: object(
            properties: [
                "predicate": string(predicateHelp),
                "searchScopes": strings(
                    searchScopesHelp, maximum: Configuration.maximumSearchScopes),
                "sortDescriptors": .object([
                    "type": .string("array"),
                    "description": .string(
                        """
                        Order of the matches, most significant first, at most \
                        \(Configuration.maximumSortDescriptors). Each entry is an attribute \
                        name and a direction. Ties come in Spotlight's own order.
                        """),
                    "maxItems": .int(Configuration.maximumSortDescriptors),
                    "items": .object([
                        "type": .string("object"),
                        "properties": .object([
                            "key": string("Attribute name, such as kMDItemFSContentChangeDate."),
                            "ascending": .object([
                                "type": .string("boolean"),
                                "description": .string("True for smallest or earliest first."),
                                "default": .bool(true),
                            ]),
                        ]),
                        "required": .array([.string("key")]),
                        "additionalProperties": .bool(false),
                    ]),
                ]),
                "attributes": strings(
                    """
                    Attribute names whose values are returned with each path, at most \
                    \(Configuration.maximumAttributes). Default: \
                    \(Configuration.defaultAttributes.joined(separator: ", ")). An empty \
                    list returns paths only.
                    """, maximum: Configuration.maximumAttributes),
                "timeout_seconds": timeout,
                "limit": limit(
                    "files", range: Configuration.queryLimitRange,
                    default: Configuration.defaultQueryLimit),
                "offset": offset,
            ], required: ["predicate"]),
        annotations: readOnly, effect: .read, on: "file")

    static let valueLists = Tool(
        name: valueListsName,
        title: "Summarise Spotlight values",
        description: """
            Runs a Spotlight metadata query (NSMetadataQuery) and returns, for each attribute \
            asked for, the distinct values found among the matches and how many matches have \
            each (valueListAttributes, valueLists). It reads no file contents. Collecting \
            value lists uses markedly more memory than a plain query. The predicate is Spotlight's query string: \
            \(predicateHelp)

            Returns the folders searched, the number of matches, then one row per attribute and value with its \
            count, in the order of valueListAttributes, then by count descending, then by \
            value; \(Configuration.defaultRowLimit) rows a page, at most \
            \(Configuration.rowLimitRange.upperBound).

            Refuses a predicate that is not valid query syntax, an attribute name Spotlight's \
            schema does not have, and a search scope macOS does not let this server open.
            """,
        inputSchema: object(
            properties: [
                "predicate": string(predicateHelp),
                "valueListAttributes": strings(
                    """
                    Attribute names to summarise, such as kMDItemContentType, at most \
                    \(Configuration.maximumValueListAttributes).
                    """, maximum: Configuration.maximumValueListAttributes),
                "searchScopes": strings(
                    searchScopesHelp, maximum: Configuration.maximumSearchScopes),
                "timeout_seconds": timeout,
                "limit": limit(
                    "rows", range: Configuration.rowLimitRange,
                    default: Configuration.defaultRowLimit),
                "offset": offset,
            ], required: ["predicate", "valueListAttributes"]),
        annotations: readOnly, effect: .read, on: "folder")

    static let groups = Tool(
        name: groupsName,
        title: "Group Spotlight results",
        description: """
            Runs a Spotlight metadata query (NSMetadataQuery) and returns the matches grouped \
            by attributes, one level per attribute in order (groupingAttributes, \
            groupedResults, subgroups). It reads no file contents. The predicate is \
            Spotlight's query string: \(predicateHelp)

            Returns the folders searched, the number of matches, then the groups depth first, each as its \
            attribute, its value, its resultCount and its number of subgroups, indented by \
            level; each level is ordered by resultCount descending, then by value; \
            \(Configuration.defaultRowLimit) groups a page, at most \
            \(Configuration.rowLimitRange.upperBound).

            Refuses a predicate that is not valid query syntax, an attribute name Spotlight's \
            schema does not have, and a search scope macOS does not let this server open.
            """,
        inputSchema: object(
            properties: [
                "predicate": string(predicateHelp),
                "groupingAttributes": strings(
                    """
                    Attribute names to group by, outermost first, such as kMDItemContentType, \
                    at most \(Configuration.maximumGroupingAttributes).
                    """, maximum: Configuration.maximumGroupingAttributes),
                "searchScopes": strings(
                    searchScopesHelp, maximum: Configuration.maximumSearchScopes),
                "timeout_seconds": timeout,
                "limit": limit(
                    "groups", range: Configuration.rowLimitRange,
                    default: Configuration.defaultRowLimit),
                "offset": offset,
            ], required: ["predicate", "groupingAttributes"]),
        annotations: readOnly, effect: .read, on: "folder")

    static let getItem = Tool(
        name: getItemName,
        title: "Get Spotlight metadata of a file",
        description: """
            Reads the Spotlight metadata of one file or folder through NSMetadataItem: the \
            value of each attribute asked for, or of every attribute the item has. It reads \
            no file contents: kMDItemTextContent is searchable but is never returned.

            Returns the path, then one line per attribute with its value, in the order asked \
            or, when none was asked, by name; \(Configuration.defaultWindow) characters from \
            character_offset.

            Refuses a path macOS does not let this server open and an attribute name Spotlight's \
            schema does not have.
            """,
        inputSchema: object(
            properties: [
                "path": string(
                    """
                    Absolute path of the file or folder, or one starting with ~, inside ~/Desktop, \
                    ~/Documents, ~/Downloads or ~/Code.
                    """),
                "attributes": strings(
                    """
                    Attribute names to return, at most \(Configuration.maximumAttributes). \
                    Omit for every attribute the item has.
                    """, maximum: Configuration.maximumAttributes),
                "character_offset": integer(
                    "Number of characters of the result to skip.",
                    minimum: Configuration.characterOffsetRange.lowerBound,
                    maximum: Configuration.characterOffsetRange.upperBound, default: 0),
                "max_characters": integer(
                    "Characters returned from character_offset.",
                    minimum: Configuration.windowRange.lowerBound,
                    maximum: Configuration.windowRange.upperBound,
                    default: Configuration.defaultWindow),
            ], required: ["path"]),
        annotations: readOnly, effect: .read, on: "file")

    static let listAttributes = Tool(
        name: listAttributesName,
        title: "List Spotlight attributes",
        description: """
            Lists the metadata attributes in Spotlight's schema (MDSchemaCopyAllAttributes), \
            or those it shows for one content type (MDSchemaCopyAttributesForContentType), \
            with each one's localised display name and description. It reads no file \
            metadata and opens no folder.

            Returns one entry per attribute: its name, its display name, whether it is \
            multi-valued, and its description; ordered by name for the whole schema and in \
            Spotlight's own order for a content type; \(Configuration.defaultRowLimit) \
            entries a page, at most \(Configuration.rowLimitRange.upperBound).
            """,
        inputSchema: object(properties: [
            "contentType": string(
                """
                A content type identifier such as public.image or com.adobe.pdf. Omit for \
                the whole schema. Only the type itself is read, not the types it conforms to.
                """),
            "limit": limit(
                "attributes", range: Configuration.rowLimitRange,
                default: Configuration.defaultRowLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "attribute")
}
