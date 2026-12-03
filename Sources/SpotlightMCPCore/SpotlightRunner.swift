import Foundation

/// Runs one `NSMetadataQuery` and returns its results.
///
/// `NSMetadataQuery` is a live, notification-driven object: it must be started on a
/// run loop, it keeps updating after the first pass, and it never guarantees it will
/// finish. None of that suits a request/response tool, so this wraps one query into a
/// single `await` that either returns a page or reports that it gave up.
///
/// Sits below the `SpotlightStore` seam. Nothing here is reachable from the tool tests,
/// which is why it does as little as possible: build the query, wait for the gathering
/// pass, read the rows, stop.
enum SpotlightRunner {

    struct Outcome: Sendable {
        let rows: [SearchHit]
        /// Matches found in total, which can exceed `rows.count` when a page was asked
        /// for. It is what lets a truncated answer say what it withheld.
        let total: Int
        /// True when the deadline passed before Spotlight finished gathering. The rows
        /// are then whatever had arrived, and the caller must say so rather than
        /// presenting a partial answer as complete.
        let timedOut: Bool
    }

    /// - Parameter deadline: seconds to wait for the gathering pass. Spotlight can stall
    ///   indefinitely on an unindexed or network volume, and a tool call that never
    ///   returns is worse than one that admits it timed out.
    /// - Parameter stopAtFirstResult: stop as soon as a gathering-progress notification
    ///   reports any result, for a caller that only needs to know whether there is one.
    ///   `total` is then a lower bound, not the count.
    static func gather(
        predicate: NSPredicate,
        scopes: [String],
        sortDescriptors: [NSSortDescriptor],
        offset: Int,
        limit: Int,
        deadline: TimeInterval,
        stopAtFirstResult: Bool = false
    ) async throws -> Outcome {
        // NSPredicate and NSSortDescriptor are not Sendable, and both have to cross onto
        // the main actor below. They are safe to hand over here because the caller builds
        // them, passes them in and never touches them again — this function is the only
        // owner from now on. The compiler cannot see that, hence the annotation.
        nonisolated(unsafe) let predicate = predicate
        nonisolated(unsafe) let sortDescriptors = sortDescriptors

        let outcome: Outcome? = await withCheckedContinuation { continuation in
            // The query and its observers are driven from the main actor because
            // NSMetadataQuery posts its notifications on the main queue and does nothing
            // at all without it running.
            Task { @MainActor in
                QueryRun(
                    predicate: predicate, scopes: scopes, sortDescriptors: sortDescriptors,
                    offset: offset, limit: limit, stopAtFirstResult: stopAtFirstResult,
                    continuation: continuation
                ).start(deadline: deadline)
            }
        }
        guard let outcome else {
            throw ToolError.storeFailure("Spotlight did not start the query")
        }
        return outcome
    }

    /// One query from start to answer. Isolated to the main actor, so every callback that
    /// touches it — the notifications, the deadline, the completion — runs on the main
    /// queue one at a time, and `finished` needs no lock. A main-actor class is Sendable,
    /// which is what lets the notification and timer closures hold it.
    @MainActor
    private final class QueryRun {
        private let query = NSMetadataQuery()
        private let offset: Int
        private let limit: Int
        private let stopAtFirstResult: Bool
        private var continuation: CheckedContinuation<Outcome?, Never>?
        private var observers: [any NSObjectProtocol] = []

        init(
            predicate: NSPredicate, scopes: [String], sortDescriptors: [NSSortDescriptor],
            offset: Int, limit: Int, stopAtFirstResult: Bool,
            continuation: CheckedContinuation<Outcome?, Never>
        ) {
            query.predicate = predicate
            query.sortDescriptors = sortDescriptors
            query.searchScopes = scopes.map { URL(fileURLWithPath: $0) }
            self.offset = offset
            self.limit = limit
            self.stopAtFirstResult = stopAtFirstResult
            self.continuation = continuation
        }

        /// The notifications are posted on the main queue (`queue: .main`), so asserting
        /// main-actor isolation inside their handlers states a fact; `assumeIsolated` traps
        /// rather than continue if it were ever false.
        func start(deadline: TimeInterval) {
            observers.append(
                NotificationCenter.default.addObserver(
                    forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main
                ) { _ in MainActor.assumeIsolated { self.complete(timedOut: false) } })
            if stopAtFirstResult {
                // Progress is posted in batches, once a second by default; a shorter
                // interval lets the first result end the wait sooner.
                query.notificationBatchingInterval = 0.1
                observers.append(
                    NotificationCenter.default.addObserver(
                        forName: .NSMetadataQueryGatheringProgress, object: query, queue: .main
                    ) { _ in
                        MainActor.assumeIsolated {
                            if self.query.resultCount > 0 { self.complete(timedOut: false) }
                        }
                    })
            }
            // A dispatch timer on the main queue, like the notifications, so the same
            // isolation assertion holds for it.
            DispatchQueue.main.asyncAfter(deadline: .now() + deadline) {
                MainActor.assumeIsolated { self.complete(timedOut: true) }
            }
            guard query.start() else { return complete(timedOut: nil) }
        }

        /// `timedOut` is `nil` when the query never started. Only the first call answers:
        /// the deadline and the notifications race, and resuming a continuation twice is a
        /// crash. The query is stopped before its rows are read, so they cannot change
        /// under a caller that has already been handed an answer.
        private func complete(timedOut: Bool?) {
            guard let continuation else { return }
            self.continuation = nil
            for observer in observers { NotificationCenter.default.removeObserver(observer) }
            observers = []
            query.stop()
            guard let timedOut else { return continuation.resume(returning: nil) }

            let total = query.resultCount
            var rows: [SearchHit] = []
            if limit > 0, offset < total {
                for index in offset..<min(offset + limit, total) {
                    guard let item = query.result(at: index) as? NSMetadataItem else { continue }
                    rows.append(SpotlightRunner.hit(from: item))
                }
            }
            continuation.resume(returning: Outcome(rows: rows, total: total, timedOut: timedOut))
        }
    }

    /// Reads the four attributes a search result reports. Anything more belongs to a
    /// stat-style tool over one path, which is a different server's job.
    fileprivate static func hit(from item: NSMetadataItem) -> SearchHit {
        SearchHit(
            path: item.value(forAttribute: NSMetadataItemPathKey) as? String ?? "",
            sizeBytes: (item.value(forAttribute: NSMetadataItemFSSizeKey) as? NSNumber)?.intValue
                ?? 0,
            modifiedAt: item.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date,
            kindDescription: item.value(forAttribute: NSMetadataItemKindKey) as? String)
    }
}
