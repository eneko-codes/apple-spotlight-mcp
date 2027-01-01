import AppKit
import Foundation
import Security
import Synchronization

public final class ChosenFolders: Sendable {
    public static let shared = ChosenFolders(
        file: URL.applicationSupportDirectory.appending(path: "chosen-folders.plist"),
        canWrite: entitlement("com.apple.security.files.user-selected.read-write"))

    public static let toolSuffix = "_choose_folder"

    struct Choice: Equatable {
        let path: String?
        let bookmark: Data
    }

    private struct State {
        var choices: [Choice] = []
        var granted: [String: URL] = [:]
        var modified: Date?
        var panelIsOpen = false
    }

    public enum Answer: Sendable, Equatable {
        case chosen([String])
        case cancelled
        case alreadyOpen
        case failed(String)
    }

    public let canWrite: Bool
    private let file: URL
    private let state = Mutex(State())

    public init(file: URL, canWrite: Bool) {
        self.file = file
        self.canWrite = canWrite
    }

    public init(paths: [String], canWrite: Bool) {
        self.file = URL.temporaryDirectory.appending(path: "no-chosen-folders-\(UUID().uuidString).plist")
        self.canWrite = canWrite
        state.withLock { $0.choices = paths.map { Choice(path: $0, bookmark: Data()) } }
    }

    public var paths: [String] { state.withLock { $0.choices.compactMap(\.path) } }

    public var destination: URL? { paths.last.map { URL(filePath: $0, directoryHint: .isDirectory) } }

    public func contains(_ path: String) -> Bool {
        paths.contains { path == $0 || path.hasPrefix($0 == "/" ? "/" : $0 + "/") }
    }

    public func refresh() {
        let modified = try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        state.withLock { state in
            guard let modified, modified != state.modified else { return }
            state.modified = modified
            guard let data = try? Data(contentsOf: file),
                let bookmarks = try? PropertyListDecoder().decode([Data].self, from: data)
            else { return }
            state.choices = bookmarks.map { Choice(path: Self.open($0, granted: &state.granted), bookmark: $0) }
        }
    }

    private static func open(_ bookmark: Data, granted: inout [String: URL]) -> String? {
        var isStale = false
        guard
            let url = try? URL(
                resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI, .withoutMounting],
                relativeTo: nil, bookmarkDataIsStale: &isStale)
        else { return nil }
        let path = normalised(url)
        if granted[path] == nil {
            guard url.startAccessingSecurityScopedResource() else { return nil }
            granted[path] = url
        }
        return path
    }

    private static func normalised(_ url: URL) -> String {
        let path = url.resolvingSymlinksInPath().path
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    static func adding(_ choice: Choice, to choices: [Choice]) -> [Choice] {
        choices.filter { $0.path != choice.path } + [choice]
    }

    func remember(_ urls: [URL]) throws {
        refresh()
        let options: URL.BookmarkCreationOptions =
            canWrite ? .withSecurityScope : [.withSecurityScope, .securityScopeAllowOnlyReadAccess]
        try state.withLock { state in
            for url in urls {
                let choice = Choice(path: Self.normalised(url), bookmark: try url.bookmarkData(options: options))
                state.choices = Self.adding(choice, to: state.choices)
            }
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try PropertyListEncoder().encode(state.choices.map(\.bookmark)).write(to: file, options: .atomic)
        }
        refresh()
    }

    public func choose(startingAt start: URL?, server: String) async -> Answer {
        let isFirst = state.withLock { state in
            defer { state.panelIsOpen = true }
            return !state.panelIsOpen
        }
        guard isFirst else { return .alreadyOpen }
        defer { state.withLock { $0.panelIsOpen = false } }
        await Self.runApplication()
        return await runPanel(startingAt: start, server: server)
    }

    private static let applicationRuns = Mutex(false)

    private static func runApplication() async {
        let isFirst = applicationRuns.withLock { runs in
            defer { runs = true }
            return !runs
        }
        guard isFirst else { return }
        await withCheckedContinuation { ready in
            RunLoop.main.perform {
                ready.resume()
                MainActor.assumeIsolated { NSApplication.shared.run() }
            }
        }
    }

    @MainActor
    private func runPanel(startingAt start: URL?, server: String) -> Answer {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        defer { application.setActivationPolicy(.prohibited) }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = canWrite
        panel.allowsMultipleSelection = true
        panel.message = "\(server) will be able to \(canWrite ? "read and write" : "read") everything in the folder you choose."
        panel.prompt = "Allow"
        panel.directoryURL = start
        panel.level = .modalPanel
        application.activate()
        let departure = Timer(timeInterval: 1, repeats: true) { _ in
            guard Self.isClosed(STDIN_FILENO) else { return }
            MainActor.assumeIsolated { NSApplication.shared.abortModal() }
        }
        RunLoop.main.add(departure, forMode: .modalPanel)
        defer { departure.invalidate() }
        guard panel.runModal() == .OK else { return .cancelled }
        do {
            try remember(panel.urls)
        } catch {
            return .failed(error.localizedDescription)
        }
        return .chosen(panel.urls.map(Self.normalised))
    }

    static func isClosed(_ descriptor: Int32) -> Bool {
        var watched = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
        return poll(&watched, 1, 0) > 0 && watched.revents & Int16(POLLHUP) != 0
    }

    private static func entitlement(_ name: String) -> Bool {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return SecTaskCopyValueForEntitlement(task, name as CFString, nil) as? Bool == true
    }
}

