import Foundation

/// The seam between the tool layer and the real disk.
///
/// Everything above this protocol is exercised by the tests against an in-memory scope;
/// everything below it can only be verified against real files and a live Spotlight
/// index. Keeping the boundary this thin is what makes the untested surface small
/// enough to check by hand.
///
/// A search reaches the store only with folders that passed `PathScope`. `canonicalise`
/// is the step that *feeds* that check: it reads nothing but the shape of the path.
public protocol SpotlightStore: Sendable {

    // MARK: Resolution

    /// Removes `.`/`..` and resolves every symlink in `path`, which is absolute: `PathScope`
    /// has already expanded `~` and refused anything relative.
    func canonicalise(_ path: String) -> String

    // MARK: Status

    /// Whether the root is there and this process may actually look inside it.
    func probe(_ path: String) -> RootState

    /// Bounded probe of whether the Spotlight index answers for one folder.
    func indexState(scope: String) async -> IndexState

    // MARK: Reads

    func search(_ query: SpotlightQuery) async throws -> SearchPage
}
