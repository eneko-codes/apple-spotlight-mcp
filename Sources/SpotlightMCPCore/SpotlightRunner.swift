import Foundation

enum SpotlightRunner {

    enum Extraction: Sendable {
        case results(attributes: [String], offset: Int, limit: Int)
        case valueLists([String])
        case groups([String])
    }

    struct Gathered: Sendable {
        var resultCount = 0
        var timedOut = false
        var rows: [ResultRow] = []
        var tuples: [ValueTuple] = []
        var groups: [GroupRow] = []
        var truncated = false
    }

    static func gather(
        scope: QueryScope, sortDescriptors: [SortKey], extraction: Extraction
    ) async throws -> Gathered {
        guard !scope.searchScopes.isEmpty else {
            throw ToolError.storeFailure("a query without a search scope was refused")
        }
        guard SystemSpotlightStore.isValid(scope.predicate) else {
            throw ToolError.malformedQuery(scope.predicate)
        }

        let outcome: Gathered? = await withCheckedContinuation { continuation in
            Task { @MainActor in
                QueryRun(
                    scope: scope, sortDescriptors: sortDescriptors, extraction: extraction,
                    continuation: continuation
                ).start()
            }
        }
        guard let outcome else {
            throw ToolError.storeFailure("Spotlight did not start the query")
        }
        return outcome
    }

    @MainActor
    private final class QueryRun {
        private let query = NSMetadataQuery()
        private let extraction: Extraction
        private let deadline: TimeInterval
        private var continuation: CheckedContinuation<Gathered?, Never>?
        private var observer: (any NSObjectProtocol)?
        private var timer: DispatchWorkItem?

        init(
            scope: QueryScope, sortDescriptors: [SortKey], extraction: Extraction,
            continuation: CheckedContinuation<Gathered?, Never>
        ) {
            query.predicate = NSPredicate(fromMetadataQueryString: scope.predicate)
            query.sortDescriptors =
                sortDescriptors.map { NSSortDescriptor(key: $0.key, ascending: $0.ascending) }
            query.searchScopes = scope.searchScopes.map { URL(fileURLWithPath: $0) }
            switch extraction {
            case .results: break
            case .valueLists(let attributes): query.valueListAttributes = attributes
            case .groups(let attributes): query.groupingAttributes = attributes
            }
            self.extraction = extraction
            self.deadline = scope.deadline
            self.continuation = continuation
        }

        func start() {
            observer = NotificationCenter.default.addObserver(
                forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main
            ) { _ in MainActor.assumeIsolated { self.complete(timedOut: false) } }
            let timer = DispatchWorkItem {
                MainActor.assumeIsolated { self.complete(timedOut: true) }
            }
            self.timer = timer
            DispatchQueue.main.asyncAfter(deadline: .now() + deadline, execute: timer)
            guard query.start() else { return complete(timedOut: nil) }
        }

        private func complete(timedOut: Bool?) {
            guard let continuation else { return }
            self.continuation = nil
            timer?.cancel()
            timer = nil
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            query.stop()
            guard let timedOut else { return continuation.resume(returning: nil) }

            var gathered = Gathered(resultCount: query.resultCount, timedOut: timedOut)
            switch extraction {
            case .results(let attributes, let offset, let limit):
                gathered.rows = rows(attributes: attributes, offset: offset, limit: limit)
            case .valueLists(let attributes):
                let all = tuples(attributes: attributes)
                gathered.truncated = all.count > Configuration.maximumSummaryRows
                gathered.tuples = Array(all.prefix(Configuration.maximumSummaryRows))
            case .groups:
                let all = Self.flatten(query.groupedResults, depth: 0)
                gathered.truncated = all.count > Configuration.maximumSummaryRows
                gathered.groups = Array(all.prefix(Configuration.maximumSummaryRows))
            }
            continuation.resume(returning: gathered)
        }

        private func rows(attributes: [String], offset: Int, limit: Int) -> [ResultRow] {
            let total = query.resultCount
            guard limit > 0, offset < total else { return [] }
            var rows: [ResultRow] = []
            for index in offset..<min(offset + limit, total) {
                guard let item = query.result(at: index) as? NSMetadataItem else { continue }
                rows.append(
                    ResultRow(
                        path: item.value(forAttribute: NSMetadataItemPathKey) as? String ?? "",
                        values: SpotlightRunner.values(of: item, attributes: attributes)))
            }
            return rows
        }

        private func tuples(attributes: [String]) -> [ValueTuple] {
            let lists = query.valueLists
            return attributes.flatMap { attribute -> [ValueTuple] in
                (lists[attribute] ?? []).map {
                    ValueTuple(
                        attribute: attribute, value: $0.value.map(MetadataValue.init),
                        count: $0.count)
                }.sorted(by: Self.ordered)
            }
        }

        private static func ordered(_ left: ValueTuple, _ right: ValueTuple) -> Bool {
            if left.count != right.count { return left.count > right.count }
            return String(describing: left.value) < String(describing: right.value)
        }

        private static func flatten(_ groups: [NSMetadataQueryResultGroup], depth: Int)
            -> [GroupRow]
        {
            let rows = groups.map { group in
                (
                    row: GroupRow(
                        depth: depth, attribute: group.attribute,
                        value: MetadataValue(group.value), resultCount: group.resultCount,
                        subgroupCount: group.subgroups?.count ?? 0),
                    group: group
                )
            }.sorted {
                if $0.row.resultCount != $1.row.resultCount {
                    return $0.row.resultCount > $1.row.resultCount
                }
                return String(describing: $0.row.value) < String(describing: $1.row.value)
            }
            return rows.flatMap { [$0.row] + flatten($0.group.subgroups ?? [], depth: depth + 1) }
        }
    }

    static func values(of item: NSMetadataItem, attributes: [String]) -> [AttributeValue] {
        attributes.map { name in
            AttributeValue(
                name: name, value: item.value(forAttribute: name).map(MetadataValue.init))
        }
    }
}
