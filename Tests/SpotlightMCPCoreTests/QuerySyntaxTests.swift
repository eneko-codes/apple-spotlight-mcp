import Foundation
import Testing

@testable import SpotlightMCPCore

@Suite("Query syntax")
struct QuerySyntaxTests {

    @Test("Every example the malformed-query error teaches is valid query syntax", arguments: ToolCatalog.queryExamples)
    func examplesAreValid(example: String) {
        #expect(SystemSpotlightStore.isValid(example))
        #expect(NSPredicate(fromMetadataQueryString: example) != nil)
    }

    @Test("The malformed-query error carries the whole syntax a model needs to correct the call")
    func errorTeachesTheSyntax() {
        let message = ToolError.malformedQuery("foo bar").message
        for piece in ["InRange(", "$time.today(-7)", "$time.iso(", "cd both", "&&", "backslash"] {
            #expect(message.contains(piece), "\(piece)")
        }
        #expect(message.utf16.count <= ToolStandard.longestError / 5)
    }

    @Test("Each form the error names is accepted", arguments: [
        #"kMDItemFSName == "a""#, #"kMDItemFSName != "a""#, "kMDItemFSSize < 5", "kMDItemFSSize > 5",
        "kMDItemFSSize <= 5", "kMDItemFSSize >= 5", "InRange(kMDItemFSSize, 1, 2)",
        #"kMDItemFSName ==[c] "a*""#, #"kMDItemFSName ==[d] "a?""#, #"kMDItemFSName ==[cd] "a""#,
        #"kMDItemFSName == "a"c"#, #"kMDItemFSName == "a"cd"#, #"kMDItemFSName == "a \"b\"""#,
        #"(kMDItemFSName == "a" || kMDItemFSName == "b") && kMDItemFSSize > 1"#,
        "kMDItemFSContentChangeDate > $time.now", "kMDItemFSContentChangeDate > $time.today",
        "kMDItemFSContentChangeDate > $time.yesterday", "kMDItemFSContentChangeDate > $time.this_week",
        "kMDItemFSContentChangeDate > $time.this_month", "kMDItemFSContentChangeDate > $time.this_year",
        "kMDItemFSContentChangeDate > $time.now(-3600)", "kMDItemFSContentChangeDate > $time.today(-7)",
        "kMDItemFSContentChangeDate > $time.this_week(-1)", "kMDItemFSContentChangeDate > $time.this_month(-1)",
        "kMDItemFSContentChangeDate > $time.this_year(-1)", "kMDItemFSContentChangeDate > $time.iso(2026-01-01T00:00:00Z)",
    ])
    func documentedFormsAreAccepted(predicate: String) {
        #expect(SystemSpotlightStore.isValid(predicate))
    }

    @Test("Whatever the validator accepts, NSPredicate builds without raising; what it refuses is never built", arguments: [
        "", " ", "\n", "kMDItemFSName ==", "== 1", "foo bar", "(((", ")))", "()", "&&", "||", "&& ||",
        #"kMDItemFSName == "a" &&"#, "kMDItemFSSize InRange(1,2)", "InRange(", "InRange(a)", "%@", "%K == %@",
        "\u{0}", "\u{1}", "kMDItemFSName ==[x] \"a\"", "kMDItemFSName === \"a\"", "kMDItemFSName = ",
        String(repeating: "(", count: 20_000), String(repeating: "a && ", count: 20_000),
        "kMDItemFSName == \"\u{FFFF}\"", "😀", "$time.today", "kMDItemFSSize > > 1", "!", "NOT",
    ])
    func acceptedMeansBuildable(predicate: String) {
        if SystemSpotlightStore.isValid(predicate) {
            #expect(NSPredicate(fromMetadataQueryString: predicate) != nil)
        }
    }

    @Test("What the validator refuses never reaches NSPredicate, which raises on it")
    func validatorGuardsTheRaisingInitialiser() {
        for predicate in [
            "", " ", "kMDItemFSName ==", "(((", "foo bar", "&&", "InRange(", "%@", "$time.today",
            #"kMDItemFSName == "a" &&"#, "kMDItemFSSize InRange(1,2)", "\u{0}",
        ] {
            #expect(!SystemSpotlightStore.isValid(predicate), "\(predicate)")
        }
    }
}
