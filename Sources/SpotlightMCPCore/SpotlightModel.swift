import Foundation

/// Value types crossing the store seam. Nothing here imports a filesystem or Spotlight
/// API, which is what lets the tests build a scope in memory.

// `ScopedPath` deliberately lives in PathScope.swift: its initialiser is fileprivate, so
// that file is the only place in the module able to mint one.

// MARK: - Spotlight

/// Every filter mirrors a Spotlight attribute. Nothing here is computed: if the index
/// does not store it, it is not a filter.
public enum SearchSort: String, Sendable, Equatable, CaseIterable {
    case modified, created, name, size

    /// The order is stated to the caller, and every one ends on the path, so that two
    /// matches never tie and a second page starts exactly where the first ended.
    public var summary: String {
        switch self {
        case .modified: "most recently modified first"
        case .created: "most recently created first"
        case .name: "by name, A to Z"
        case .size: "largest first"
        }
    }
}

public struct SpotlightQuery: Sendable, Equatable {
    public var nameContains: String?
    public var textContains: String?
    /// `kMDItemKind`, the localised description Finder shows ("PDF Document").
    public var kind: String?
    /// A UTI matched against `kMDItemContentTypeTree`, so `public.image` finds a PNG.
    public var contentType: String?
    public var modifiedAfter: Date?
    /// Exclusive: the first instant after the range the caller asked for.
    public var modifiedBefore: Date?
    public var minimumSizeBytes: Int?
    public var maximumSizeBytes: Int?
    public var tag: String?
    /// Folders to search within. Always non-empty by the time it reaches the store: the
    /// read roots are substituted when the caller names none, so a query can never
    /// widen to the whole disk.
    public var scopes: [String] = []
    public var sort: SearchSort = .modified
    public var limit: Int = Configuration.defaultSearchLimit
    public var offset: Int = 0

    public init() {}

    /// True when no attribute narrows the query. A search may still be narrowed by its
    /// folder alone, which lives in `scopes`.
    public var isEmpty: Bool {
        nameContains == nil && textContains == nil && kind == nil && contentType == nil
            && modifiedAfter == nil && modifiedBefore == nil && minimumSizeBytes == nil
            && maximumSizeBytes == nil && tag == nil
    }
}

public struct SearchHit: Sendable, Equatable {
    public let path: String
    public let sizeBytes: Int
    public let modifiedAt: Date?
    public let kindDescription: String?

    public init(path: String, sizeBytes: Int, modifiedAt: Date?, kindDescription: String?) {
        self.path = path
        self.sizeBytes = sizeBytes
        self.modifiedAt = modifiedAt
        self.kindDescription = kindDescription
    }
}

public struct SearchPage: Sendable, Equatable {
    public let results: [SearchHit]
    public let total: Int
    /// True when Spotlight had not finished gathering at the deadline: `results` and
    /// `total` are then only what had arrived, and the answer must say so.
    public let timedOut: Bool

    public init(results: [SearchHit], total: Int, timedOut: Bool = false) {
        self.results = results
        self.total = total
        self.timedOut = timedOut
    }
}

// MARK: - Status

/// What one configured root is actually worth right now. There is no API that asks TCC
/// "may I read this folder?", so the only honest answer comes from trying.
public enum RootState: String, Sendable, Equatable {
    case reachable
    case missing
    /// The path is there and macOS refused. This is the TCC denial, and the one the
    /// status message has to explain how to fix.
    case notPermitted
    /// The configured root is not an absolute path, so it names no folder at all and is
    /// left out of every search.
    case notAbsolute
}

public struct RootProbe: Sendable, Equatable {
    public let path: String
    public let state: RootState
    /// Set when the configured root does not canonicalise to itself — a symlinked root
    /// silently governs a different subtree than the one that was typed.
    public let canonicalPath: String?
    /// Whether Spotlight answers for this root. Only a reachable root is asked.
    public var index: IndexState

    public init(
        path: String, state: RootState, canonicalPath: String? = nil,
        index: IndexState = .notAsked
    ) {
        self.path = path
        self.state = state
        self.canonicalPath = canonicalPath
        self.index = index
    }

    /// The folder a search of this root covers.
    public var searchPath: String { canonicalPath ?? path }
}

/// Result of a bounded probe query against Spotlight for one root. `spotlight_search` is
/// worthless where the index is off, and the failure mode is an empty result set that
/// looks like "no matches", so it is measured rather than assumed.
public enum IndexState: String, Sendable, Equatable {
    case responding
    case empty
    case timedOut = "timed out"
    /// Spotlight refused to start the query at all.
    case failed
    /// The root is not reachable or not absolute, so there is no folder to ask about.
    case notAsked = "not asked"
}
