import Foundation

public struct SpotlightTools: ToolHandler {
    private let store: any SpotlightStore
    private let format: Format
    private let timeout: Duration
    private let folders: ChosenFolders

    public init(
        store: any SpotlightStore,
        folders: ChosenFolders = .shared,
        calendar: Calendar = .current,
        timeout: Duration = SpotlightTools.defaultTimeout
    ) {
        self.timeout = timeout
        self.store = store
        self.format = Format(calendar: calendar, folders: folders)
        self.folders = folders
    }

    public static let defaultTimeout = Duration.seconds(170)

    private struct Rendered: Sendable {
        let text: String
        let objects: [TouchedObject]
        var count: Int?
    }

    private struct Failed: Error {
        let error: any Error
        let objects: [TouchedObject]
    }

    public func handle(_ parameters: ToolCall) async -> ToolOutput {
        let started = ContinuousClock.now
        let trail = FinderAlias.Trail()
        let outcome = await FinderAlias.$trail.withValue(trail) {
            await ToolStandard.$noticesAddedLater.withValue({ trail.notices }) {
                await Deadline.run(within: timeout) {
                    do {
                        return Result<Rendered, any Error>.success(try await run(parameters))
                    } catch {
                        return .failure(error)
                    }
                }
            }
        }
        switch outcome {
        case .success(let rendered)?:
            return ToolOutput(
                text: ToolStandard.withNotices(trail.notices, rendered.text), objects: rendered.objects,
                count: rendered.count)
        case .failure(let error)?:
            let failed = error as? Failed
            return failure(
                failed?.error ?? error, tool: parameters.name, since: started, objects: failed?.objects ?? [],
                notices: trail.notices)
        case nil:
            return failure(
                ToolError.timedOut(
                    seconds: Int(timeout.components.seconds),
                    advice: Self.timeoutAdvice(for: parameters.name)),
                tool: parameters.name, since: started, objects: [], notices: trail.notices)
        }
    }

    private func failure(
        _ error: any Error, tool: String, since started: ContinuousClock.Instant, objects: [TouchedObject],
        notices: [String]
    ) -> ToolOutput {
        Diagnostics.toolFailed(tool, error: error, since: started)
        let reported = error as? ToolError ?? ToolError.storeFailure(error.localizedDescription)
        return ToolOutput(
            failure: Diagnostics.kind(of: reported), text: ToolStandard.withNotices(notices, reported.message),
            objects: objects)
    }

    private func run(_ parameters: ToolCall) async throws -> Rendered {
        let arguments = Arguments(parameters.arguments)

        guard let tool = ToolCatalog.all.first(where: { $0.name == parameters.name }) else {
            throw ToolError.unknownTool(parameters.name)
        }
        try arguments.refuseUnknown(allowed: ToolCatalog.argumentNames(of: tool))

        switch parameters.name {
        case ToolCatalog.statusName: return status()
        case ToolCatalog.queryName: return try await query(arguments)
        case ToolCatalog.valueListsName: return try await valueLists(arguments)
        case ToolCatalog.groupsName: return try await groups(arguments)
        case ToolCatalog.getItemName: return try getItem(arguments)
        default: return try listAttributes(arguments)
        }
    }

    static func timeoutAdvice(for tool: String) -> String {
        "Narrow the predicate or searchScopes, or lower timeout_seconds, then try again."
    }

    private func status() -> Rendered {
        Rendered(text: format.status(binaryPath: Self.binaryPath), objects: [])
    }

