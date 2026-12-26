# Paperloft — MCP Server Guide

Paperloft exposes a built-in **Model Context Protocol (MCP)** server over **Streamable HTTP** at `/mcp` on the sync server (default port `8800`). Any MCP-compatible AI client (such as Claude Code or Claude Desktop) can search, read, create, edit, organize, and ask questions about your notes.

Every write made through MCP goes through the exact same page service as sync: it creates a `page_revisions` entry (`source = "mcp"`), increments `rev` and `seq`, queues background re-indexing, and syncs to your macOS and Android apps automatically.

---

## 1. Create a Personal API Token (`nsk_…`)

MCP clients authenticate using `Authorization: Bearer <token>` with a personal API token (`nsk_…`) or an access JWT. Personal API tokens do not expire and can be revoked individually at any time.

### Option A: Using the server CLI

Run inside `server/`:

```bash
docker compose exec api python -m app.cli create-token <username> "Claude Code"
```

Example output:

```text
Created token 'Claude Code' (id=3b9e...) for 'alice'.
Token (shown once): nsk_AbCdEf...
```

Add `--app "Hookmill"` to make a key for one app: see [Collections](#collections).

### Option B: Using the REST API (or app Settings → AI access)

1. Log in (if you do not already have an access JWT):

```bash
curl -s -X POST http://<server>:8800/api/v1/auth/login \
  -H "Content-Type: application/json" \
  -d '{"username":"alice","password":"your-password","device_name":"CLI"}'
```

2. Create a token:

```bash
curl -s -X POST http://<server>:8800/api/v1/tokens \
  -H "Authorization: Bearer <access_jwt>" \
  -H "Content-Type: application/json" \
  -d '{"name":"Claude Code"}'
```

Response (`201 Created`):

```json
{
  "id": "b1f2d9b8-...",
  "name": "Claude Code",
  "app_name": null,
  "token": "nsk_...",
  "created_at": "2026-12-01T16:30:00.123Z"
}
```

Save the `nsk_…` token immediately; it is stored hashed and shown only once. To revoke a token later, call `DELETE /api/v1/tokens/{id}`.

### Collections

A collection is a workspace kept for the pages of one app. Give a key an app name, with
`"app_name": "Hookmill"` when you create it, later with `PATCH /api/v1/tokens/{id}`, or in **Settings → AI access**,
and new pages written with that key go into the *Hookmill* collection. It is made with the first page.
You can rename it, and the app still finds it.

A new page goes, in this order: under its `parent_id`; into the `collection` or `workspace_id` that was named;
into the collection of the key's app; into Personal. A key without an app works as before. Pages that are
already there never move by themselves.

---

## 2. Connect Claude Code

Run:

```bash
claude mcp add --transport http notessync http://<server>:8800/mcp \
  --header "Authorization: Bearer <token>"
```

Replace `<server>` with your server's hostname or Tailscale IP (e.g. `127.0.0.1` or `notes-box.tailnet.ts.net`) and `<token>` with your `nsk_…` token.

Verify the connection in Claude Code with `/mcp` or ask Claude to call `list_pages` or `search_notes`.

---

## 3. Connect Claude Desktop

Claude Desktop spawns local stdio MCP servers via `claude_desktop_config.json`:
- macOS: `~/Library/Application Support/Claude/claude_desktop_config.json`
- Linux: `~/.config/Claude/claude_desktop_config.json`
- Windows: `%APPDATA%\Claude\claude_desktop_config.json`

### Using `mcp-remote` (works over plain HTTP on Tailscale / localhost)

```json
{
  "mcpServers": {
    "notessync": {
      "command": "npx",
      "args": [
        "-y",
        "mcp-remote",
        "http://<server>:8800/mcp",
        "--allow-http",
        "--header",
        "Authorization: Bearer <token>"
      ]
    }
  }
}
```

> **Note:** `--allow-http` is required by `mcp-remote` when connecting to non-`localhost` plain HTTP URLs inside a private Tailscale network. If you terminate TLS in front of port `8800` (e.g. via `tailscale serve`), use `https://...` and you can also connect directly as a native Remote MCP integration if your Claude Desktop version supports custom remote URLs with Bearer headers.

Restart Claude Desktop after saving `claude_desktop_config.json`.

---

## 4. Available Tools

All page IDs are lowercase UUID v4 strings.

| Tool | Inputs | Description |
|---|---|---|
| `list_workspaces` | none | List active workspaces and collections with id, icon, name, kind (`own`, or `app` for a collection), page count, sort order, and rev. |
| `create_workspace` | `name`, `icon?`, `color?`, `cover?` | Create a new workspace and return its `id` and `rev`. An app's own collection needs no call: it makes itself. |
| `update_workspace` | `workspace_id`, `name?`, `icon?`, `color?`, `cover?`, `after_workspace_id?` | Rename a workspace or collection, change its icon, color or cover (`""` removes), or reorder it after another one. |
| `delete_workspace` | `workspace_id` | Delete a workspace and move all its pages safely back to Personal (`workspace_id = null`). Never deletes or trashes notes. |
| `list_pages` | `parent_id?`, `workspace_id?`, `include_trash?` (`false`) | List direct children of `parent_id` (omit/`"root"` for top-level pages). Filter top-level pages by `workspace_id` (UUID, workspace name, or `"personal"`). |
| `get_page_tree` | `root_id?`, `workspace_id?`, `max_depth?` (`3`) | Return an indented Markdown outline of active pages with IDs. When workspaces exist and no filter is given, groups pages under each workspace, Personal, then each collection. |
| `search_notes` | `query`, `mode?` (`"hybrid"`), `limit?` (`10`), `workspace_id?` | Search notes (`hybrid`, `keyword`, or `semantic`), optionally scoped to a workspace (UUID, name, or `"personal"`). |
| `read_page` | `page_id`, `with_line_numbers?` (`false`) | Read page metadata (`rev`, `parent_id`, `workspace`, `updated_at`), child pages, and full Markdown content. |
| `create_page` | `title`, `content?` (`""`), `parent_id?`, `workspace_id?`, `collection?`, `icon?`, `cover?` | Create a new page and return its `id` and `rev`. Sub-pages inherit their parent's workspace. `collection` takes a name or UUID and is made if no such name exists; give it or `workspace_id`, not both. Without either, see [Collections](#collections). |
| `update_page` | `page_id`, `title?`, `content?`, `icon?`, `cover?`, `is_favorite?`, `expected_rev?` | Replace specified fields on a page. `cover` is the banner: `preset:<name>`, `nsfile://<id>` (from `upload_file`) or an https picture URL, optionally `#y=<0-100>`; `""` removes it. Pass `expected_rev` to fail fast if a device edited the page since your last read. |
| `edit_page` | `page_id`, `edits: [{old_text, new_text}]`, `expected_rev?` | Atomically apply ordered exact find-and-replace edits. Each `old_text` must match **exactly once** (otherwise zero edits are applied and an error explains why). |
| `append_to_page` | `page_id`, `content`, `under_heading?` | Append Markdown to the end of the page or the end of a specific heading section. |
| `create_table` | `page_id`, `columns`, `rows`, `align?`, `under_heading?`, `intro?` | Add a table (shown as an editable grid in the apps) at the end of the page or a section. Cells are inline Markdown, one line each; a body cell starting with `[ ]` or `[x]` is a checkbox the apps let the user tick. |
| `update_table` | `page_id`, `table_number?`, `columns?`, `rows?`, `append_rows?`, `set_cells?`, `align?`, `delete?` | Change the n-th table on a page: replace header or rows, add rows, set single cells (`{row, column, text}`, row 0 = header, column by number or name), realign, or delete it. |
| `move_page` | `page_id`, `new_parent_id?` (`null`), `workspace_id?`, `after_page_id?` | Move a page between workspaces, out to Personal (`workspace_id="personal"`), into a parent page, and/or reorder right after a sibling. Rejects cycles. |
| `delete_page` | `page_id`, `permanent?` (`false`) | Move a page to Trash, or permanently purge the page and its subtree when `permanent=true`. |
| `restore_page` | `page_id` | Restore a trashed page from Trash. |
| `list_recent` | `limit?` (`10`), `workspace_id?` | List the most recently updated active pages, optionally scoped to a workspace or `"personal"`. |
| `find_related` | `page_id`, `limit?` (`5`) | Find semantically similar pages using pgvector embeddings. |
| `ask_notes` | `question`, `page_id?`, `workspace_id?` | Server-side RAG answer grounded in your notes (scoped to `page_id`'s subtree or `workspace_id`) with `[n]` citations. |
| `upload_file` | `filename`, `content_base64`, `page_id?` | Upload an image or PDF (max 25 MB). Returns the `nsfile://` Markdown to insert; with `page_id`, also appends it to that page. |
| `import_text` | `file_id?` \| `content_base64?`, `page_id?`, `under_heading?`, `title?`, `collection?` | Extract the text of an image or PDF (PDF text layer, OCR for scans and images). Returns the text, appends it to `page_id`, or, with `title` or `collection`, keeps it as a new page. |
| `get_note_taste` | none | Read the user's note-taking taste (structure, formatting, tone, thought process). Read it before writing notes. |
| `update_note_taste` | `taste` | Replace the note-taking taste. Only when the user asks. |

---

## 5. Tool Call Examples

### Search and read

```json
{
  "name": "search_notes",
  "arguments": {
    "query": "sync conflict merge",
    "mode": "hybrid",
    "limit": 5
  }
}
```

```json
{
  "name": "read_page",
  "arguments": {
    "page_id": "4f0c2a8e-8a39-4a8e-9a7e-0f6d1c2b3a4d",
    "with_line_numbers": true
  }
}
```

### Create and make an atomic targeted edit

```json
{
  "name": "create_page",
  "arguments": {
    "title": "Q4 Release Checklist",
    "icon": "🚀",
    "content": "# Tasks\n\n- [ ] Finalize API docs\n- [ ] Run load tests\n"
  }
}
```

```json
{
  "name": "edit_page",
  "arguments": {
    "page_id": "4f0c2a8e-8a39-4a8e-9a7e-0f6d1c2b3a4d",
    "expected_rev": 1,
    "edits": [
      {
        "old_text": "- [ ] Finalize API docs",
        "new_text": "- [x] Finalize API docs"
      }
    ]
  }
}
```

### Write into a collection by name

```json
{
  "name": "create_page",
  "arguments": {
    "title": "Launch thread",
    "collection": "Hookmill",
    "content": "Seven posts, one idea each.\n"
  }
}
```

### Append under a heading

```json
{
  "name": "append_to_page",
  "arguments": {
    "page_id": "4f0c2a8e-8a39-4a8e-9a7e-0f6d1c2b3a4d",
    "under_heading": "Tasks",
    "content": "- [ ] Tag release v0.1.0"
  }
}
```

### Ask a scoped question

```json
{
  "name": "ask_notes",
  "arguments": {
    "question": "What tasks are still open?",
    "page_id": "4f0c2a8e-8a39-4a8e-9a7e-0f6d1c2b3a4d"
  }
}
```
