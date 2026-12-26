# CLAUDE.md

This server exposes Spotlight: native metadata queries, value lists, groups, one item's metadata and the attribute schema, through `NSMetadataQuery`, `NSMetadataItem` and the `MDSchema` functions. It only reads.

## Data

Tests run against `FakeStore`, with invented files and paths under `/Users/user`. A live check uses invented files in a folder of its own under `~/Code`, queried by that folder only, and deleted afterwards: Spotlight does not index temporary directories, so `$TMPDIR` finds nothing, and a default query opens Desktop, Documents and Downloads, which shows permission dialogs.

## Frameworks

[`NSMetadataQuery`](https://developer.apple.com/documentation/foundation/nsmetadataquery) and `NSMetadataItem` driven with [`NSPredicate`](https://developer.apple.com/documentation/foundation/nspredicate) and `NSSortDescriptor` over the [file metadata attributes](https://developer.apple.com/documentation/coreservices/file_metadata).

## Architecture

- `Folders` names the four folders. They are the entitlements' folders, and `PackageTests` holds the two together. Nothing in the code limits a path: the sandbox does, and `SystemSpotlightStore.probe` opens the path with `open(2)` so that the error number says which refusal it was (`EPERM` is macOS, `EACCES` the file's own mode).
- A Finder alias is a file to Spotlight, so `FinderAlias` follows the aliases of `searchScopes` and of the folders of `path` before they are canonicalised, and names the original of each matched or read item that is an alias (`aliasOf`, `aliasProblem`).
- A query probes every folder it will search, drops a default folder that is not open and names it in a notice, and refuses a named `searchScopes` entry that is not open. Spotlight itself returns nothing and no error for a folder it may not read.
- `SpotlightRunner` reads only the rows of one page; `resultCount` is the total. Value lists and groups are gathered whole and paged by `ToolStandard.page`; groups are flattened depth first, each level ordered by `resultCount` then value.
- Only the `sortDescriptors` the caller gave reach `NSMetadataQuery`. No path key is appended as a tiebreak: Spotlight does not sort by `kMDItemPath`.
- `NSPredicate(fromMetadataQueryString:)` raises an Objective-C exception on a syntax error, which Swift cannot catch. `SystemSpotlightStore.isValid` runs `MDQueryCreate` first, and `QuerySyntaxTests` holds whatever `isValid` accepts to build with the initialiser.
- The objects of a call are the files a query returned, or the folders it searched for value lists and groups; a tool cannot leave them out because `Rendered` requires them.

## Native surface not used

- The `MDQuery`/`MDItem` C API apart from `MDQueryCreate` and the `MDSchema` functions.
- Live-updating queries and Spotlight's scope constants (`UserHome`, `LocalComputer`, `Network`, the ubiquitous ones).
- Any write, including MDLabel. CoreSpotlight, which searches only the app's own index.

## Diagnostics

Logs go to stderr through `Diagnostics`: a fixed event, the tool name, the error's kind and a duration, never an argument, a result or an error's text. stdout is the JSON-RPC stream: never `print`.