    private func absolute(_ raw: String, argument: String, followingLast: Bool) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ToolError.badArgument(name: argument, reason: "it is empty") }
        let expanded = UserHome.expandingTilde(in: trimmed)
        guard expanded.hasPrefix("/") else {
            throw ToolError.badArgument(
                name: argument,
                reason: "'\(ToolStandard.echo(trimmed))' is not absolute. Give a full path, or one starting with ~")
        }
        return store.canonicalise(try followingAliases(expanded, includingLast: followingLast))
    }

    private func followingAliases(_ path: String, includingLast: Bool) throws -> String {
        let standardised = URL(fileURLWithPath: path).standardizedFileURL.path
        do {
            let followed = try FinderAlias.following(
                standardised, includingLast: includingLast, isReadable: folders.holdsReadable)
            return followed == standardised ? path : followed
        } catch let problem as FinderAlias.Problem {
            throw ToolError.aliasNotFollowed(problem)
        }
    }

    private func requireReachable(_ path: String) throws {
        guard folders.contains(path) else { throw refused(path) }
        switch store.probe(path) {
        case .reachable: return
        case .missing: throw ToolError.notFound(path: path)
        case .macOSRefused: throw refused(path)
        case .modeRefused: throw ToolError.filePermissionRefused(path: path)
        }
    }

    private func refused(_ path: String) -> ToolError {
        .macOSRefused(reason: folders.refusal(path: path, prefix: "spotlight"))
    }

    private func plan(_ arguments: Arguments) throws -> SearchPlan {
        let named = try arguments.stringList("searchScopes", maximum: Configuration.maximumSearchScopes) ?? []
        if !named.isEmpty {
            var paths: [String] = []
            for entry in named {
                let path = try absolute(entry, argument: "searchScopes", followingLast: true)
                if !paths.contains(path) { paths.append(path) }
            }
            for path in paths { try requireReachable(path) }
            return SearchPlan(searched: paths, skipped: [])
        }
        var searched: [String] = []
        var skipped: [SkippedFolder] = []
        let chosen = folders.paths
        guard !chosen.isEmpty else { throw ToolError.noFolderChosen }
        for path in chosen {
            let state = store.probe(path)
            if state == .reachable { searched.append(path) } else { skipped.append(SkippedFolder(path: path, state: state)) }
        }
        guard !searched.isEmpty else {
            throw ToolError.nothingToSearch(reasons: format.skippedLines(skipped))
        }
        return SearchPlan(searched: searched, skipped: skipped)
    }

    private func folderObjects(_ plan: SearchPlan) -> [TouchedObject] {
        plan.searched.map { TouchedObject(name: FilePathName.of($0), identifier: $0) }
    }

    private func queryScope(_ arguments: Arguments) throws -> (scope: QueryScope, plan: SearchPlan) {
        let predicate = try arguments.requiredString("predicate")
        guard store.isValidQuery(predicate) else { throw ToolError.malformedQuery(predicate) }
        let seconds = try arguments.int(
            "timeout_seconds", default: Configuration.defaultTimeoutSeconds,
            in: Configuration.timeoutSecondsRange)
        let plan = try plan(arguments)
        return (
            QueryScope(predicate: predicate, searchScopes: plan.searched, deadline: TimeInterval(seconds)), plan
        )
    }

    private func known(_ names: [String], argument: String) throws -> [String] {
        for name in names where name == NSMetadataItemTextContentKey {
            throw ToolError.badArgument(
                name: argument,
                reason: "\(name) can be searched in a predicate but is never returned")
        }
        for name in names where !store.knowsAttribute(name) {
            throw ToolError.unknownAttribute(argument: argument, name: name)
        }
        return names
    }

    private func required(
        _ argument: String, maximum: Int, _ arguments: Arguments
    ) throws -> [String] {
        guard let names = try arguments.stringList(argument, maximum: maximum), !names.isEmpty
        else {
            throw ToolError.badArgument(name: argument, reason: "at least one attribute name is required")
        }
        return try known(names, argument: argument)
    }

    private func query(_ arguments: Arguments) async throws -> Rendered {
        let (queryScope, plan) = try queryScope(arguments)
        let sortDescriptors =
            try arguments.sortDescriptors(
                "sortDescriptors", maximum: Configuration.maximumSortDescriptors) ?? []
        _ = try known(sortDescriptors.map(\.key), argument: "sortDescriptors")
        let attributes = try known(
            try arguments.stringList("attributes", maximum: Configuration.maximumAttributes)
                ?? Configuration.defaultAttributes,
            argument: "attributes")
        let paging = try arguments.page(
            defaultLimit: Configuration.defaultQueryLimit, limits: Configuration.queryLimitRange)

        let request = ResultsRequest(
            scope: queryScope, sortDescriptors: sortDescriptors, attributes: attributes,
            limit: paging.limit, offset: paging.offset)
        let page = try await store.query(request)
        let rendered = format.queryResults(page, request: request, plan: plan, notices: arguments.notices)
        return Rendered(
            text: rendered.text,
            objects: rendered.shown.map { TouchedObject(name: FilePathName.of($0), identifier: $0) })
    }

    private func valueLists(_ arguments: Arguments) async throws -> Rendered {
        let (queryScope, plan) = try queryScope(arguments)
        let attributes = try required(
            "valueListAttributes", maximum: Configuration.maximumValueListAttributes, arguments)
        let paging = try arguments.page(
            defaultLimit: Configuration.defaultRowLimit, limits: Configuration.rowLimitRange)
        let outcome = try await store.valueLists(
            ValueListsRequest(scope: queryScope, valueListAttributes: attributes))
        return Rendered(
            text: format.valueLists(
                outcome, plan: plan, offset: paging.offset, limit: paging.limit, notices: arguments.notices),
            objects: folderObjects(plan))
    }

    private func groups(_ arguments: Arguments) async throws -> Rendered {
        let (queryScope, plan) = try queryScope(arguments)
        let attributes = try required(
            "groupingAttributes", maximum: Configuration.maximumGroupingAttributes, arguments)
        let paging = try arguments.page(
            defaultLimit: Configuration.defaultRowLimit, limits: Configuration.rowLimitRange)
        let outcome = try await store.groups(
            GroupsRequest(scope: queryScope, groupingAttributes: attributes))
        return Rendered(
            text: format.groups(
                outcome, plan: plan, offset: paging.offset, limit: paging.limit, notices: arguments.notices),
            objects: folderObjects(plan))
    }

    private func getItem(_ arguments: Arguments) throws -> Rendered {
        let path = try absolute(
            try arguments.requiredString("path"), argument: "path", followingLast: false)
        let object = TouchedObject(name: FilePathName.of(path), identifier: path)
        do {
            try requireReachable(path)
            let names = try arguments.stringList("attributes", maximum: Configuration.maximumAttributes)
                .flatMap { $0.isEmpty ? nil : $0 }
                .map { try known($0, argument: "attributes") }
            let characterOffset = try arguments.int(
                "character_offset", default: 0, in: Configuration.characterOffsetRange)
            let maximum = try arguments.int(
                "max_characters", default: Configuration.defaultWindow, in: Configuration.windowRange)
            guard let record = try store.item(atPath: path, attributes: names)
            else { throw ToolError.noMetadata(path: path) }
            return Rendered(
                text: format.item(
                    record, characterOffset: characterOffset, maxCharacters: maximum,
                    notices: arguments.notices),
                objects: [object])
        } catch {
            throw Failed(error: error, objects: [object])
        }
    }

    private func listAttributes(_ arguments: Arguments) throws -> Rendered {
        let contentType = try arguments.optionalString("contentType")
        let paging = try arguments.page(
            defaultLimit: Configuration.defaultRowLimit, limits: Configuration.rowLimitRange)
        let rendered = format.attributes(
            try store.schema(contentType: contentType), contentType: contentType,
            offset: paging.offset, limit: paging.limit, notices: arguments.notices)
        return Rendered(text: rendered.text, objects: [], count: rendered.count)
    }

    static var binaryPath: String {
        CommandLine.arguments.first.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
            ?? "(unknown)"
    }
}

enum FilePathName {
    static func of(_ path: String) -> String { URL(fileURLWithPath: path).lastPathComponent }
}

extension ChosenFolders {
    func holdsReadable(_ path: String) -> Bool {
        contains(URL(fileURLWithPath: path).resolvingSymlinksInPath().path) && FinderAlias.processCanRead(path)
    }
}
