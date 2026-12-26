# Paperloft for macOS

A native, Notion-style notes app: nested pages, a block editor, full offline use, sync with your own
server, and AI that can answer questions about your notes and rewrite text. SwiftUI + AppKit, no
third-party dependencies, built as a plain Swift package (no Xcode project).

It speaks the wire format in [`docs/CONTRACT.md`](../../docs/CONTRACT.md) (REST + push/pull sync), so
it works with the Paperloft server and alongside the Android app.

## Install

Open `dist/Paperloft-<version>.dmg`, drag **Paperloft** to Applications. The app is ad-hoc signed, not
notarized: the first time, right-click it and choose **Open** (or `xattr -dr com.apple.quarantine "/Applications/Paperloft.app"`).

On first launch you get a login sheet: server URL (for example `http://my-server:8800`), username
and password; **Log in** or **Create account**. The server is plain HTTP on a private network
(Tailscale), which the app is allowed to use (`NSAllowsArbitraryLoads`). After the first login everything
works offline; the sync status line at the bottom of the sidebar shows synced / syncing / offline /
error, how many changes are pending and when it last synced. Click it to sync now (⌘R).

## What it does

- **Sidebar**: Search (⌘K), Favorites, the page tree (disclosure arrows; drag to reorder, drop on a page
  to nest, drop on Trash to delete; context menu: New sub-page, Rename, Change icon, Favorite,
  Duplicate, Move to Trash), New page (⌘N), Trash, Settings (⌘,), sync status. **Collections**, the pages your
  apps write, have their own section below Personal once there is one.
- **A workspace or collection as a page**: the arrow button on its row, its right-click menu, or ⌥⌘O. Cards or a
  list, sorting, search, a cover and a color. Deleting one asks whether its pages go to Personal or the Trash;
  ⌘Z brings everything back.
