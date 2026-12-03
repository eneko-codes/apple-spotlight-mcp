import Foundation

/// Routes a `tools/call` to the store and renders the answer.
///
/// Never touches the disk directly — everything goes through `SpotlightStore`, which is
/// what lets the tests drive every branch below against an in-memory scope with no real
/// files and no TCC grant.
///
/// The one path argument, `folder`, is turned into a `ScopedPath` by `PathScope.resolve`
/// before it is used; with no folder, the search covers the canonical read roots.
public struct SpotlightTools: ToolHandler {
    private let store: any SpotlightStore
    private let scope: PathScope
    private let calendar: Calendar
    private let format: Format
    private let timeout: Duration

    public init(
        store: any SpotlightStore,
        configuration: Configuration = Configuration(),
        calendar: Calendar = .current,
        timeout: Duration = SpotlightTools.defaultTimeout
    ) {
        self.timeout = timeout
        self.store = store
        self.calendar = calendar
        self.format = Format(calendar: calendar)
        self.scope = PathScope(configuration: configuration, store: store)
    }

    /// Spotlight's own gathering deadline (`SystemSpotlightStore.gatheringDeadline`) reports
    /// partial results. This is the backstop above it, for work that never
    /// comes back at all, and it stays inside `ToolStandard.timeLimit`.
    public static let defaultTimeout = Duration.seconds(60)

    public func handle(_ parameters: ToolCall) async -> ToolOutput {
        let started = ContinuousClock.now
        let outcome = await Deadline.run(within: timeout) {
            do {
                return Result<String, any Error>.success(try await run(parameters))
            } catch {
                return .failure(error)
            }
        }
        switch outcome {
        case .success(let text)?:
            return ToolOutput(text: text, isError: false)
        case .failure(let error)?:
            return failure(error, tool: parameters.name, since: started)
        case nil:
            return failure(
                ToolError.timedOut(
                    seconds: Int(timeout.components.seconds),
                    advice: Self.timeoutAdvice(for: parameters.name)),
                tool: parameters.name, since: started)
        }
    }

    private func failure(
        _ error: any Error, tool: String, since started: ContinuousClock.Instant
    ) -> ToolOutput {
        Diagnostics.toolFailed(tool, error: error, since: started)
        let message =
            (error as? ToolError)?.message
            ?? ToolError.storeFailure(error.localizedDescription).message
        return ToolOutput(text: message, isError: true)
    }

    private func run(_ parameters: ToolCall) async throws -> String {
        let arguments = Arguments(parameters.arguments, calendar: calendar)

        switch parameters.name {
        case ToolCatalog.statusName:
            try arguments.refuseUnknown(allowed: ToolCatalog.argumentNames(of: ToolCatalog.status))
            return try await status(arguments)

        case ToolCatalog.searchName:
            try arguments.refuseUnknown(allowed: ToolCatalog.argumentNames(of: ToolCatalog.search))
            return try await search(arguments)

        default:
            throw ToolError.unknownTool(parameters.name)
        }
    }

    /// What to do after a call of `tool` ran out of time.
    static func timeoutAdvice(for tool: String) -> String {
        switch tool {
        case ToolCatalog.statusName:
            "Ask for fewer folders with limit, then try again: each folder on the page is "
                + "asked about separately."
        default:
            "Narrow the search with another filter or a smaller folder, then try again. "
                + "spotlight_status says whether Spotlight is answering at all."
        }
    }

    /// One page of the configured roots. Only the roots on the page are probed, and every
    /// reachable one gets its own index query, all run side by side so the page takes one
    /// gathering deadline, not one per folder.
    private func status(_ arguments: Arguments) async throws -> String {
        let page = try arguments.page(
            defaultLimit: Configuration.defaultStatusLimit, limits: Configuration.statusLimitRange)
        var probes = scope.probeRoots(offset: page.offset, limit: page.limit)
        let states = await withTaskGroup(of: (Int, IndexState).self) { group in
            for (position, probe) in probes.enumerated() where probe.state == .reachable {
                let folder = probe.searchPath
                group.addTask { (position, await store.indexState(scope: folder)) }
            }
            var states: [Int: IndexState] = [:]
            for await (position, state) in group { states[position] = state }
            return states
        }
        for (position, state) in states { probes[position].index = state }

        let total = scope.configuredRootCount
        return ToolStandard.fitting(probes.count) { size in
            let shown = Array(probes.prefix(size))
            let position = Notice.page(
                offset: page.offset, count: shown.count, total: total, things: "folders")
            return ToolStandard.withNotices(
                arguments.notices + [position].compactMap { $0 },
                format.status(probes: shown, total: total, binaryPath: Self.binaryPath))
        }
    }

    /// The stretch of time a search covers. `modifiedBefore` is the first instant past it,
    /// because `to_date` is included: a plain day runs to the end of that day, and a time
    /// covers the minute or second it was written to.
    private func modifiedRange(from: ParsedDate?, to: ParsedDate?) throws -> (Date?, Date?) {
        let upper = to.map { to -> Date in
            if to.isDateOnly { return calendar.date(byAdding: .day, value: 1, to: to.date) ?? to.date }
            return to.date.addingTimeInterval(to.isMinutePrecision ? 60 : 1)
        }
        if let from, let upper, upper <= from.date {
            throw ToolError.rangeEndsBeforeItStarts(from: "from_date", to: "to_date")
        }
        return (from?.date, upper)
    }

    private func search(_ arguments: Arguments) async throws -> String {
        guard scope.hasReadRoots else { throw ToolError.noReadRootsConfigured }

        var query = SpotlightQuery()
        query.nameContains = try arguments.optionalString("name_contains")
        query.textContains = try arguments.optionalString("text_contains")
        query.kind = try arguments.optionalString("kind")
        query.contentType = try arguments.optionalString("content_type")
        query.tag = try arguments.optionalString("tag")
        (query.modifiedAfter, query.modifiedBefore) = try modifiedRange(
            from: try arguments.optionalDate("from_date"), to: try arguments.optionalDate("to_date"))
        query.minimumSizeBytes = try arguments.optionalInt("min_size", in: Configuration.sizeRange)
        query.maximumSizeBytes = try arguments.optionalInt("max_size", in: Configuration.sizeRange)
        if let minimum = query.minimumSizeBytes, let maximum = query.maximumSizeBytes,
            minimum > maximum
        {
            throw ToolError.badArgument(
                name: "min_size", reason: "it is larger than max_size, so no file can match")
        }
        query.sort = SearchSort(
            rawValue: try arguments.choice(
                "sort", among: SearchSort.allCases.map(\.rawValue), default: SearchSort.modified.rawValue))!

        // A named folder is scope-checked; an unnamed one falls back to every read root, so
        // a search can never widen past the allow-list.
        let folder = try arguments.optionalString("folder")

        // An unfiltered query returns everything in every read root in arbitrary order,
        // which is never what was meant and is expensive to produce before it can be
        // discarded. A folder is a filter of its own.
        guard !query.isEmpty || folder != nil else { throw ToolError.emptySearch }

        query.scopes = try folder.map { [try scope.resolve($0, argument: "folder").path] } ?? scope.searchScopes

        let paging = try arguments.page(
            defaultLimit: Configuration.defaultSearchLimit, limits: Configuration.searchLimitRange)
        query.limit = paging.limit
        query.offset = paging.offset

        return format.searchResults(
            try await store.search(query), query: query, notices: arguments.notices)
    }

    static var binaryPath: String {
        CommandLine.arguments.first.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
            ?? "(unknown)"
    }
}
