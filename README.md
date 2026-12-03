<p align="center">
  <img src="extension/icon.png" width="128" height="128" alt="apple-spotlight-mcp icon">
</p>

# apple-spotlight-mcp

A local MCP server, written in Swift, exposing Spotlight search to Claude through
`NSMetadataQuery`. It ships as a Claude extension.

No Finder, no Apple events, no network. Every search is a direct `NSMetadataQuery` call,
gated by one allow-list of folders chosen when the extension is installed. Nothing
outside it is reachable, by any tool.

Not affiliated with or endorsed by Apple Inc.

## Tools

| Tool | What it does |
|---|---|
| `spotlight_status` | Checks which folders this server may search, whether macOS actually lets it reach them, and whether Spotlight is answering for them. It reads no file contents. The third check is a fast, narrow query, not a search: it has been seen to report as unresponsive a folder that a real search then answered. |
| `spotlight_search` | Searches Spotlight's index of the configured folders. A file Spotlight has not indexed (an excluded volume, a network share, a file written seconds ago) is not in the index, however plainly it exists. The filters combine, and at least one is required: 'name_contains', 'text_contains' (text inside the file, which Spotlight has already read for every PDF, Pages document, mail message and source file it indexed), 'kind', 'content_type' (a UTI), 'from_date' and 'to_date' (modification time, both included), 'min_size' and 'max_size' (bytes), 'tag' (a Finder tag) and 'folder'. |

## Install

### Requirements

- macOS 26 or later
- Swift 6.0 or later (Xcode 26 ships it)
- A code signing identity. Ad-hoc works, but every rebuild then asks for permission
  again — see Signing.

### Build and install

Releases on GitHub carry the source only, with no package, so you build the package yourself. With Xcode or its command line tools installed, run `./scripts/pack.sh` from the repository folder. It builds the release binary for Apple silicon, signs it and writes `dist/apple-spotlight-mcp.mcpb`. Then open `dist/apple-spotlight-mcp.mcpb` with Claude Desktop: double-click it, or choose Settings › Extensions › Advanced settings › Install Extension.

### Signing

The Swift build leaves a signature made by the linker. macOS treats a binary signed that way as signed by nobody and never shows it a permission dialog, so the packaging script always signs the binary again.

Unless told otherwise, it signs ad hoc: a signature with no certificate behind it. That is enough for macOS to run the server and to ask for the permissions it needs. But an ad-hoc signature carries no designated requirement, so macOS ties each permission to the hash of that one binary and asks again after every rebuild.

To keep permissions across rebuilds, sign with a certificate of your own: set `MCPB_SIGN_IDENTITY` to its name or its hash before running the script. Moving from ad hoc to a certificate, or from one certificate to another, costs one fresh round of permission dialogs.

### Set up

#### Configure the read scope

`read_roots` is this server's one setting, and it is not a preference with a sensible
default: it is the security boundary itself. In Claude Desktop → Settings → Extensions → Spotlight,
set **Folders Claude may search** — Claude can find anything inside these; nothing
outside them is reachable at all. There is no hardcoded fallback like `~/Documents` — an
unconfigured install reaches nothing, deliberately, rather than reaching folders nobody
chose.

#### Grant the permission

The first call that touches a folder raises the macOS consent dialog for it, one dialog
per top-level location, under System Settings → Privacy & Security → Files and Folders.
The embedded `Info.plist` declares separate usage descriptions for Desktop, Documents,
Downloads, removable volumes and network volumes — a read root anywhere else (iCloud
Drive, `~/Code`) falls under **Full Disk Access** instead, which has no per-folder prompt
and has to be granted by hand.

A root that is configured but never actually reached will not prompt. `spotlight_status`
probes the configured roots one page at a time (`limit` and `offset`) and reports, on each
folder's own row, whether macOS lets the server reach it and whether Spotlight answers for
it. A folder macOS refuses, or one that is missing or not an absolute path, is not asked
about.

If no dialog ever appears:

```bash
otool -P extension/server/apple-spotlight-mcp | grep UsageDescription
```

## Known limits

- **`spotlight_search` only finds what Spotlight has indexed.** An excluded volume, a
  network share, or something written seconds ago is invisible to it however plainly it
  exists.
- **There is no "recent files" tool**, by design. Sorting by `modified` (the default,
  newest first) with a recent `from_date` is how you ask for recent work instead.
- **Finding a path here does not make it readable elsewhere.** Spotlight's index and a read
  allow-list are two separate checks.
- **A path is never clipped.** Rows are one path each, so a page holds fewer rows than
  `limit` when the paths are very long, and the result says where the next page starts.

## Development

```bash
swift build
swift test
```

The tests run against modelled stores with invented paths and never reach a real file or a
live Spotlight index: the scope tests use a store whose search throws, so a scope test that
reached Spotlight would fail loudly rather than quietly pass; the tool tests use a store that
answers from a list of invented matches. See `CLAUDE.md`, whose first section is the hard
rule that makes that non-negotiable: tests run against fakes, never the owner's real files.

Manual verification against real files is the owner's job, by hand, with MCP Inspector.

## Licence

MIT.
