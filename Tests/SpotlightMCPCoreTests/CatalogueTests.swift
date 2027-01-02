import Foundation
import Testing

@testable import SpotlightMCPCore

@Suite("Catalogue")
struct CatalogueTests {

    @Test("Every tool has a unique name, title and description")
    func catalogueIsWellFormed() {
        let tools = ToolCatalog.all
        let names = tools.map(\.name)
        #expect(names.count == Set(names).count)
        for tool in tools {
            #expect(tool.description?.isEmpty == false, "\(tool.name) has no description")
            #expect(tool.title?.isEmpty == false, "\(tool.name) has no title")
        }
    }

    @Test("No property declares a union type")
    func noUnionTypesInSchemas() {
        for tool in ToolCatalog.all {
            guard case .object(let schema) = tool.inputSchema,
                case .object(let properties)? = schema["properties"]
            else { continue }
            for (property, definition) in properties {
                guard case .object(let fields) = definition else { continue }
                if case .array = fields["type"] {
                    Issue.record("\(tool.name).\(property) declares a union type")
                }
            }
        }
    }

    @Test("Every tool but the one that opens the folder panel is read-only")
    func everyToolIsReadOnly() {
        for tool in ToolCatalog.all {
            #expect(tool.annotations.readOnlyHint == !tool.name.hasSuffix(ChosenFolders.toolSuffix), "\(tool.name) is mis-annotated")
        }
    }
}
