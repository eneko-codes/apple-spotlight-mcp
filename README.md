# apple-spotlight-mcp

A local MCP server, written in Swift, that exposes Spotlight to Claude through `NSMetadataQuery`, `NSMetadataItem` and Spotlight's metadata schema. It ships as a Claude extension, and each of its 7 tools is a permission switch in Claude.

Not affiliated with or endorsed by Apple Inc.

## Tools

Every tool only reads, apart from `spotlight_choose_folder`, which keeps your choice of folders. Row results are paged with `limit` and `offset`, and the first lines of a result say what it left out.

| Tool | Effect | What it does |
|---|---|---|
| `spotlight_status` | read | The folders you chose, and its program's path. |
| `spotlight_choose_folder` | update | Opens the macOS folder panel, where you choose the folders the server may search. |
| `spotlight_query` | read | Runs a Spotlight query string (`predicate`) over every chosen folder, or over `searchScopes` inside them, ordered by `sortDescriptors`, and returns `resultCount` and the values of `attributes` for one page (`limit`, `offset`, `timeout_seconds`), with `aliasOf` or `aliasProblem` for a match that is a Finder alias. The description teaches the syntax: `==`, `!=`, `<`, `>`, `InRange`, the `c` and `d` modifiers, `*` and `?`, `&&`, `||`, `$time.today(-7)` and `$time.iso(...)`. |
| `spotlight_query_value_lists` | read | The distinct values of `valueListAttributes` among the matches, with a count each. |
| `spotlight_query_groups` | read | The matches grouped by `groupingAttributes`, with `resultCount` and subgroups, depth first. |
| `spotlight_get_item` | read | The Spotlight metadata of one file (`NSMetadataItem`): the attributes named, or all it has. `kMDItemTextContent` is searchable and never readable. A Finder alias is described as itself, with `aliasOf` or `aliasProblem`. |
| `spotlight_list_attributes` | read | The attributes in Spotlight's schema, or those for one `contentType`, with display names and descriptions. |

A malformed predicate is refused before anything runs: `NSPredicate(fromMetadataQueryString:)` is declared nullable but raises an Objective-C exception on a syntax error, so every query string is first checked with `MDQueryCreate`, which returns `NULL` for it.

Every query result says which folders were searched, and which were left out and why. An empty result says what its emptiness does not prove: Spotlight answers from its index, so a scanned PDF (no text layer) or an iCloud file that is not downloaded has no text to match with `kMDItemTextContent`, and it gives no result and no error for a folder macOS refuses the server. With no folder chosen, a search is an error that says so, never an empty result.

## What it can reach

The server runs inside the macOS App Sandbox and no folder is written into its code or its entitlements. It searches only the folders you choose, in the macOS folder panel that `spotlight_choose_folder` opens.

- A chosen folder is open to the server with everything inside it, for reading. Choose the narrowest folder that holds what you need. It writes nothing but its log and your choice.
- The choice is kept in the server's own sandbox container as a security-scoped bookmark and holds after a restart. To withdraw every choice, delete `chosen-folders.plist` from `~/Library/Containers/codes.eneko.apple-spotlight-mcp/Data/Library/Application Support` and restart Claude.
- It has no network entitlement and sends no Apple event.

A query without `searchScopes` covers every chosen folder. It opens each one before asking Spotlight, and leaves out one that macOS refuses or that is gone, saying so. A `searchScopes` entry or a `path` outside the chosen folders is an error that says to call `spotlight_choose_folder`, which opens the panel at that place. An ordinary permission error (the file's own mode) says so instead.

A `searchScopes` entry or `path` that goes through a folder alias is followed to the original, and the result says so; so is a `searchScopes` entry that is itself an alias. An original that is gone, or that is outside the folders you chose, fails the call, and the error does not say where it is.

## Log

Every call is logged to `~/Library/Logs/codes.eneko.mcp/apple-spotlight-mcp-<date>.jsonl`, one JSON object a line, readable by your account only and kept for 90 days. A line holds the time, the server and its version, the tool, its effect, the kind of object, the name and path of each file or folder it returned or searched (names cut to 60 characters), how many there were, the outcome, the kind of error and the duration. It never holds a predicate, a result, an attribute value or the value of any other argument.

## Install

### Requirements

- macOS 27 or later on Apple silicon
- Swift 6.0 or later (Xcode 27 ships it)
- A code signing identity. Ad hoc works, but every rebuild then asks for permission again.

### Build and install

Releases on GitHub carry the source only, so you build the package yourself. With Xcode or its command line tools installed, run `./scripts/pack.sh` from the repository folder. It builds the release binary for Apple silicon, signs it with the entitlements in `Resources/entitlements.plist`, checks the sandbox and the tools, takes the icon of Spotlight from the Mac when it is installed and uses a drawing of its own when it is not, and writes `dist/apple-spotlight-mcp.mcpb`. Open that file with Claude Desktop: double-click it, or choose Settings › Extensions › Advanced settings › Install Extension.

To keep permissions across rebuilds, sign with a certificate of your own: set `MCPB_SIGN_IDENTITY` to its name or its hash before running the script. An ad-hoc signature has no designated requirement, so macOS ties each permission to the hash of that one binary.

### Development

```bash
swift build
swift test
```

The tool tests run against a fake store that answers from a list of invented matches and records what it was asked, so a refusal test can check that Spotlight was never reached. `SystemStoreTests` calls the real store only for what needs no index and no personal data. `PackageTests` holds the entitlements, the manifest and the version to what this README says.

## Known limits

- **Queries only find what Spotlight has indexed.** An excluded volume, a network share, or something written seconds ago is invisible however plainly it exists, and an empty result does not prove absence.
- **Run against the signed and sandboxed server with no folder chosen:** the three searches, `spotlight_get_item` and `spotlight_status`, which say that no folder is chosen, and a scope outside refused.
- **Not run:** a search inside a chosen folder through the signed server, so that Spotlight answers for a folder opened by a security-scoped bookmark was not seen.
- **A refused folder gives Spotlight no error.** Without access Spotlight returns no results and no error, which was seen with the whole disk closed. The server therefore opens the folder first and says what it found.
- **Content relevance returned no value.** `NSMetadataQueryResultContentRelevanceAttribute` can be named in `attributes`, but Spotlight gave none for a `kMDItemTextContent` query over invented files.
- **Order beyond `sortDescriptors` is Spotlight's own.** `kMDItemPath` is not a sortable key, so matches with equal sort values, and every match when there are no `sortDescriptors`, come in the order Spotlight returns them.
- **Live updates are not offered.** Results are gathered once, then the query stops.
- **Finding a path here does not make it readable elsewhere.** Spotlight's index and the other servers' folders are separate checks.

## Licence

MIT.