extension ChosenFolders {
    public static func tool(prefix: String) -> Tool {
        Tool(
            name: prefix + toolSuffix, title: "Choose a folder",
            description: "Opens the macOS folder panel, where the person picks the folders this server may use.",
            inputSchema: [
                "type": "object",
                "properties": [
                    "path": ["type": "string", "description": "Absolute path of the file or folder the panel opens at."]
                ],
                "additionalProperties": false,
            ],
            annotations: Tool.Annotations(
                readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false),
            effect: .update, on: "folder access")
    }

    public var access: String { canWrite ? "read and write" : "read" }

    public var summary: String {
        let chosen = paths
        guard !chosen.isEmpty else { return "No folder is chosen yet, so this server can use no file of yours." }
        return "This server can \(access) the folders the person chose: " + chosen.joined(separator: ", ") + "."
    }

    public func refusal(path: String, prefix: String) -> String {
        let shown = ToolStandard.echo(path)
        guard contains(path) else {
            return """
                '\(shown)' is outside the folders the person chose for this server. \(summary) Call \(prefix)\(Self.toolSuffix) \
                with this path so that the person can choose its folder, then repeat this call.
                """
        }
        return """
            macOS refused access to '\(shown)' although the person chose its folder. \
            \(canWrite ? "Look at whether the item is locked, and at" : "This server only reads. Look at") System Settings → \
            Privacy & Security → Files & Folders.
            """
    }

    public static func noneChosen(prefix: String) -> String {
        """
        No folder is chosen for this server yet, so there is nowhere to save. Call \(prefix)\(toolSuffix) so that the person \
        can choose one, then repeat this call. Nothing was saved.
        """
    }
}

public struct FolderChoosing: ToolHandler {
    private let tools: any ToolHandler
    private let server: String
    private let folders: ChosenFolders
    private let limit: Duration
    private let ask: @Sendable (URL?) async -> ChosenFolders.Answer

    public init(
        _ tools: any ToolHandler, server: String, folders: ChosenFolders = .shared,
        limit: Duration = ToolStandard.timeLimit,
        ask: (@Sendable (URL?) async -> ChosenFolders.Answer)? = nil
    ) {
        self.tools = tools
        self.server = server
        self.folders = folders
        self.limit = limit
        self.ask = ask ?? { start in await folders.choose(startingAt: start, server: server) }
    }

    public func handle(_ call: ToolCall) async -> ToolOutput {
        folders.refresh()
        guard call.name.hasSuffix(ChosenFolders.toolSuffix) else { return await tools.handle(call) }
        let arguments = call.arguments ?? [:]
        if let unknown = arguments.keys.sorted().first(where: { $0 != "path" }) {
            return ToolOutput(
                failure: "unknownArguments", text: "Not an argument: '\(ToolStandard.echo(unknown))'. It accepts: path.")
        }
        var start: URL?
        if let given = arguments["path"] {
            guard let text = given.stringValue, case let path = UserHome.expandingTilde(in: text), path.hasPrefix("/") else {
                return ToolOutput(
                    failure: "badArgument", text: "Argument 'path' is not valid: give a full path, or one starting with ~.")
            }
            start = Self.folder(holding: path)
        }
        let first = start
        let ask = ask
        guard let answer = await Deadline.run(within: limit, { await ask(first) }) else {
            return ToolOutput(
                failure: "timedOut",
                text: "The folder panel is still open on the Mac, waiting for the person. A folder chosen there counts at once: ask the person to answer it, then repeat the call that needed the folder.")
        }
        switch answer {
        case .chosen(let paths):
            return ToolOutput(
                text: "The person chose \(paths.joined(separator: ", ")). \(folders.summary)",
                objects: paths.map { TouchedObject(name: URL(filePath: $0).lastPathComponent, identifier: $0) })
        case .cancelled:
            return ToolOutput(
                failure: "cancelled", text: "The person closed the folder panel without choosing. Nothing changed. \(folders.summary)")
        case .alreadyOpen:
            return ToolOutput(
                failure: "alreadyOpen", text: "A folder panel of this server is already open on the Mac. Ask the person to answer that one.")
        case .failed(let reason):
            return ToolOutput(
                failure: "failed", text: "The chosen folder could not be remembered: \(ToolStandard.echo(reason)). Nothing changed.")
        }
    }

    static func folder(holding path: String) -> URL {
        var isDirectory: ObjCBool = false
        let url = URL(filePath: path)
        let isFolder = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
        return isFolder ? url : url.deletingLastPathComponent()
    }
}
