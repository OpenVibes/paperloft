<p align="center">
  <img src="brand/paperloft-icon.svg" width="96" height="96" alt="Paperloft icon">
</p>

<h1 align="center">Paperloft</h1>

<p align="center">
  <b>Your notes, under your own roof.</b><br>
  Offline-first notes for Mac and Android, synced through a server you run, with local AI
  and an MCP server so Claude can search and edit them. No cloud, no telemetry.
</p>

<p align="center">
  <a href="https://paperloft.servewell.site/"><b>Website</b></a> ·
  <a href="https://github.com/OpenVibes/paperloft/releases/latest">Download</a> ·
  <a href="#quick-start">Quick start</a> ·
  <a href="#connect-claude-mcp">Connect Claude</a> ·
  <a href="#how-it-works">How it works</a>
</p>

<p align="center">
  <a href="https://github.com/OpenVibes/paperloft/releases/latest/download/Paperloft_demo.mp4">Watch the 62-second launch film (MP4)</a>
</p>

<p align="center">
  <img src="site/images/mac-table.png" width="900" alt="Paperloft on a Mac: a Reading plan page with a table of four books and their pages, ratings and status, and the Ask AI panel answering which book to start with, as a small table with a cited source">
</p>

You write notes on a laptop and a phone, often without a signal, and you want an AI to be able
to read them without handing them to someone else's cloud. Paperloft keeps a full copy of your
notes on every device, syncs them through a small server on a machine you own, runs search and
question answering on that machine with [Ollama](https://ollama.com), and gives Claude (or any MCP
client) tools to search, read and edit them. An edit from Claude syncs like an edit from your phone.

Paperloft was called NotesSync AI before version 0.2.0.

## Features

**Writing**

