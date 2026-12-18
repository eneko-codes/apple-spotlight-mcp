import Foundation

public struct ReachableFolder: Sendable, Equatable {
    public let name: String
    public let path: String
    public let isProtectedByPrivacy: Bool
}

public enum Folders {
    public static func reachable(home: String = UserHome.path) -> [ReachableFolder] {
        [
            ReachableFolder(name: "Desktop", path: home + "/Desktop", isProtectedByPrivacy: true),
            ReachableFolder(name: "Documents", path: home + "/Documents", isProtectedByPrivacy: true),
            ReachableFolder(name: "Downloads", path: home + "/Downloads", isProtectedByPrivacy: true),
            ReachableFolder(name: "Code", path: home + "/Code", isProtectedByPrivacy: false),
        ]
    }

    public static func containing(_ path: String, in folders: [ReachableFolder]) -> ReachableFolder? {
        folders.first { path == $0.path || path.hasPrefix($0.path + "/") }
    }

    public static func shortName(_ folder: ReachableFolder) -> String { "~/" + folder.name }

    public static func summary(_ folders: [ReachableFolder]) -> String {
        let names = folders.map(shortName)
        return names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "")
    }

    public static func grantSteps(for folder: ReachableFolder) -> String {
        "open System Settings → Privacy & Security → Files & Folders → apple-spotlight-mcp and turn on \(folder.name) (add the server with + first if it is not listed). It takes effect at once"
    }
}
