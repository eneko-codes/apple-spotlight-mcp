import CoreServices
import Foundation

public struct SystemSpotlightStore: SpotlightStore {

    private var fileManager: FileManager { .default }

    public init() {}

    public func canonicalise(_ path: String) -> String {
        let standardised = URL(fileURLWithPath: path).standardizedFileURL
        if fileManager.fileExists(atPath: standardised.path) {
            return standardised.resolvingSymlinksInPath().path
        }

        var missing: [String] = []
        var ancestor = standardised
        while ancestor.path != "/" {
            missing.append(ancestor.lastPathComponent)
            ancestor = ancestor.deletingLastPathComponent()
            if fileManager.fileExists(atPath: ancestor.path) {
                return missing.reversed().reduce(ancestor.resolvingSymlinksInPath()) {
                    $0.appendingPathComponent($1)
                }.path
            }
        }
        return standardised.path
    }

    public func probe(_ path: String) -> FolderState {
        let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            switch errno {
            case ENOENT, ENOTDIR: return .missing
            case EACCES: return .modeRefused
            default: return .macOSRefused
            }
        }
        close(descriptor)
        return .reachable
    }

    public func isValidQuery(_ predicate: String) -> Bool { Self.isValid(predicate) }

    static func isValid(_ predicate: String) -> Bool {
        MDQueryCreate(kCFAllocatorDefault, predicate as CFString, nil, nil) != nil
    }

    public func knowsAttribute(_ name: String) -> Bool {
        name == NSMetadataQueryResultContentRelevanceAttribute
            || MDSchemaCopyMetaAttributesForAttribute(name as CFString) != nil
    }

    public func query(_ request: ResultsRequest) async throws -> ResultsPage {
        let gathered = try await SpotlightRunner.gather(
            scope: request.scope, sortDescriptors: request.sortDescriptors,
            extraction: .results(
                attributes: request.attributes, offset: request.offset, limit: request.limit))
        return ResultsPage(
            rows: gathered.rows, resultCount: gathered.resultCount, timedOut: gathered.timedOut)
    }

    public func valueLists(_ request: ValueListsRequest) async throws -> ValueListsOutcome {
        let gathered = try await SpotlightRunner.gather(
            scope: request.scope, sortDescriptors: [],
            extraction: .valueLists(request.valueListAttributes))
        return ValueListsOutcome(
            tuples: gathered.tuples, resultCount: gathered.resultCount,
            timedOut: gathered.timedOut, truncated: gathered.truncated)
    }

    public func groups(_ request: GroupsRequest) async throws -> GroupsOutcome {
        let gathered = try await SpotlightRunner.gather(
            scope: request.scope, sortDescriptors: [],
            extraction: .groups(request.groupingAttributes))
        return GroupsOutcome(
            rows: gathered.groups, resultCount: gathered.resultCount, timedOut: gathered.timedOut,
            truncated: gathered.truncated)
    }

    public func item(atPath path: String, attributes: [String]?) throws -> ItemRecord? {
        guard let item = NSMetadataItem(url: URL(fileURLWithPath: path)),
            !item.attributes.isEmpty
        else { return nil }
        let names = attributes ?? item.attributes.sorted()
        return ItemRecord(path: path, values: SpotlightRunner.values(of: item, attributes: names))
    }

    public func schema(contentType: String?) throws -> SchemaOutcome {
        var known = true
        let names: [String]
        if let contentType {
            let entry = MDSchemaCopyAttributesForContentType(contentType as CFString) as? [String: Any]
            let listed = entry?[kMDAttributeDisplayValues as String] as? [String]
            known = listed != nil
            names = listed ?? []
        } else {
            names = (MDSchemaCopyAllAttributes() as? [String] ?? []).sorted()
        }
        let attributes = names.map { name -> AttributeInfo in
            let meta = MDSchemaCopyMetaAttributesForAttribute(name as CFString) as? [String: Any]
            return AttributeInfo(
                name: name,
                displayName: MDSchemaCopyDisplayNameForAttribute(name as CFString) as String?,
                displayDescription: MDSchemaCopyDisplayDescriptionForAttribute(name as CFString)
                    as String?,
                isMultiValued: meta?[kMDAttributeMultiValued as String] as? Bool)
        }
        return SchemaOutcome(attributes: attributes, contentTypeKnown: known)
    }
}
