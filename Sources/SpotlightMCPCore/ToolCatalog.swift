import Foundation

public enum ToolCatalog {

    public static let statusName = "spotlight_status"
    public static let queryName = "spotlight_query"
    public static let valueListsName = "spotlight_query_value_lists"
    public static let groupsName = "spotlight_query_groups"
    public static let getItemName = "spotlight_get_item"
    public static let listAttributesName = "spotlight_list_attributes"

    public static let all = [
        ChosenFolders.tool(prefix: "spotlight"),
        status, query, valueLists, groups, getItem, listAttributes,
    ]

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

    private static func strings(_ description: String, maximum: Int, default def: [String]? = nil) -> Value {
        var schema: [String: Value] = [
            "type": .string("array"), "description": .string(description),
            "items": .object(["type": .string("string")]), "maxItems": .int(maximum),
        ]
        if let def { schema["default"] = .array(def.map { .string($0) }) }
        return .object(schema)
    }

    private static let predicateHelp = "Spotlight metadata query string."

    private static let searchScopesHelp = "Folders to search; omitted, every chosen folder."

    private static let timeout = integer(
        "Seconds Spotlight may take to gather results.",
        minimum: Configuration.timeoutSecondsRange.lowerBound,
        maximum: Configuration.timeoutSecondsRange.upperBound,
        default: Configuration.defaultTimeoutSeconds)

    private static let offset = integer(
        "Rows to skip.",
        minimum: Configuration.offsetRange.lowerBound,
        maximum: Configuration.offsetRange.upperBound, default: 0)

    private static func limit(_ things: String, range: ClosedRange<Int>, default def: Int) -> Value {
        integer(
            "\(things) to return.", minimum: range.lowerBound,
            maximum: range.upperBound, default: def)
    }

    private static let readOnly = Tool.Annotations(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)

    static let status = Tool(
        name: statusName,
        title: "Spotlight folders and permissions",
        description: "Shows the folders the person chose for this server, and the path of its program file.",
        inputSchema: object(properties: [:]),
        annotations: readOnly, effect: .read, on: "folder")

    static let query = Tool(
        name: queryName,
        title: "Query Spotlight",
        description: "Finds files in Spotlight's index that match a metadata predicate, with chosen attributes of each.",
        inputSchema: object(
            properties: [
                "predicate": string(predicateHelp),
                "searchScopes": strings(
                    searchScopesHelp, maximum: Configuration.maximumSearchScopes),
                "sortDescriptors": .object([
                    "type": .string("array"),
                    "description": .string("Sort keys, most significant first."),
                    "maxItems": .int(Configuration.maximumSortDescriptors),
                    "items": .object([
                        "type": .string("object"),
                        "properties": .object([
                            "key": string("Attribute name to sort by."),
                            "ascending": .object([
                                "type": .string("boolean"),
                                "description": .string("Smallest or earliest first."),
                                "default": .bool(true),
                            ]),
                        ]),
                        "required": .array([.string("key")]),
                        "additionalProperties": .bool(false),
                    ]),
                ]),
                "attributes": strings(
                    "Attribute names whose values come back with each path; an empty list gives paths only.",
                    maximum: Configuration.maximumAttributes, default: Configuration.defaultAttributes),
                "timeout_seconds": timeout,
                "limit": limit(
                    "Files", range: Configuration.queryLimitRange,
                    default: Configuration.defaultQueryLimit),
                "offset": offset,
            ], required: ["predicate"]),
        annotations: readOnly, effect: .read, on: "file")

    static let valueLists = Tool(
        name: valueListsName,
        title: "Summarise Spotlight values",
        description: "Counts the distinct values of chosen attributes among the files that match a Spotlight predicate.",
        inputSchema: object(
            properties: [
                "predicate": string(predicateHelp),
                "valueListAttributes": strings(
                    "Attribute names to summarise.", maximum: Configuration.maximumValueListAttributes),
                "searchScopes": strings(
                    searchScopesHelp, maximum: Configuration.maximumSearchScopes),
                "timeout_seconds": timeout,
                "limit": limit(
                    "Rows", range: Configuration.rowLimitRange,
                    default: Configuration.defaultRowLimit),
                "offset": offset,
            ], required: ["predicate", "valueListAttributes"]),
        annotations: readOnly, effect: .read, on: "folder")

    static let groups = Tool(
        name: groupsName,
        title: "Group Spotlight results",
        description: "Groups the files that match a Spotlight predicate by chosen attributes, outermost first.",
        inputSchema: object(
            properties: [
                "predicate": string(predicateHelp),
                "groupingAttributes": strings(
                    "Attribute names to group by, outermost first.",
                    maximum: Configuration.maximumGroupingAttributes),
                "searchScopes": strings(
                    searchScopesHelp, maximum: Configuration.maximumSearchScopes),
                "timeout_seconds": timeout,
                "limit": limit(
                    "Groups", range: Configuration.rowLimitRange,
                    default: Configuration.defaultRowLimit),
                "offset": offset,
            ], required: ["predicate", "groupingAttributes"]),
        annotations: readOnly, effect: .read, on: "folder")

    static let getItem = Tool(
        name: getItemName,
        title: "Get Spotlight metadata of a file",
        description: "Reads Spotlight's metadata attributes of one file or folder.",
        inputSchema: object(
            properties: [
                "path": string("File or folder to read."),
                "attributes": strings(
                    "Attribute names to read; omitted, every attribute the item has.",
                    maximum: Configuration.maximumAttributes),
                "character_offset": integer(
                    "Characters to skip.",
                    minimum: Configuration.characterOffsetRange.lowerBound,
                    maximum: Configuration.characterOffsetRange.upperBound, default: 0),
                "max_characters": integer(
                    "Characters to return.",
                    minimum: Configuration.windowRange.lowerBound,
                    maximum: Configuration.windowRange.upperBound,
                    default: Configuration.defaultWindow),
            ], required: ["path"]),
        annotations: readOnly, effect: .read, on: "file")

    static let listAttributes = Tool(
        name: listAttributesName,
        title: "List Spotlight attributes",
        description: "Lists the metadata attributes in Spotlight's schema, or those of one content type.",
        inputSchema: object(properties: [
            "contentType": string("Content type identifier; omitted, the whole schema."),
            "limit": limit(
                "Attributes", range: Configuration.rowLimitRange,
                default: Configuration.defaultRowLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "attribute")
}
