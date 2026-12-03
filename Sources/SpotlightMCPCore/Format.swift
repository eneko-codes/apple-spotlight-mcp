import Foundation

/// Plain-text rendering of every tool result.
public struct Format: Sendable {
    let calendar: Calendar

    public init(calendar: Calendar) {
        self.calendar = calendar
    }

    // MARK: Helpers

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

    /// Binary units, because that is what the Finder's Get Info shows for a file and a
    /// mismatch between the two is the kind of thing that costs half an hour.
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

    /// Collapses a multi-line value onto one line, so the one-row-per-file contract that
    /// makes a listing scannable survives a filename containing a newline — which is
    /// legal on APFS and does happen.
    static func oneLine(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// The first `Configuration.fewNames` of `names`, then a count of the rest.
    static func someOf(_ names: [String]) -> String {
        let few = Configuration.fewNames
        return names.prefix(few).joined(separator: ", ")
            + (names.count > few ? " and \(names.count - few) more" : "")
    }

    // MARK: Search

    /// One page of matches. The notices go first, then the header, then one block per
    /// match. `page.results` may hold more rows than one result may carry, so the rows
    /// shown are halved until the text fits and the notice says where the next page starts.
    public func searchResults(_ page: SearchPage, query: SpotlightQuery, notices: [String])
        -> String
    {
        let scope = Self.someOf(query.scopes)
        var header =
            page.timedOut
            ? "Spotlight: partial results"
            : "Spotlight: \(page.total) match\(page.total == 1 ? "" : "es")"
        header += "\n  scope: \(scope)"
        header += "\n  order: \(query.sort.summary), then by path"

        return ToolStandard.fitting(page.results.count) { size in
            let shown = Array(page.results.prefix(size))
            var lines = notices
            if page.timedOut {
                lines.append(
                    Notice.partial(
                        after: page.total, things: "matches",
                        narrowBy: "folder, name_contains, kind or another filter"))
            }
            // After a deadline the total is only what had arrived, so only "more exist" is
            // known, and only when this page did not reach the end of it.
            let position =
                page.timedOut
                ? (query.offset + shown.count < page.total
                    ? Notice.page(offset: query.offset, count: shown.count, total: nil, things: "matches")
                    : nil)
                : Notice.page(
                    offset: query.offset, count: shown.count, total: page.total, things: "matches")
            if let position { lines.append(position) }

            guard !shown.isEmpty else {
                guard page.total == 0 else {
                    return ToolStandard.withNotices(lines, header)
                }
                return ToolStandard.withNotices(
                    lines,
                    header + """


                          (no matches)

                          Spotlight answers from its index, so a file it has not indexed is
                          invisible here however plainly it exists.
                        """)
            }
            return ToolStandard.withNotices(
                lines, ([header, ""] + shown.map(row)).joined(separator: "\n"))
        }
    }

    private func row(_ hit: SearchHit) -> String {
        var text = "  " + Self.oneLine(hit.path)
        var facts = [Self.bytes(hit.sizeBytes)]
        if let modified = hit.modifiedAt {
            facts.append(DateParsing.timestamp(modified, calendar: calendar))
        }
        if let kind = hit.kindDescription { facts.append(Self.oneLine(kind)) }
        text += "\n      " + facts.joined(separator: " · ")
        return text
    }

    // MARK: Status

    /// One page of the configured roots: each with what macOS allows and whether Spotlight
    /// answers for it, then a caveat for each kind of trouble, naming its folders.
    public func status(probes: [RootProbe], total: Int, binaryPath: String) -> String {
        let headline =
            total == 0
            ? "Spotlight scope: NOTHING configured — this server can see no files."
            : "Spotlight scope: \(total) read root(s)."

        var text = headline + "\n\n"
        text += Self.block([
            ("binary", binaryPath),
            ("process", "pid \(ProcessInfo.processInfo.processIdentifier)"),
            ("time zone", calendar.timeZone.identifier),
        ])

        text += "\n\nReadable folders:\n"
        if total == 0 {
            text += "  (none configured — nothing is reachable)"
        } else if probes.isEmpty {
            text += "  (none on this page)"
        } else {
            text += probes.map { probe in
                var line = "  \(probe.path) — \(probe.state.rawValue), spotlight \(probe.index.rawValue)"
                if let canonical = probe.canonicalPath { line += "\n      resolves to \(canonical)" }
                return line
            }.joined(separator: "\n")
        }

        func folders(_ include: (RootProbe) -> Bool) -> [String] {
            probes.filter(include).map(\.path)
        }

        let refused = folders { $0.state == .notPermitted }
        if !refused.isEmpty {
            text += """


                macOS refuses \(Self.someOf(refused)). That is a system permission, not this
                server's allow-list:
                  System Settings → Privacy & Security → Files and Folders → enable the folders
                  under "apple-spotlight-mcp"
                Anywhere outside Desktop, Documents, Downloads, removable volumes and network
                volumes needs Full Disk Access instead, which is granted by hand and never
                prompts.
                """
        }

        let relative = folders { $0.state == .notAbsolute }
        if !relative.isEmpty {
            text += """


                Not absolute paths, so they name no folder and are left out of every search: \
                \(Self.someOf(relative)). Choose the folders again in Claude Desktop → Settings → \
                Extensions → Spotlight.
                """
        }

        let failed = folders { $0.index == .failed }
        if !failed.isEmpty {
            text += """


                Spotlight refused to start a query for \(Self.someOf(failed)), so \
                spotlight_search will fail there too until it does.
                """
        }

        let quiet = folders { $0.index == .empty || $0.index == .timedOut }
        if !quiet.isEmpty {
            text += """


                Spotlight returned nothing, or took longer than this check waits, for \
                \(Self.someOf(quiet)). That can mean an unindexed volume or one excluded in \
                Spotlight's privacy list — but this is a fast, narrow canary query, not \
                spotlight_search itself, and it has been caught under-reporting a folder that \
                a real search then answered correctly: a fresh live query's first gathering \
                pass does not always surface everything immediately. Treat this as a reason \
                to double-check, never as proof that spotlight_search will find nothing — try \
                the real search before concluding the folder is unreachable.
                """
        }
        return text
    }
}
