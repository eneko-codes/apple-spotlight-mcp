import Foundation
import os

public enum FinderAlias {

    public enum Original: Equatable, Sendable {
        case readable(String)
        case notFound
        case notReadable
    }

    public enum Problem: Error, LocalizedError, Equatable, Sendable {
        case originalNotFound(alias: String)
        case originalNotReadable(alias: String)

        public var errorDescription: String? {
            switch self {
            case .originalNotFound(let alias):
                "'\(alias)' is a Finder alias whose original cannot be found: it was deleted or replaced, its volume is not mounted, or its folder is closed to this server. The alias itself is there. Nothing was done."
            case .originalNotReadable(let alias):
                "'\(alias)' is a Finder alias whose original this server cannot read, so it was not followed. Nothing was done."
            }
        }
    }

    public static func explanation(of problem: Problem, chooser tool: String) -> String {
        guard case .originalNotReadable = problem else { return problem.localizedDescription }
        return problem.localizedDescription
            + " If its folder was never chosen for this server, call \(tool) so that the person can choose it, then repeat this call."
    }

    public final class Trail: Sendable {
        public static let longestNotices = 4_000

        private let followed = OSAllocatedUnfairLock<[String]>(initialState: [])

        public init() {}

        public var notices: [String] {
            let all = followed.withLock { $0 }
            var room = Self.longestNotices
            let shown = all.prefix { notice in
                room -= notice.utf16.count
                return room >= 0
            }
            guard shown.count < all.count else { return all }
            return shown + ["Finder aliases followed without being listed here: \(all.count - shown.count)."]
        }

        fileprivate func add(alias: String, original: String) {
            let notice = "'\(alias)' is a Finder alias of '\(original)'; the alias was followed."
            followed.withLock { if !$0.contains(notice) { $0.append(notice) } }
        }
    }

    @TaskLocal public static var trail: Trail?

    public static func processCanRead(_ path: String) -> Bool { access(path, R_OK) == 0 }

    public static func isAlias(_ path: String) -> Bool {
        let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isAliasFileKey, .isSymbolicLinkKey])
        return values?.isAliasFile == true && values?.isSymbolicLink != true
    }

    public static func original(
        ofAliasAt path: String, isReadable: (String) -> Bool = processCanRead
    ) -> Original {
        guard processCanRead(path) else { return .notReadable }
        guard
            let original = try? URL(
                resolvingAliasFileAt: URL(fileURLWithPath: path),
                options: [.withoutUI, .withoutMounting, .withoutImplicitStartAccessing])
        else { return .notFound }
        return isReadable(original.path) ? .readable(original.path) : .notReadable
    }

    public static func fields(
        forItemAt path: String, isReadable: (String) -> Bool = processCanRead
    ) -> [String: String] {
        guard isAlias(path) else { return [:] }
        return switch original(ofAliasAt: path, isReadable: isReadable) {
        case .readable(let original): ["aliasOf": original]
        case .notFound: ["aliasProblem": "originalNotFound"]
        case .notReadable: ["aliasProblem": "originalNotReadable"]
        }
    }

    public static func following(
        _ path: String, includingLast: Bool = true, isReadable: (String) -> Bool = processCanRead
    ) throws -> String {
        guard path.hasPrefix("/") else { return path }
        let components = (path as NSString).pathComponents.dropFirst().filter { $0 != "/" && $0 != "." }
        var current = "/"
        var followedAny = false
        for (index, component) in components.enumerated() {
            current = (current as NSString).appendingPathComponent(component)
            guard includingLast || index < components.count - 1 else { continue }
            let target = URL(fileURLWithPath: current).resolvingSymlinksInPath().path
            guard isAlias(target) else { continue }
            switch original(ofAliasAt: target, isReadable: isReadable) {
            case .readable(let original):
                trail?.add(alias: current, original: original)
                current = original
                followedAny = true
            case .notFound:
                throw Problem.originalNotFound(alias: current)
            case .notReadable:
                throw Problem.originalNotReadable(alias: current)
            }
        }
        return followedAny ? current : path
    }
}
