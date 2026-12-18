import Foundation

public enum UserHome {
    public static let path: String = {
        guard let account = getpwuid(getuid()), let directory = account.pointee.pw_dir else {
            return NSHomeDirectory()
        }
        return String(cString: directory)
    }()

    public static var url: URL { URL(fileURLWithPath: path, isDirectory: true) }

    public static func expandingTilde(in path: String) -> String {
        let isInHome = path == "~" || path.hasPrefix("~/")
        let absolute = isInHome ? Self.path + path.dropFirst() : path
        return (absolute as NSString).expandingTildeInPath
    }
}