- **Editor**: emoji icon + large title, then blocks over the contract's Markdown subset: headings,
  paragraphs, bulleted / numbered / to-do lists (nested), quotes, callouts (note, tip, important,
  warning, caution), code, dividers, images (preview of the URL) and tables (raw text). Everything is
  autosaved to SQLite on every keystroke and synced about 2 s after you stop typing.
  - Return starts the next block (lists and to-dos continue; Return on an empty item ends the list),
    Backspace at the start of a block turns it into a paragraph, then merges it into the previous one;
    ↑/↓/←/→ cross block boundaries; Tab / Shift-Tab indent and outdent list items; Shift-Return is a soft
    line break.
  - Markdown shortcuts: `# `, `## `, `### `, `- `, `1. `, `[] `, `> `, `` ``` ``, `---`.
  - `/` at the start of a block opens a filterable menu of every block type plus Ask AI and AI actions.
  - ⌘B bold, ⌘I italic, ⌘E code, ⇧⌘X strike, ⌘K link (on a selection; paste a URL over a selection to
    link it). Inline Markdown is styled in place and the `**`, `[`, `](url)` markers fade away until the
    caret touches them, so what is stored is exactly what you typed and always round-trips.
  - `[Title](page://<id>)` links open that page. Sub-pages are listed at the bottom of every page with
    **Add sub-page**. Pasting Markdown with several lines creates blocks.
- **Search (⌘K)**: type to search, ↑↓ and Return to open. Online it asks the server (hybrid keyword +
  semantic search) and shows the local results immediately; offline it uses the local SQLite FTS5 index.
- **AI** (needs the server; offline it says so clearly):
  - The **Ask AI** panel (⌥⌘I, or the sidebar toggle in the toolbar) answers questions about *This page*
    or *All notes*, with clickable `[1]` citations and a source list, and shows **Related pages**.
  - The sparkles menu in the toolbar (and the slash menu) runs summarize, improve, fix grammar, shorter,
    longer, continue writing, action items, explain, translate and custom instructions on the selected
    text or the whole page, previews the result, and lets you **Insert below**, **Replace** or **Copy**.
- **Trash**: restore or delete forever (a page that never reached the server disappears at once).
- **Conflicts**: when two devices edit the same lines the server keeps one version and creates
  "<title> (conflict copy)"; it shows a **Conflict** badge in the sidebar, breadcrumb and a banner in the
  page.
- **Settings**: server URL (with a connection test), account and **Log out** (asks first, wipes local data),
  sync now / last sync / pending changes, and **AI access**: create and revoke personal API tokens with
  copyable setup snippets for Claude Code (`claude mcp add --transport http notessync <server>/mcp --header
  "Authorization: Bearer <token>"`) and Claude Desktop (a `claude_desktop_config.json` entry using the
  `mcp-remote` bridge). Right after you create a token, **Connect Claude Code on this Mac** runs
  `claude mcp add --scope user …` for you (replacing an existing `notessync` entry first) and shows the output;
  the token is passed as a process argument and never shown or logged.

### Keyboard

| | |
|---|---|
| ⌘K | search / quick switcher (links the selection when text is selected) |
| ⌘N / ⇧⌘N | new page / new sub-page |
| ⌘[ / ⌘] | back / forward |
| ⌥⌘I | Ask AI panel |
| ⇧⌘A | Ask AI (focuses the question field) |
| ⌘R | sync now |
| ⌘B ⌘I ⌘E ⇧⌘X | bold, italic, code, strike |
| `/` | block menu |
| Tab / ⇧Tab | indent / outdent list item |
| ⌘Z / ⇧⌘Z | undo / redo (text and block operations) |

## Build

Needs Xcode 27 (Swift 6.4) on Apple Silicon, macOS 14 or later to run.

```sh
cd apps/macos
swift build          # debug build
swift test           # unit tests (no network)
./build.sh           # -> dist/app.noindex/Paperloft.app and dist/Paperloft-<version>.dmg
```

`build.sh` runs `swift build -c release`, assembles the `.app` by hand (Info.plist, bundle id
`com.openvibes.paperloft`, version from `VERSION` in the script, minimum macOS 14.0), ad-hoc signs it and makes a DMG with an
Applications link. The app sits in a `.noindex` folder so Spotlight doesn't list it next to the installed one. The icon is generated by `brand/make-brand.py` (Pillow) the first time and cached as
`AppIcon.icns`.

### Tests

`swift test` runs about 150 tests in `NotesSyncCoreTests`: Markdown fixtures (byte-for-byte, read from
`docs/fixtures/markdown/` through `#filePath`) plus a fuzz test, inline Markdown and formatting, editor
operations (split, merge, convert, indent, renumber, shortcuts, slash menu), the SQLite store and FTS5
search, the API client (token refresh, typed errors, logout) against a stubbed `URLProtocol`, the sync
engine against a fake server (applied, merged, conflict copy, rejected, edit during an in-flight push,
pull of a dirty page, purge, batching, offline) and the sync scheduler.

Against a real server (registers a throw-away `devtest_mac_…` user, random password, never printed):

```sh
NOTESSYNC_LIVE_URL=http://<server>:8800 swift test --filter LiveServerTests
```

## Layout

```
Package.swift
Sources/NotesSyncCore/    no UI: models, Markdown, store, API, sync
  Markdown.swift          blocks, parser and serializer (CONTRACT §3)
  InlineMarkdown.swift    inline spans for styling, toggle bold/italic/code/strike/link
  BlockOps.swift          editor operations (Return, Backspace, shortcuts, indent) + slash menu items
  LocalStore.swift        SQLite (pages + sync state, FTS5, key/value), serialized by a lock
  PageTree.swift          sidebar tree, favorites, trash, breadcrumbs
  APIClient.swift         async/await REST client, one refresh on 401 token_expired
  SyncEngine.swift        CONTRACT §5.4 as an actor + SyncCoordinator (debounce, 60 s timer, NWPathMonitor)
Sources/Paperloft/        the SwiftUI app
  AppModel.swift          session, tree, navigation, page actions, search
  Editor/                 EditorModel, BlockNSTextView (one NSTextView per block), slash menu panel
  AI/                     Ask AI panel, transform sheet, Markdown renderer
  Views/                  sidebar, page, quick switcher, trash, login, settings, emoji picker
Tests/NotesSyncCoreTests/
```

## Data

Notes live in `~/Library/Application Support/Paperloft/notes.sqlite` (WAL). Access and refresh tokens
are in the login Keychain (service `com.openvibes.notessync`). Logging out removes both.

## Notes on the Markdown model

- Only the contract's subset is interpreted; anything else (`* bullets`, HTML, setext headings…) stays a
  plain paragraph and is written back unchanged.
- A blank line between two list items is kept (it ends one list and starts the next, and restarts
  numbering); items you create with Return have none. Child indentation is the width of the parent's
  marker: 2 under `- `, 3 under `1.`–`9.`, 4 under `10.`+.
- Empty paragraphs are not stored (Markdown cannot express them); a trailing empty paragraph is always
  shown so there is somewhere to click.

## Development aids

- `NOTESSYNC_SNAPSHOT=/tmp/shot.png [NOTESSYNC_SNAPSHOT_SCENE=page|tall|pdf|table|table-width|ai|switcher|trash|settings|settings-ai|login|
  collections|collection-cards|collection-list|collection-one|collection-empty|collection-300|workspace-tint|
  collection-delete|collection-keys|collection-tidy] [NOTESSYNC_SNAPSHOT_LOOK=light|dark] .build/debug/NotesSync` starts on a throw-away database of sample pages, saves a picture of the window and quits
  (no screen-recording permission needed).
- `NOTESSYNC_PERF=/tmp/copy.sqlite` measures opening, scrolling and typing on the biggest pages of a **copy** of a notes
  database (make one with `sqlite3 notes.sqlite "VACUUM INTO '/tmp/copy.sqlite'"`). `NOTESSYNC_PERF_PAGES=3`,
  `NOTESSYNC_PERF_ONLY=<title>`, `NOTESSYNC_PERF_MODE=open|type` (loops for a profiler),
  `NOTESSYNC_PERF_MODE=lists` (the sidebar and the page of the biggest workspace).
- `NOTESSYNC_QUIET=1` with any of these: no Dock icon, no focus taken, the window at the edge of the screen.
- `NOTESSYNC_SELFTEST=1 .build/debug/NotesSync` drives the real editor (typing, Return, Backspace, shortcuts,
  slash menu, bold, undo, paste) in a real window and prints PASS/FAIL. `NOTESSYNC_SELFTEST=live
  NOTESSYNC_LIVE_URL=http://host:8800` does the same against a server: register, edit, autosync, remote edit,
  collections with a second client, AI, log out.
- Before a version with a new database goes out, try it on a **copy** of real notes. This opens the copy, syncs it
  with a stand-in filled from the copy itself, and prints counts and yes or no, never a title or a text:
  `NOTESSYNC_UPGRADE_DB=/tmp/copy.sqlite swift test --filter UpgradeCheckTests/testACopy`

## Limits in v0.1

- Each block is its own text view, so a text selection cannot span blocks (⌘A selects within a block);
  AI actions on a selection work inside one block, and "whole page" covers everything.
- No drag handles for moving blocks inside a page (cut and paste, or use the sidebar to move pages).
- Images are shown from their URL only (no uploads); tables are raw Markdown text.
- Not notarized; the Keychain item is tied to the ad-hoc signature, so a rebuilt app may ask once.
