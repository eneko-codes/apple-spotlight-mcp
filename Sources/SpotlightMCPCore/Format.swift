import Foundation

public struct Format: Sendable {
    let calendar: Calendar
    let folders: [ReachableFolder]

    public init(calendar: Calendar, folders: [ReachableFolder] = Folders.reachable()) {
        self.calendar = calendar
        self.folders = folders
    }

    func skippedLines(_ skipped: [SkippedFolder]) -> [String] {
        skipped.map { folder in
            let name = Folders.containing(folder.path, in: folders).map(Folders.shortName) ?? folder.path
            switch folder.state {
            case .reachable: return "\(name) was searched."
            case .missing: return "\(name) does not exist."
            case .modeRefused: return "\(name): its own permissions do not let this account read it."
            case .macOSRefused:
                let steps = Folders.containing(folder.path, in: folders).map { Folders.grantSteps(for: $0) } ?? "it is outside the folders this server can reach"
                return "\(name): macOS refuses this server access; \(steps)."
            }
        }
    }

    func named(_ path: String) -> String {
        folders.first { $0.path == path }.map(Folders.shortName) ?? path
    }

    func searchedLine(_ plan: SearchPlan) -> String {
        "\n  searched: " + Self.someOf(plan.searched.map(named))
    }

    func skippedNotices(_ plan: SearchPlan) -> [String] {
        plan.skipped.isEmpty ? [] : ["Not searched: " + skippedLines(plan.skipped).joined(separator: " ")]
    }

    static func pad(_ text: String, to width: Int) -> String {
        let shortfall = width - text.count
        return shortfall > 0 ? text + String(repeating: " ", count: shortfall) : text
    }

