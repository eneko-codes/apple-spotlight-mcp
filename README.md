# apple-spotlight-mcp

A local MCP server, written in Swift, that exposes Spotlight to Claude through `NSMetadataQuery`, `NSMetadataItem` and Spotlight's metadata schema. It ships as a Claude extension, and each of its 6 tools is a permission switch in Claude.

Not affiliated with or endorsed by Apple Inc.

## Tools

Every tool only reads. Row results are paged with `limit` and `offset`, and the first lines of a result say what it left out.

| Tool | Effect | What it does |
|---|---|---|
| `spotlight_status` | read | Names the four folders the server reads and its program's path. It opens no folder, so it shows no permission dialog. |
| `spotlight_query` | read | Runs a Spotlight query string (`predicate`) over the four folders, or over `searchScopes` inside them, ordered by `sortDescriptors`, and returns `resultCount` and the values of `attributes` for one page, with `aliasOf` or `aliasProblem` for a match that is a Finder alias, (`limit`, `offset`, `timeout_seconds`). The description teaches the syntax: `==`, `!=`, `<`, `>`, `InRange`, the `c` and `d` modifiers, `*` and `?`, `&&`, `||`, `$time.today(-7)` and `$time.iso(...)`. |
| `spotlight_query_value_lists` | read | The distinct values of `valueListAttributes` among the matches, with a count each. |
| `spotlight_query_groups` | read | The matches grouped by `groupingAttributes`, with `resultCount` and subgroups, depth first. |
| `spotlight_get_item` | read | The Spotlight metadata of one file (`NSMetadataItem`): the attributes named, or all it has. `kMDItemTextContent` is searchable and never readable. A Finder alias is described as itself, with `aliasOf` or `aliasProblem`. |
| `spotlight_list_attributes` | read | The attributes in Spotlight's schema, or those for one `contentType`, with display names and descriptions. |

A malformed predicate is refused before anything runs: `NSPredicate(fromMetadataQueryString:)` is declared nullable but raises an Objective-C exception on a syntax error, so every query string is first checked with `MDQueryCreate`, which returns `NULL` for it.

Every query result says which folders were searched, and which were left out and why. An empty result says what its emptiness does not prove: Spotlight answers from its index, so a scanned PDF (no text layer) or an iCloud file that is not downloaded has no text to match with `kMDItemTextContent`, and it gives no result and no error for a folder macOS refuses the server.

## What it can reach

The server runs inside the macOS App Sandbox, and the sandbox, not the server's own code, decides which files it can reach. It has no setting for folders.

- It can read `~/Desktop`, `~/Documents`, `~/Downloads` and `~/Code`. Nothing else, and it writes nothing but its log.
- Downloads comes from the standard entitlement `com.apple.security.files.downloads.read-only`. Desktop, Documents and Code are read-only home-relative exceptions.
- It has no network entitlement and sends no Apple event.

The permission macOS asks for is the Files & Folders one, the first time a query opens `~/Desktop`, `~/Documents` or `~/Downloads`. `~/Code` is not protected by macOS and asks for nothing. If the answer was no, turn the folder on under System Settings → Privacy & Security → Files & Folders → `apple-spotlight-mcp` (add the server with + first if it is not listed); it takes effect at once. Before macOS 27.3 that list cannot be edited, and the only way is Full Disk Access, which is the whole disk.

A `searchScopes` entry or `path` that goes through a folder alias is followed to the original, and the result says so; so is a `searchScopes` entry that is itself an alias. An alias there whose original is gone or cannot be read fails the call.

A query opens each folder it searches before asking Spotlight, and leaves out a default folder that macOS refuses, saying so. A `searchScopes` entry that macOS refuses is an error. `spotlight_status` opens no folder, so it never shows a permission dialog, and the server shows none at launch either.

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
- **The folders are fixed at signing.** A volume, a network share, iCloud Drive or any other folder is out of reach, and changing the list means a new signed build.
- **Run against the packed server, with invented files in a folder under `~/Code`:** a query inside the folder, a scope outside it refused, `spotlight_get_item` inside and outside, a wrong argument and `spotlight_status`. The same program signed ad hoc with a narrower list (one subfolder, then none) found the files in the folder it had, and was refused the sibling folder and the parent.
- **Not run:** a query over `~/Desktop`, `~/Documents` or `~/Downloads`, so the macOS permission dialog, the refusal of a folder that was denied, and `com.apple.security.files.downloads.read-only` were not seen working. Value lists and groups through the sandbox were not run either.
- **A refused folder gives Spotlight no error.** Without access Spotlight returns no results and no error, which was seen with the whole disk closed. The server therefore opens the folder first and says what it found.
- **Content relevance returned no value.** `NSMetadataQueryResultContentRelevanceAttribute` can be named in `attributes`, but Spotlight gave none for a `kMDItemTextContent` query over invented files.
- **Order beyond `sortDescriptors` is Spotlight's own.** `kMDItemPath` is not a sortable key, so matches with equal sort values, and every match when there are no `sortDescriptors`, come in the order Spotlight returns them.
- **Live updates are not offered.** Results are gathered once, then the query stops.
- **Finding a path here does not make it readable elsewhere.** Spotlight's index and the other servers' folders are separate checks.

## Licence

MIT.
