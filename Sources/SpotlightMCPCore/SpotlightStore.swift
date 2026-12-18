import Foundation

public protocol SpotlightStore: Sendable {

    func canonicalise(_ path: String) -> String

    func probe(_ path: String) -> FolderState

    func isValidQuery(_ predicate: String) -> Bool

    func knowsAttribute(_ name: String) -> Bool

    func query(_ request: ResultsRequest) async throws -> ResultsPage

    func valueLists(_ request: ValueListsRequest) async throws -> ValueListsOutcome

    func groups(_ request: GroupsRequest) async throws -> GroupsOutcome

    func item(atPath path: String, attributes: [String]?) throws -> ItemRecord?

    func schema(contentType: String?) throws -> SchemaOutcome
}
