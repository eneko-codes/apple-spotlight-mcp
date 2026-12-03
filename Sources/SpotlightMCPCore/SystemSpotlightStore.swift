import Foundation

/// The only file in this repository that touches the real disk.
///
/// Everything above the `SpotlightStore` seam is proven against an in-memory scope. This
/// is the part that cannot be, so it is kept as thin as it can be: no policy, no
/// formatting, no decisions about what is allowed — those all happen above, and by the
/// time a `ScopedPath` reaches any method here it has already passed the allow-list.
public struct SystemSpotlightStore: SpotlightStore {

    /// Computed rather than stored: `FileManager` is not `Sendable`, so it cannot be
    /// held by a type that is. The shared instance is the only one documented as safe
    /// to use from several threads, and nothing here ever wanted a different one.
    private var fileManager: FileManager { .default }

    public init() {}

    // MARK: - Resolution

    /// Standardises away `.` and `..`, and resolves every symlink.
    ///
    /// A missing leaf is normal enough to tolerate, so it walks up to the deepest ancestor
    /// that does exist, canonicalises that, and re-appends the components below it.
    /// Canonicalising only what exists is what stops a symlinked parent from hiding the
    /// real destination from the scope check.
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

    // MARK: - Status

    public func probe(_ path: String) -> RootState {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: path, isDirectory: &isDirectory) else {
            return .missing
        }
        guard isDirectory.boolValue else {
            return fileManager.isReadableFile(atPath: path) ? .reachable : .notPermitted
        }
        // The only honest test of a TCC-protected folder is to open it: the path exists
        // and is perfectly visible, and the refusal only arrives on the first open. Opening
        // reads no entry, however large the folder.
        guard let directory = opendir(path) else {
            return errno == EACCES || errno == EPERM ? .notPermitted : .missing
        }
        closedir(directory)
        return .reachable
    }

    public func indexState(scope: String) async -> IndexState {
        // Matches anything with a name, which is everything Spotlight has. The question
        // is whether the index answers for this folder at all, not what is in it, so the
        // query stops at its first result.
        //
        // It gets the same deadline as a search. "Enumerate everything" is a broader,
        // slower gathering pass than a narrow indexed lookup, and a shorter wait reported
        // `.empty` for folders whose indexed content a real search then found. Format
        // still presents the answer as a coarse canary rather than proof, because a fresh
        // live query can under-report on its first gathering pass for reasons no deadline
        // rules out.
        do {
            let outcome = try await SpotlightRunner.gather(
                predicate: Self.everything, scopes: [scope], sortDescriptors: [], offset: 0,
                limit: 0, deadline: Self.gatheringDeadline, stopAtFirstResult: true)
            if outcome.total > 0 { return .responding }
            return outcome.timedOut ? .timedOut : .empty
        } catch {
            return .failed
        }
    }

    // MARK: - Reads

    public func search(_ query: SpotlightQuery) async throws -> SearchPage {
        var clauses: [NSPredicate] = []
        if let name = query.nameContains {
            clauses.append(NSPredicate(format: "%K CONTAINS[cd] %@", NSMetadataItemFSNameKey, name))
        }
        if let text = query.textContains {
            clauses.append(
                NSPredicate(format: "%K CONTAINS[cd] %@", NSMetadataItemTextContentKey, text))
        }
        if let kind = query.kind {
            clauses.append(NSPredicate(format: "%K CONTAINS[cd] %@", NSMetadataItemKindKey, kind))
        }
        if let type = query.contentType {
            // The type *tree* rather than the exact type, so "public.image" matches a PNG
            // and a HEIC. There is no NSMetadataItem constant for it; the raw Spotlight
            // attribute name is the API.
            clauses.append(NSPredicate(format: "kMDItemContentTypeTree == %@", type))
        }
        if let tag = query.tag {
            clauses.append(NSPredicate(format: "kMDItemUserTags == %@", tag))
        }
        if let after = query.modifiedAfter {
            clauses.append(
                NSPredicate(
                    format: "%K >= %@", NSMetadataItemFSContentChangeDateKey, after as NSDate))
        }
        if let before = query.modifiedBefore {
            clauses.append(
                NSPredicate(
                    format: "%K < %@", NSMetadataItemFSContentChangeDateKey, before as NSDate))
        }
        if let minimum = query.minimumSizeBytes {
            clauses.append(
                NSPredicate(format: "%K >= %ld", NSMetadataItemFSSizeKey, minimum))
        }
        if let maximum = query.maximumSizeBytes {
            clauses.append(
                NSPredicate(format: "%K <= %ld", NSMetadataItemFSSizeKey, maximum))
        }

        // A search narrowed by its folder alone has no clause; Spotlight is then asked for
        // everything in that folder.
        let outcome = try await SpotlightRunner.gather(
            predicate: clauses.isEmpty
                ? Self.everything : NSCompoundPredicate(andPredicateWithSubpredicates: clauses),
            scopes: query.scopes,
            sortDescriptors: Self.sortDescriptors(for: query.sort),
            offset: query.offset, limit: query.limit, deadline: Self.gatheringDeadline)

        return SearchPage(results: outcome.rows, total: outcome.total, timedOut: outcome.timedOut)
    }

    // MARK: - Helpers

    /// Every item with a name, which is every item Spotlight has.
    private static var everything: NSPredicate {
        NSPredicate(format: "%K LIKE %@", NSMetadataItemFSNameKey, "*")
    }

    /// Seconds Spotlight is given to finish gathering. Well inside `ToolStandard.timeLimit`,
    /// and inside the tool-level deadline, so that a slow volume is reported as partial
    /// results here rather than as an abandoned call.
    static let gatheringDeadline: TimeInterval = 20

    /// The path is always the last key, so no two matches tie.
    static func sortDescriptors(for sort: SearchSort) -> [NSSortDescriptor] {
        let primary: NSSortDescriptor =
            switch sort {
            case .modified:
                NSSortDescriptor(key: NSMetadataItemFSContentChangeDateKey, ascending: false)
            case .created:
                NSSortDescriptor(key: NSMetadataItemFSCreationDateKey, ascending: false)
            case .name: NSSortDescriptor(key: NSMetadataItemFSNameKey, ascending: true)
            case .size: NSSortDescriptor(key: NSMetadataItemFSSizeKey, ascending: false)
            }
        return [primary, NSSortDescriptor(key: NSMetadataItemPathKey, ascending: true)]
    }
}
