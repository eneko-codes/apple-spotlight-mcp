import Foundation

public enum Configuration {
    public static let defaultQueryLimit = 50
    public static let queryLimitRange = 1...100

    public static let defaultRowLimit = 50
    public static let rowLimitRange = 1...100

    public static let offsetRange = 0...100_000_000

    public static let defaultTimeoutSeconds = 20
    public static let timeoutSecondsRange = 1...150

    public static let maximumAttributes = 20
    public static let maximumValueListAttributes = 5
    public static let maximumGroupingAttributes = 3
    public static let maximumSortDescriptors = 5
    public static let maximumSearchScopes = 100

    public static let defaultAttributes = [
        NSMetadataItemFSSizeKey, NSMetadataItemFSContentChangeDateKey, NSMetadataItemKindKey,
    ]

    public static let valueWidth = 200
    public static let maximumSummaryRows = 20_000

    public static let defaultWindow = ToolStandard.usualPage
    public static let windowRange = 1...20_000
    public static let characterOffsetRange = 0...100_000_000

    public static let fewNames = 5
}