- **A block editor.** Headings, paragraphs, bulleted, numbered and to-do lists that nest, quotes,
  callouts, code blocks, dividers, images and PDFs. Markdown shortcuts (`# `, `- `, `1. `, `[] `,
  `> `, ```` ``` ````, `---`) and a `/` menu.
- **Tables you edit cell by cell.** `/table` makes a grid: click a cell to type, Tab to the next
  one, right-click (long-press on Android) to add, delete or align rows and columns. Drag a column's
  edge in the header to make it wider or narrower; double-click it on the Mac to fit the text.
  Start a cell with `[ ]` and it becomes a checkbox you can tick.
- **Colour and highlight.** Text and background colours and a highlighter, kept as plain
  Markdown (`[text]{.red}`, `==text==`).
- **Pages in a tree.** Emoji icons, nested sub-pages you drag around, favorites, Trash with restore,
  and Cmd+K to jump anywhere.
- **Page covers.** A banner across the top of a page: one of 17 built-in designs, your own picture, or
  one from the web, moved up or down to fit.
- **PDFs you read in the page.** Import one with `/pdf`, the toolbar, or by dropping it on the page: it
  opens right there, page by page, and syncs to your other devices.
- **Files.** Drop in an image or PDF; Import text reads the text out of it (the PDF's text layer,
  or Tesseract OCR for scans).

**Sync**

- **Offline first.** Every keystroke is saved on the device. When the server is reachable, edits
  are pushed and merged line by line (a three-way merge, like git).
- **Nothing is lost on a clash.** If two devices change the same lines, the server keeps one
  version and saves the other as a conflict copy right next to the page.

**Local AI**

- **Search by words and by meaning.** PostgreSQL full-text search, trigram matching for typos and
  `bge-m3` embeddings, merged with reciprocal rank fusion. Offline, the apps fall back to local
  full-text search.
- **Ask AI.** Questions over all your notes or one page tree, answered by `qwen2.5:7b` only from
  your notes, with numbered citations. It says so when your notes don't contain the answer.
- **AI actions.** Summarize, improve, fix grammar, shorter, longer, continue writing, action items,
  translate, or your own instruction, on a page or a selection.
- **Your note-taking taste.** Describe how you like notes written; the in-app AI and any agent over
  MCP read it before writing.

**Agents**

- **20 MCP tools.** Search, read, create, edit, move and delete pages, build and change tables,
  upload files and read their text. See [Connect Claude](#connect-claude-mcp).

| | |
|---|---|
| ![A Getting started page in the Mac app with lists, to-dos, a quote and a tip callout](site/images/mac-page.png) | ![The Ask AI panel answering "What are the open tasks in my project notes?" with two cited sources](site/images/mac-ai.png) |
| A page with the sidebar page tree. | Ask AI, answering from your notes with sources. |
| ![The Cmd+K page switcher listing recent pages](site/images/mac-switcher.png) | ![The Trash view listing a deleted page with a restore button](site/images/mac-trash.png) |
| Cmd+K to search and jump to any page. | Trash, where deleted pages come back. |

<sub>Screenshots show the macOS app with made-up demo notes.</sub>

## Quick start

You need Docker with Compose v2, and [Ollama](https://ollama.com) on the same machine.

1. Pull the two models:

   ```bash
   ollama pull bge-m3
   ```

   ```bash
   ollama pull qwen2.5:7b
   ```

2. Get the server and make its settings file:

   ```bash
   git clone https://github.com/OpenVibes/paperloft
   cd paperloft/server
   cp .env.example .env
   ```

   In `.env`, set a strong `POSTGRES_PASSWORD` (and the same password inside `DATABASE_URL`) and
   a `JWT_SECRET` from `openssl rand -hex 32`.

3. Start it:

   ```bash
   docker compose up -d --build
   ```

4. Check it answers:

   ```bash
   curl http://127.0.0.1:8800/api/v1/health
   ```

5. Install the apps from [Releases](https://github.com/OpenVibes/paperloft/releases/latest), open
   one, enter `http://<server>:8800` and choose **Create account**. The first account is always
   allowed; after that, registration is closed unless you set `ALLOW_REGISTRATION=true`.

## Apps

| Platform | Download | Notes |
|---|---|---|
| macOS 14+, Apple silicon | [`Paperloft-mac.dmg`](https://github.com/OpenVibes/paperloft/releases/latest/download/Paperloft-mac.dmg) | Native SwiftUI, SQLite with FTS5 on the device. Ad-hoc signed and not notarised: the first time, right-click the app and choose **Open**. |
| Android 10+ | [`Paperloft-android.apk`](https://github.com/OpenVibes/paperloft/releases/latest/download/Paperloft-android.apk) | Kotlin and Jetpack Compose, Room with FTS4, background sync with WorkManager. Allow installing from your browser or file manager. |

Coming from NotesSync AI 0.1.0: the Mac app moves your local notes over on first launch. On
Android, Paperloft installs as a new app; let the old app finish syncing, sign in to Paperloft,
then uninstall the old one.

## Connect Claude (MCP)

In either app open **Settings → AI access**, create a token and copy the command. For Claude Code:

```bash
claude mcp add --transport http notessync http://<server>:8800/mcp --header "Authorization: Bearer nsk_..."
```

The Mac app can run it for you. The tools:

| Tools | What they do |
|---|---|
| `search_notes`, `read_page`, `list_pages`, `get_page_tree`, `list_recent`, `find_related` | Find and read pages (hybrid, keyword or semantic search). |
| `create_page`, `update_page`, `edit_page`, `append_to_page`, `move_page`, `delete_page`, `restore_page` | Write and organise pages; `edit_page` applies exact find-and-replace edits all together or not at all. |
| `create_table`, `update_table` | Add a table, or change one: replace rows, set single cells, add rows, realign, set column widths, delete. |
| `ask_notes` | A question answered only from your notes, with citations. |
| `upload_file`, `import_text` | Attach an image or PDF, and read the text inside one. |
| `get_note_taste`, `update_note_taste` | Read or change how you like your notes written. |

[`docs/MCP.md`](docs/MCP.md) has Claude Desktop setup and examples.

## Settings

Set in `server/.env` (see [`server/.env.example`](server/.env.example)):

| Variable | Default | What it does |
|---|---|---|
| `POSTGRES_PASSWORD` | (required) | Database password, also used in `DATABASE_URL`. |
| `DATABASE_URL` | (required) | `postgresql+asyncpg://notessync:<password>@127.0.0.1:5433/notessync` |
| `JWT_SECRET` | (required) | Signs access tokens. Use `openssl rand -hex 32`. |
| `ALLOW_REGISTRATION` | `false` | Let anyone create an account. The first account is always allowed. |
| `OLLAMA_URL` | `http://127.0.0.1:11434` | Where Ollama runs. |
| `EMBED_MODEL` | `bge-m3` | Embedding model (1024 dimensions). |
| `LLM_MODEL` | `qwen2.5:7b` | Model for Ask AI and AI actions. |
| `PORT` | `8800` | Port the API listens on. |
| `MAX_UPLOAD_BYTES` | `26214400` | Largest file you can upload (25 MB). |
| `OCR_LANGUAGES` | `eng` | Tesseract languages for Import text, such as `eng+hin`. |

[`server/README.md`](server/README.md) covers the admin CLI, backups and tests.

## How it works

```
 Mac app (SQLite + FTS5) ───┐                         ┌─ PostgreSQL 17 + pgvector  (127.0.0.1:5433)
                            ├── HTTP /api/v1 ──► Server ┤
 Android app (Room + FTS4) ─┘     :8800                └─ Ollama: bge-m3 (embeddings), qwen2.5:7b (answers)
                                    ▲
 Claude Code / Desktop ─── MCP (Streamable HTTP, /mcp)
```

1. Each app keeps every page locally, with the server revision it last saw and a "dirty" flag.
2. Sync is push, then pull: the server merges pushed edits line by line and gives every change an
   increasing sequence number, so each device pulls only what changed since its last sync.
3. A couple of seconds after a page changes, the server splits it into Markdown-aware chunks (by
   heading, never splitting a code block) and re-indexes them for search and Ask AI.
4. MCP edits go through the same merge as app edits, so they show up on every device.

All three parts follow one spec: [`docs/CONTRACT.md`](docs/CONTRACT.md).

## Security and privacy

- Passwords are hashed with Argon2id. Access tokens are short-lived JWTs with rotating refresh
  tokens; `nsk_` API tokens are stored as hashes and revoked one by one in the apps.
- Your notes, files, embeddings and AI requests stay on your server and your Ollama. Nothing is
  sent anywhere else, and there's no telemetry.
- PostgreSQL listens on `127.0.0.1` only.
- The apps talk plain HTTP. Keep the server on a private network such as Tailscale or WireGuard;
  don't expose port 8800 to the internet.

## Development

| Part | Needs | Test and build |
|---|---|---|
| Server | Docker | `cd server && docker compose run --rm --no-deps api python -m pytest -q` |
| macOS | macOS 14+, Swift 6 (Xcode or Command Line Tools), Pillow for the icon | `cd apps/macos && swift test && ./build.sh` (writes `dist/Paperloft.app` and a DMG) |
| Android | JDK 21, Android SDK (platform 35) | `cd apps/android && ./build.sh test`, `./build.sh debug`, `./build.sh release` |

Release APKs are signed with a key from `apps/android/keystore/keystore.properties`, which is not
in the repository; `apps/android/make-key.sh` creates one. The logo and every icon size come from
[`brand/make-brand.py`](brand/make-brand.py).

```
server/        FastAPI app, Alembic migrations, tests, Docker Compose
apps/macos/    SwiftUI app (NotesSyncCore: Markdown, tables, sync, local store)
apps/android/  Kotlin + Compose app (markdown/: parser, tables; app/: UI, Room, sync)
docs/          CONTRACT.md (data model, Markdown subset, sync, API), MCP.md
brand/         Logo source and generator
site/          Website (GitHub Pages)
```

## License

[MIT](LICENSE). Not affiliated with Anthropic, Notion or Ollama.
