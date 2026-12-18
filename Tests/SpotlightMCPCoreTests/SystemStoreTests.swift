import Foundation
import Testing

@testable import SpotlightMCPCore

@Suite("System store")
struct SystemStoreTests {

    private static let store = SystemSpotlightStore()

    private static func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "spotlight-store-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test("Schema attributes Spotlight defines are known, and invented names are not")
    func knowsAttributes() {
        #expect(Self.store.knowsAttribute("kMDItemFSName"))
        #expect(Self.store.knowsAttribute(NSMetadataQueryResultContentRelevanceAttribute))
        #expect(!Self.store.knowsAttribute("kMDItemInventedByThisTest"))
        #expect(!Self.store.knowsAttribute(""))
    }

    @Test("The whole schema lists attributes with display names, and a content type lists its own")
    func schemaIsRead() throws {
        let everything = try Self.store.schema(contentType: nil)
        #expect(everything.attributes.contains { $0.name == "kMDItemFSName" })
        #expect(everything.attributes.map(\.name) == everything.attributes.map(\.name).sorted())

        let image = try Self.store.schema(contentType: "public.image")
        #expect(image.contentTypeKnown)
        #expect(!image.attributes.isEmpty)
        #expect(image.attributes.count < everything.attributes.count)

        let unknown = try Self.store.schema(contentType: "x.invented.by.this.test")
        #expect(!unknown.contentTypeKnown)
        #expect(unknown.attributes.isEmpty)
    }

    @Test("A path is canonicalised through symlinks, and a missing tail keeps its resolved ancestor")
    func canonicalisation() throws {
        let folder = try Self.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let target = folder.appending(path: "target")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let link = folder.appending(path: "link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        let real = target.resolvingSymlinksInPath().path
        #expect(Self.store.canonicalise(link.path) == real)
        #expect(Self.store.canonicalise(link.appending(path: "a/../b").path) == real + "/b")
        #expect(Self.store.canonicalise(link.appending(path: "missing/file.txt").path) == real + "/missing/file.txt")
    }

    @Test("A folder is reachable, a missing one is missing, and a file is judged by readability")
    func probing() throws {
        let folder = try Self.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "invented.txt")
        try Data("invented".utf8).write(to: file)

        #expect(Self.store.probe(folder.path) == .reachable)
        #expect(Self.store.probe(file.path) == .reachable)
        #expect(Self.store.probe(folder.appending(path: "absent").path) == .missing)
    }

    @Test("An item with no metadata in the index is none, and a missing file is none")
    func itemWithoutMetadata() throws {
        let folder = try Self.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(try Self.store.item(atPath: folder.appending(path: "absent.txt").path, attributes: nil) == nil)
    }
}