    static func block(_ rows: [(String, String?)]) -> String {
        let present = rows.compactMap { label, value -> (String, String)? in
            guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return nil }
            return (label, value)
        }
        guard let width = present.map(\.0.count).max() else { return "" }
        let indent = String(repeating: " ", count: width + 3)
        return present.map { label, value in
            let wrapped = value.split(separator: "\n", omittingEmptySubsequences: false)
                .joined(separator: "\n" + indent)
            return "  \(pad(label, to: width)) \(wrapped)"
        }.joined(separator: "\n")
    }

    public static func bytes(_ count: Int) -> String {
        guard count >= 1024 else { return "\(count) B" }
        let units = ["KB", "MB", "GB", "TB"]
        var value = Double(count) / 1024
        var unit = 0
        while value >= 1024, unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        return String(format: value < 10 ? "%.1f %@" : "%.0f %@", value, units[unit])
    }

    static func oneLine(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    static func someOf(_ names: [String]) -> String {
        let few = Configuration.fewNames
        return names.prefix(few).joined(separator: ", ")
            + (names.count > few ? " and \(names.count - few) more" : "")
    }

    static func aliasFields(_ path: String) -> [String] {
        FinderAlias.fields(forItemAt: path).map { "\($0.key) = \(oneLine($0.value))" }
    }

    func value(_ value: MetadataValue?) -> String {
        guard let value else { return "(none)" }
        switch value {
        case .text(let text): return Self.oneLine(text)
        case .number(let number): return number
        case .flag(let flag): return flag ? "true" : "false"
        case .date(let date): return Timestamp.render(date, calendar: calendar)
        case .bytes(let count): return "<\(count) bytes of data>"
        case .unsupported(let type): return "<\(type)>"
        case .absent: return "(none)"
        case .list(let items):
            return "[" + items.map { self.value($0) }.joined(separator: ", ") + "]"
        }
    }

    static func clip(_ text: String, to width: Int) -> (text: String, clipped: Bool) {
        text.count > width ? (String(text.prefix(width)) + "…", true) : (text, false)
    }

    public func queryResults(
        _ page: ResultsPage, request: ResultsRequest, plan: SearchPlan, notices: [String]
    ) -> (text: String, shown: [String]) {
        var header =
            page.timedOut
            ? "Spotlight: partial results, \(page.resultCount) gathered"
            : "Spotlight: resultCount \(page.resultCount)"
        header += searchedLine(plan)
        header += "\n  order: \(Self.order(request.sortDescriptors))"

        var shown: [String] = []
        let text = ToolStandard.fitting(page.rows.count) { size in
            let taken = Array(page.rows.prefix(size))
            let kept = taken
            shown = kept.map(\.path)
            var clipped = false
            let lines = kept.map { row -> String in
                var text = "  " + Self.oneLine(row.path)
                for field in Self.aliasFields(row.path) { text += "\n      \(field)" }
                for attribute in row.values {
                    let cut = Self.clip(self.value(attribute.value), to: Configuration.valueWidth)
                    clipped = clipped || cut.clipped
                    text += "\n      \(attribute.name) = \(cut.text)"
                }
                return text
            }

            var all = notices + skippedNotices(plan)
            if page.timedOut {
                all.append(
                    Notice.partial(
                        after: page.resultCount, things: "matches",
                        narrowBy: "predicate or searchScopes"))
                all.append("Offsets into a partial result are not stable between calls.")
            }
            let reachedEnd = request.offset + taken.count >= page.resultCount
            let position =
                page.timedOut
                ? (reachedEnd
                    ? nil
                    : Notice.page(
                        offset: request.offset, count: taken.count, total: nil, things: "matches"))
                : Notice.page(
                    offset: request.offset, count: taken.count, total: page.resultCount,
                    things: "matches")
            if let position { all.append(position) }
            if clipped {
                all.append(
                    Notice.clipped(
                        field: "A value", width: Configuration.valueWidth,
                        tool: ToolCatalog.getItemName))
            }

            guard !lines.isEmpty else {
                guard page.resultCount == 0 else {
                    return ToolStandard.withNotices(all, header)
                }
                return ToolStandard.withNotices(all, header + "\n\n  (no matches)" + Self.emptyCaveat)
            }
            return ToolStandard.withNotices(all, ([header, ""] + lines).joined(separator: "\n"))
        }
        return (text, shown)
    }

    static func order(_ sortDescriptors: [SortKey]) -> String {
        guard !sortDescriptors.isEmpty else { return "Spotlight's own order" }
        return sortDescriptors.map { "\($0.key) \($0.ascending ? "ascending" : "descending")" }
            .joined(separator: ", ") + ", then Spotlight's own order"
    }

    static let emptyCaveat = """


          An empty result does not prove that no such file exists. Spotlight answers from its index, so a file it has not indexed (written moments ago, excluded, on a network volume) is invisible, and so is the text inside a scanned PDF, which has no text layer, or inside an iCloud file that is not downloaded, so a kMDItemTextContent search cannot find them. It gives no result and no error for a folder macOS refuses this server, and only the folders on the searched line were open when the call began.
        """

    public func valueLists(
        _ outcome: ValueListsOutcome, plan: SearchPlan, offset: Int, limit: Int,
        notices: [String]
    ) -> String {
        var header =
            outcome.timedOut
            ? "Spotlight value lists: partial, \(outcome.resultCount) results gathered"
            : "Spotlight value lists over \(outcome.resultCount) results"
        header += searchedLine(plan)
        header += "\n  order: by attribute as asked, then count descending, then value"

        var all = notices + skippedNotices(plan)
        if outcome.timedOut {
            all.append(
                Notice.partial(
                    after: outcome.resultCount, things: "matches",
                    narrowBy: "predicate or searchScopes"))
        }
        if outcome.truncated {
            all.append(
                Notice.scanStopped(
                    after: Configuration.maximumSummaryRows, things: "values",
                    narrowBy: "predicate or searchScopes"))
        }
        return ToolStandard.page(
            of: outcome.tuples, limit: limit, offset: offset, things: "values", notices: all
        ) { tuples in
            guard !tuples.isEmpty else { return header + "\n\n  (no values)" + Self.emptyCaveat }
            let lines = tuples.map { tuple in
                "  \(tuple.attribute) = \(self.value(tuple.value)) (count \(tuple.count))"
            }
            return ([header, ""] + lines).joined(separator: "\n")
        }
    }

    public func groups(
        _ outcome: GroupsOutcome, plan: SearchPlan, offset: Int, limit: Int, notices: [String]
    ) -> String {
        var header =
            outcome.timedOut
            ? "Spotlight groups: partial, \(outcome.resultCount) results gathered"
            : "Spotlight groups over \(outcome.resultCount) results"
        header += searchedLine(plan)
        header += "\n  order: depth first, each level by resultCount descending, then value"

        var all = notices + skippedNotices(plan)
        if outcome.timedOut {
            all.append(
                Notice.partial(
                    after: outcome.resultCount, things: "matches",
                    narrowBy: "predicate or searchScopes"))
        }
        if outcome.truncated {
            all.append(
                Notice.scanStopped(
                    after: Configuration.maximumSummaryRows, things: "groups",
                    narrowBy: "predicate or searchScopes"))
        }
        return ToolStandard.page(
            of: outcome.rows, limit: limit, offset: offset, things: "groups", notices: all
        ) { rows in
            guard !rows.isEmpty else { return header + "\n\n  (no groups)" + Self.emptyCaveat }
            let lines = rows.map { row in
                let indent = String(repeating: "  ", count: row.depth)
                return "  \(indent)\(row.attribute) = \(self.value(row.value)) (resultCount \(row.resultCount), subgroups \(row.subgroupCount))"
            }
            return ([header, ""] + lines).joined(separator: "\n")
        }
    }

    public func item(_ record: ItemRecord, characterOffset: Int, maxCharacters: Int, notices: [String])
        -> String
    {
        let lines = record.values.map { "  \($0.name) = \(value($0.value))" }
        let alias = Self.aliasFields(record.path).map { "  \($0)" }
        let text = ([record.path, ""] + alias + lines).joined(separator: "\n")
        let window = ToolStandard.window(
            of: text, characterOffset: characterOffset, maxCharacters: maxCharacters)
        return ToolStandard.withNotices(notices + [window.notice].compactMap { $0 }, window.text)
    }

    public func attributes(
        _ outcome: SchemaOutcome, contentType: String?, offset: Int, limit: Int, notices: [String]
    ) -> (text: String, count: Int) {
        if let contentType, !outcome.contentTypeKnown {
            return (
                ToolStandard.withNotices(
                    notices,
                    "Spotlight's schema does not know the content type '\(ToolStandard.echo(contentType))'."), 0
            )
        }
        let header =
            contentType.map { "Attributes Spotlight's schema lists for \(ToolStandard.echo($0))" }
            ?? "Every attribute in Spotlight's schema"
        var count = 0
        let page = ToolStandard.page(
            of: outcome.attributes, limit: limit, offset: offset, things: "attributes",
            notices: []
        ) { attributes in
            count = attributes.count
            let lines = attributes.map { info -> String in
                var text = "  \(info.name)"
                var facts: [String] = []
                if let name = info.displayName { facts.append(Self.oneLine(name)) }
                if info.isMultiValued == true { facts.append("multi-valued") }
                if !facts.isEmpty { text += " — " + facts.joined(separator: ", ") }
                if let description = info.displayDescription {
                    text += "\n      " + Self.oneLine(description)
                }
                return text
            }
            return ([header, ""] + (lines.isEmpty ? ["  (none)"] : lines)).joined(separator: "\n")
        }
        return (ToolStandard.withNotices(notices, page), count)
    }

    public func status(binaryPath: String) -> String {
        var text = "Spotlight scope: this server reads \(Folders.summary(folders)), fixed by the App Sandbox, and nothing else.\n\n"
        text += Self.block([
            ("binary", binaryPath),
            ("process", "pid \(ProcessInfo.processInfo.processIdentifier)"),
            ("time zone", calendar.timeZone.identifier),
        ])
        text += "\n\nFolders:\n"
        text += folders.map { folder in
            "  \(folder.path) — read only\(folder.isProtectedByPrivacy ? ", macOS asks for permission on first use" : ", macOS asks for no permission")"
        }.joined(separator: "\n")
        text += """


            Nothing was opened to produce this text, so it shows no permission dialog and cannot say whether \
            macOS lets this server into a folder. A query opens each folder it searches and says on its \
            searched line which were open; if macOS refuses one, open System Settings → Privacy & Security → \
            Files & Folders → apple-spotlight-mcp and turn the folder on (add the server with + if it is not \
            listed). It takes effect at once. Before macOS 27.3 that list cannot be edited, and the only way is \
            Full Disk Access, which is the whole disk.
            """
        return text
    }
}
