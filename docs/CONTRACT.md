# Paperloft: shared contract

This file is the single source of truth that the server, the macOS app, the Android app and the MCP
server are built against. If code and this file disagree, the code is wrong. Change this file first,
then every component.

Paperloft is a Notion-style note app: nested pages, a block editor, offline-first clients, a sync
server, and AI that can search, read and edit every note (through the apps and through MCP).

```
apps/macos     SwiftUI app (.dmg)            ┐
apps/android   Kotlin + Compose app (.apk)   ├── HTTP/JSON  ──>  server/  FastAPI + PostgreSQL (pgvector)
AI agents      MCP over Streamable HTTP      ┘                            + Ollama (embeddings, LLM)
```

---

## 1. Conventions

- Base path: every endpoint lives under `/api/v1`, except MCP at `/mcp` and the health check.
- JSON only, UTF-8, **snake_case** keys. Clients must ignore response fields they do not know
  (the server may add fields, e.g. `index_pending` in the health check).
- IDs: UUID v4 strings, lowercase, with hyphens. **Clients generate page IDs** (so pages can be created offline).
- Timestamps: RFC 3339 in UTC with milliseconds and a `Z`, e.g. `2026-12-01T16:20:00.123Z`.
  Parsers must also accept timestamps without milliseconds.
- Errors: HTTP status plus a body

  ```json
  { "error": { "code": "invalid_credentials", "message": "Wrong username or password." } }
  ```

  Codes used: `invalid_request` (400/422), `invalid_credentials` (401), `token_expired` (401),
  `unauthorized` (401), `forbidden` (403), `not_found` (404), `conflict` (409),
  `registration_closed` (403), `payload_too_large` (413), `rate_limited` (429),
  `ai_unavailable` (503), `ocr_unavailable` (503), `internal` (500).
- Auth header: `Authorization: Bearer <token>`. A token is either a short-lived access JWT
  (from login) or a personal API token (`nsk_...`, for AI agents and scripts). Every endpoint
  except `/api/v1/health`, `/api/v1/auth/register`, `/api/v1/auth/login` and `/api/v1/auth/refresh`
  requires one.
- Limits: page `content` ≤ 1 MB, `title` ≤ 500 chars, push batch ≤ 100 changes, pull `limit` ≤ 500.
- The server URL is configured by the user in each app (default placeholder `http://your-server:8800`).
  It is plain HTTP inside a private network (Tailscale). Apps must allow cleartext HTTP to the
  configured host (macOS ATS exception, Android network security config).
- Default server port: **8800**.

---

## 2. Data model

### 2.1 Page

Pages are notes; they nest through `parent_id` (a page with children is also a normal page with its
own content, like Notion) and can optionally belong to a Workspace via `workspace_id` (since 0.5.0).
A page with `workspace_id: null` (or a sub-page whose root ancestor has `workspace_id: null`) lives in
**Open**.

```json
{
  "id": "4f0c2a8e-8a39-4a8e-9a7e-0f6d1c2b3a4d",
  "parent_id": null,
  "workspace_id": "9b1deb4d-3b7d-4bad-9bdd-2b0d7b3dcb6d",
  "title": "Project ideas",
  "icon": "💡",
  "cover": "preset:dusk",
  "content": "# Ideas\n\n- [ ] Ship v1\n",
  "sort_order": 1024.0,
  "is_favorite": false,
  "created_at": "2026-12-01T16:20:00.123Z",
  "updated_at": "2026-12-01T16:25:12.004Z",
  "deleted_at": null,
  "purged": false,
  "rev": 3,
  "seq": 118
}
```

| Field | Type | Notes |
|---|---|---|
| `id` | uuid | client-generated, immutable |
| `parent_id` | uuid \| null | null = top level. Must not create a cycle (server rejects with `invalid_request`). |
| `workspace_id` | uuid \| null | null = **Personal** (not in any workspace). Sub-pages inherit their root ancestor's effective `workspace_id`. Deleting a workspace moves its pages back to Personal (`null`); referencing a missing/purged workspace on push coerces to `null`. |
| `title` | string | may be empty (apps show "Untitled") |
| `icon` | string \| null | one emoji, or null |
| `cover` | string \| null | the banner across the top of the page (since 0.3.0), see below |
| `content` | string | Markdown, see §3. Does **not** repeat the title. |
| `sort_order` | number (double) | order among siblings, ascending. Insert between a and b: `(a+b)/2`; append: `last + 1024`; first: `first - 1024`. Ties break by `created_at`, then `id`. |
| `is_favorite` | bool | shown in the Favorites section |
| `created_at` | timestamp | set by the creating client |
| `updated_at` | timestamp | last edit time, set by the editing client (or by the server for MCP/AI edits) |
| `deleted_at` | timestamp \| null | non-null = in Trash. Trashing a page trashes its subtree in the UI (children keep their own `deleted_at` null but are hidden because an ancestor is trashed). Restoring clears it. |
| `purged` | bool | true = permanently deleted tombstone (title/content emptied). Clients delete it locally. Never un-purged. |
| `rev` | int | server revision of this page, starts at 1, +1 for every accepted change. `0` on the client means "never synced". |
| `seq` | int | server-global change sequence number of the latest change to this page or workspace. Only the server sets it; clients store the highest one they have seen as their sync cursor. |

Compatibility: a pushed change **without** a `workspace_id` key (apps before 0.5.0) keeps the server's
`workspace_id`. Apps upgrading to 0.5.0 reset their pull cursor once to receive all workspaces and
`workspace_id` assignments. For a **new** page without the key, see §2.3.

**Covers.** `cover` is one of
- `preset:<name>`: a built-in fill. Colours: `gray` #E4E3E0, `brown` #EADBD1, `orange` #F8DCC4,
  `yellow` #FBEBB8, `green` #D5EAD6, `blue` #D2E3F1, `purple` #E3D9F0, `pink` #F4DCE6, `red` #F6D6D2.
  Gradients (top-left to bottom-right): `loft` #2A3BD6→#5B7CF5, `highlighter` #FFE14D→#FFB648,
  `dusk` #2A3BD6→#D14D8A, `sea` #0F7C8C→#3B5BDB, `meadow` #2F9E6B→#B8D96A, `ember` #D9482B→#F2A93B,
  `night` #14182B→#2E3560, `sand` #EFE6D2→#D9C7A3. Artwork (since 0.7.0; `brand/covers/<name>.webp`, 2400 x 900,
  and `<name>-thumb.webp`, drawn by `brand/make-covers.py`), with the height kept in view when cropped, in percent:
  geometric `tiles` 50, `ribbons` 50, `facets` 50, `blocks` 50, `overprint` 50, `arches` 50;
  nature `ridges` 45, `dunes` 46, `pines` 86, `harbour` 50, `valley` 50, `poppies` 54;
  space `saturn` 50, `eclipse` 50, `earthrise` 43, `nebula` 45, `spiral` 50, `starchart` 50.
  Apps draw a name they do not know as `gray`.
- `nsfile://<id>`: an uploaded picture (§6.6).
- an `http://` or `https://` picture URL.

Any of them may end in `#y=<0-100>`: the part of a picture that shows when it is cropped to the banner
(0 = top, 50 = middle, the default, 100 = bottom). Max 2048 characters; anything else is rejected with
`invalid_request`. "Add cover" in every app picks one of the six geometric artworks at random.

Compatibility: a pushed change **without** a `cover` key (apps before 0.3.0) keeps the server's cover;
`null` or `""` removes it. Apps that add the field pull everything again once (cursor back to 0), because
pages pulled by the older version lost their cover.

The server additionally keeps (not on the wire): owner `user_id`, full revision history
(`page_revisions`: id, rev, all fields, `device_id`, `source` = `app|mcp|ai|api`, `created_at`, and since
0.9.0 the API key a change came through with the app that key was for at the time),
and the search index (§6).

### 2.2 Workspace

Since 0.5.0, pages can be grouped into named **Workspaces** with optional emoji icons. Workspaces are
synced separately from pages using the same global `seq` sequence, so search, AI RAG, Quick Switcher,
recent pages, and Trash never treat a workspace as a note page.

```json
{
  "id": "9b1deb4d-3b7d-4bad-9bdd-2b0d7b3dcb6d",
  "name": "Engineering",
  "icon": "🛠️",
  "sort_order": 1024.0,
  "created_at": "2026-12-26T02:00:00.000Z",
  "updated_at": "2026-12-26T02:05:00.000Z",
  "purged": false,
  "rev": 1,
  "seq": 119,
  "kind": "own",
  "app_name": null,
  "color": null,
  "cover": null
}
```

| Field | Type | Notes |
|---|---|---|
| `id` | uuid | client-generated, immutable |
| `name` | string | max 120 characters |
| `icon` | string \| null | one emoji (max 64 chars), or null |
| `sort_order` | number (double) | order in the sidebar, ascending; ties break by `created_at`, then `id` |
| `created_at` | timestamp | set by the creating client |
| `updated_at` | timestamp | last edit time |
| `purged` | bool | true = deleted tombstone. Deleting a workspace clears `workspace_id = null` on all of its pages (moving them back to Personal) without trashing or deleting them. |
| `rev` | int | server revision, starts at 1 |
| `seq` | int | drawn from the same global sequence (`page_seq`) as pages |
| `kind` | `own` \| `app` | since 0.9.0. `app` = a **collection** (§2.3). Set when the workspace is made, never changed later |
| `app_name` | string \| null | since 0.9.0. The app a collection is for, max 100 characters; null when `kind` is `own`. Never changed later |
| `color` | string \| null | since 0.9.0. One of `gray`, `brown`, `orange`, `yellow`, `green`, `blue`, `purple`, `pink`, `red`, or null |
| `cover` | string \| null | since 0.9.0. The same values as a page's `cover` (§2.1) |

### 2.3 Collections (0.9.0)

A **collection** is a workspace of kind `app`: the place for the pages of the app its `app_name` names.
In every other way it is a workspace: the same table, the same sync, the same `workspace_id` on a page.
A person can rename it, give it an icon, a color and a cover, move pages in and out, and delete it.

- An account has at most one live collection per app. Names are compared without regard to case and
  outer spaces. Renaming a collection changes `name`, not `app_name`, so the app keeps finding it.
- **Where a new page goes**, in this order: (1) under its parent, if it has one; (2) in the workspace or
  collection that was named; (3) in the collection of the app its API key is for (§4), which is made with
  the first page; (4) in Personal. A key for no app works as it did before 0.9.0.
- The server never moves a page that is already there. Pages an app wrote into Personal earlier move only
  when a person asks for it (§6.4).
- Deleting a collection works like deleting a workspace. The app's next page makes a new, empty one.

**Rules for old clients** (apps before 0.9.0, which do not know the four new fields):
- They ignore the new fields and show a collection as an ordinary workspace.
- A pushed workspace **without** a `color` or `cover` key keeps the server's value; `null` or `""` clears it.
  A new client that does not know its value yet (a record stored by an older version) must leave the key out.
- `kind` and `app_name` count only in the push that makes the workspace. Later pushes may leave them out or
  send anything: they are ignored.
- If a client makes a second collection for an app that has one, the server keeps it as an `own` workspace
  with its pages, and answers with that.
- The upgrade changes no `rev` and no `seq`, so nobody has to pull again. A client that starts to store the
  new fields sets its cursor back to 0 once, because it dropped them from what it pulled before.

### 2.4 User

```json
{ "id": "uuid", "username": "alice", "created_at": "..." }
```

Usernames: 3–32 chars, `[a-z0-9_.-]`, stored lower-case. Passwords: 8–256 chars, hashed with Argon2id.

---

## 3. Content format (Markdown subset)

Page content is Markdown. All three editors parse it into blocks and serialize blocks back to
Markdown, so they must agree on this subset. Anything else is kept as a plain paragraph and
round-trips unchanged.

| Block | Markdown | Notes |
|---|---|---|
| Heading 1/2/3 | `# `, `## `, `### ` | |
| Paragraph | plain text | consecutive non-blank lines form one paragraph (soft breaks kept) |
| Bulleted list item | `- ` | nesting: 2 spaces per level |
| Numbered list item | `1. ` | serializers write `1.` `2.` … in order; nesting: 3 spaces per level |
| To-do | `- [ ] ` / `- [x] ` | nesting like bullets |
| Quote | `> ` | multi-line: every line prefixed |
| Callout | `> [!NOTE]`, `> [!TIP]`, `> [!IMPORTANT]`, `> [!WARNING]`, `> [!CAUTION]` then `> text` lines | GitHub alert syntax; apps show an icon and tinted box |
| Code | fenced with ```` ``` ```` and optional language | content is never parsed |
| Divider | `---` | |
| Image | `![alt](url)` on its own line | `url` is `https://…` or an uploaded file `nsfile://<file-id>` (§6.6) |
| Table | GFM pipe table | shown as an editable grid; a table nobody edits round-trips byte for byte, an edited one is rewritten in the canonical form below |

Canonical table form (what the apps' grid and the MCP table tools write): `| a | b |` rows with one space
inside each pipe, every column padded with spaces to its widest cell (width counted in Unicode code
points, minimum 3), a delimiter row of dashes (`:---`, `:---:`, `---:` for left, center, right), a `|`
inside a cell written as `\|`, no line breaks in cells. Rows shorter than the header are padded with empty
cells; a row longer than the header widens it with empty header cells. Text whose second line is not a
delimiter row is not a table and stays raw text.

Column widths: when the user has set them (by dragging a column's edge in the header), the line right
under the table, with no blank line between, is `<!-- widths: 120 - 340 -->`: one entry per column, a
whole number of points/dp from 40 to 2000, or `-` for automatic. Readers clamp numbers to that range,
treat missing entries as automatic and drop extra ones; writers leave the line out when every column is
automatic. The line belongs to the table block: it moves with its columns, is kept by `update_table`
while the number of columns stays the same, is not indexed for search, and is left out when a table is
copied for other apps. Older apps show it as a line of text.

Checkbox cells: a body cell (not the header) whose text starts with `[ ]`, `[x]` or `[X]`, followed by
the end of the cell or a space, is shown as a checkbox the user can tick; the rest of the cell, without
its leading spaces, is the label beside it (inline Markdown as usual). Ticking rewrites only the marker,
as `[x]` or `[ ]`. `[x](url)` and `[ ]x` are ordinary text. Older apps show the marker as plain text.

Inline: `**bold**`, `*italic*`, `` `code` ``, `~~strike~~`, `[text](https://…)`, and page links
`[Title](page://<page-id>)` (clicking opens that page).

- Uploaded PDFs are links: `[📄 report.pdf](nsfile://<file-id>)`. Alone in its paragraph such a link is shown
  as the document itself, to read in the page (with the name, the page number and "open in another app");
  inside other text it is a link that downloads the file and opens it.
- Highlighter: `==text==` (yellow background).
- Colors are pandoc bracketed spans: `[text]{.red}` for the text color, `[text]{.bg-yellow}` for the
  background, `[text]{.red .bg-yellow}` for both. Colors: `gray`, `brown`, `orange`, `yellow`,
  `green`, `blue`, `purple`, `pink`, `red`. Other inline Markdown may sit inside the brackets.
  Unknown classes leave the span as plain text, so it round-trips unchanged.

Canonical serialization (what serializers emit): blocks separated by one blank line, except list
items (bulleted, numbered and to-do, at any depth) that follow another list item, which are separated
by a single newline. A blank line between two list items is meaningful: it ends one list and starts
another, so parsers record it on the second item (e.g. `blank_line_before`) and serializers write it
back; new items created in the editor (Enter on a list item) have no blank line before them. A single
trailing newline ends non-empty content (empty content is the empty string); no trailing spaces.
Nested items are indented by the width of the parent's marker: 2 spaces under `- ` and `- [ ] `,
3 spaces under `1. `…`9. `, 4 under `10. `…`99. `. Numbered items are renumbered 1, 2, 3… within each
run of numbered siblings (a blank line or a non-numbered sibling starts a new run). Round-trip fixtures live in
`docs/fixtures/markdown/`; every editor's parser + serializer must reproduce each fixture
byte-for-byte.

---

## 4. Auth

### `POST /api/v1/auth/register`
Request `{ "username": "alice", "password": "…", "device_name": "MacBook" }`
→ `201` with the same body as login. Allowed only when the server has **no users yet** or
`ALLOW_REGISTRATION=true`; otherwise `403 registration_closed`.

### `POST /api/v1/auth/login`
Request `{ "username": "alice", "password": "…", "device_name": "Pixel" }` →
```json
{
  "user": { "id": "…", "username": "alice", "created_at": "…" },
  "access_token": "<JWT>",
  "refresh_token": "<opaque>",
  "expires_in": 3600
}
```
Wrong username or password → `401 invalid_credentials` (same message for both). Five failures for
a username within 15 minutes → `429 rate_limited` for 15 minutes.

### `POST /api/v1/auth/refresh`
Request `{ "refresh_token": "…" }` → same body as login, with a **new** refresh token (rotation; the
old one stops working). Unknown/expired/reused → `401 unauthorized` (client must log in again).
Refresh tokens last 90 days. Access tokens last 1 hour; an expired one gives `401 token_expired`, and
the client refreshes once and retries.

### `POST /api/v1/auth/logout`
Request `{ "refresh_token": "…" }` → `204`.

### `GET /api/v1/me` → `{ "user": {…} }`

### Note-taking taste
A free-form text (at most 20000 characters) in which the user describes how they take notes: structure,
formatting, tone, how they think. The in-app AI adds it to its prompt, and MCP clients read it with
`get_note_taste` before writing.
- `GET /api/v1/me/taste` → `{ "taste": "…", "updated_at": "…" | null }`
- `PUT /api/v1/me/taste` `{ "taste": "…" }` → the same body. Empty text clears it.

### Personal API tokens (for AI agents / MCP)
- `POST /api/v1/tokens` `{ "name": "Claude on Mac", "app_name": null }` → `201 { "id", "name", "app_name", "token": "nsk_…", "created_at" }`
  (the token is shown only once; stored hashed). `app_name` is optional (since 0.9.0): the app this key is
  for. New pages it writes go into that app's collection (§2.3).
- `GET /api/v1/tokens` → `{ "tokens": [ { "id", "name", "app_name", "created_at", "last_used_at" } ] }`
- `PATCH /api/v1/tokens/{id}` `{ "app_name": "Hookmill" }` → the token as in the list (since 0.9.0; a person,
  not an `nsk_` token). `null` or `""` takes the app off. It counts for pages written from then on.
- `DELETE /api/v1/tokens/{id}` → `204`

Server CLI (run inside the server container): `create-user <username>` (prompts for a password),
`create-token <username> <name> [--app <app>]`, `reindex [--all]`.

### 4.1 Accounts, people and browsers (0.8.0)
Every account has its own notes; nobody, the owner included, can read another account's. The **first
account is the owner** (on an older server: the oldest account). A new account needs an empty server,
`ALLOW_REGISTRATION=true`, or an invite from the owner: `register` also takes `display_name` and
`invite` (the code). `user` now also carries `display_name` and `is_owner`; older apps ignore them.

**Browsers** sign in with a cookie instead of tokens: `paperloft_session`, HttpOnly, SameSite=Strict,
stored hashed on the server, 30 days from the last use (`WEB_SESSION_TTL_DAYS`). It works on every
endpoint, but any request that is not a GET must also send the header `X-Paperloft: 1`, otherwise
`403 forbidden`. Apps and scripts keep using Bearer tokens.
- `GET /api/v1/auth/status` → `{ "registration": "first"|"open"|"invite", "password_min", "password_max", "version" }` (no sign-in)
- `POST /api/v1/web/login` `{ username, password, device_name }`, `POST /api/v1/web/register`
  (as `register`), `POST /api/v1/web/reset` `{ code, password, device_name }` → `{ "user": {…} }` + the cookie
- `GET /api/v1/web/me` → `{ "user": {…} }` and renews the cookie; `POST /api/v1/web/logout` → `204`
- `POST /api/v1/auth/links/check` `{ "code", "kind": "invite"|"reset" }` → `{ "kind", "username" }`.
  The code goes in the body, and in the web app after a `#`, so it never reaches a log.

**Your account** (a person, not an `nsk_` token):
- `PATCH /api/v1/me` `{ "display_name" }`
- `POST /api/v1/me/password` `{ "current_password", "new_password" }` → `204`; every other app and browser is signed out
- `GET /api/v1/me/devices` → every app and browser signed in, the current one marked;
  `DELETE /api/v1/me/devices/{id}` signs one out at once; `DELETE /api/v1/me/devices?include_tokens=false`
  signs out all the others (and with `true` also revokes the AI tokens)

**The owner only** (`403` for everyone else):
- `GET /api/v1/people`; `PATCH /api/v1/people/{id}` `{ "disabled": true }` turns an account off or on:
  nothing is deleted, but its apps, browsers and tokens stop working
- `POST /api/v1/people/{id}/reset-link` and `POST /api/v1/invites` `{ "note" }` → a code, shown once,
  that works once and for 7 days (`ACCOUNT_LINK_TTL_DAYS`); `GET /api/v1/invites` lists the open ones,
  `DELETE /api/v1/invites/{id}` takes one back

---

## 5. Sync

Clients are offline-first: they keep every page in a local database, edit locally, and sync with
push-then-pull. The server is the authority on `rev` and `seq`.

### 5.1 Client-side state per page
- all wire fields, plus
- `base_rev`: the server `rev` the local edits are based on (0 = created locally, never synced),
- `dirty`: bool, local changes not yet accepted by the server,
- `local_version`: int, incremented on every local edit (to detect edits made while a push was in flight).

Per account: `cursor` = highest `seq` received (start at 0), and a stable `device_id` (uuid, generated once).

### 5.2 `POST /api/v1/sync/push`
```json
{
  "device_id": "…",
  "changes": [
    { "id": "…", "base_rev": 3, "parent_id": null, "workspace_id": null, "title": "…", "icon": null, "cover": null,
      "content": "…", "sort_order": 1024.0, "is_favorite": false,
      "created_at": "…", "updated_at": "…", "deleted_at": null, "purged": false }
  ],
  "workspaces": [
    { "id": "…", "base_rev": 0, "name": "Engineering", "icon": "🛠️",
      "sort_order": 1024.0, "created_at": "…", "updated_at": "…", "purged": false,
      "kind": "own", "app_name": null, "color": null, "cover": null }
  ]
}
```
The last four fields of a workspace are optional (§2.3). A script that pushes with an `nsk_` token made for
an app and leaves `workspace_id` out of a new top-level page gets it into that app's collection; an explicit
`null` means Personal.

`workspaces` is optional (defaults to `[]`). The server applies `workspaces` before `changes`, so a
workspace and a page created offline inside it succeed in the same push. A change always carries the
**full current state** of the entity (not a diff). Response:
```json
{
  "results": [
    { "id": "…", "status": "applied", "page": { …server state… }, "conflict_copy": null, "error": null }
  ],
  "workspace_results": [
    { "id": "…", "status": "applied", "workspace": { …server state… }, "error": null }
  ],
  "cursor": 130
}
```
`status` per change:
- `applied`: `base_rev` equalled the server `rev` (or the page was new); stored as-is with `rev + 1`.
  Re-pushing a change identical to the server state is a no-op that also returns `applied` (idempotent retries).
- `merged`: the client was behind. The server merged with its revision history: for each field the
  client changed relative to `base_rev`, the client's value wins unless the server also changed that
  field since `base_rev`, in which case the later `updated_at` wins; for `content`, a line-based
  three-way merge (base = content at `base_rev`, ours = server, theirs = client). Clean merge → stored
  with `rev + 1`; `page` is the merged result, which the client must adopt.
- `conflict`: the three-way content merge had overlapping edits. The server keeps its own content in
  the page, applies non-conflicting field changes, and creates a **conflict copy**: a new page (new id,
  same parent, `sort_order` just after the original, title `"<title> (conflict copy)"`) holding the
  client's content. Both are returned (`page`, `conflict_copy`); the client adopts both.
- `rejected`: invalid change (e.g. cycle, too large, purged page); `error` explains. The client keeps
  its local copy, marks it not dirty and shows an error badge on it. `error` is a **string** (or
  null): an error code, optionally followed by `": "` and a human-readable detail, e.g. `"not_found"`,
  `"cycle: parent_id creates a cycle"`, `"too_large: content exceeds 1 MB"`,
  `"purged: parent page has been permanently deleted"`, `"invalid_base_rev: …"`. Clients show the
  detail (or the code) and must not fail on codes they do not know.
- `POST /api/v1/auth/logout` needs the access token in the `Authorization` header as well as the
  refresh token in the body; clients treat any failure of logout as success (they wipe local data anyway).
- `purged: true` in a change permanently deletes the page and all its descendants (tombstones).

### 5.3 `GET /api/v1/sync/pull?since=<seq>&limit=500`
```json
{ "pages": [ { …page… } ], "workspaces": [ { …workspace… } ], "cursor": 130, "has_more": false }
```
Returns every page (including trashed pages and tombstones) and workspace (including tombstones)
whose `seq > since`, ordered by `seq` over the shared sequence. `cursor` is the highest `seq`
covered by this batch (or `since` if empty). Repeat while `has_more`.

### 5.4 Client algorithm
1. **Push** all dirty records (batches of ≤100): workspaces that exist, then pages, then deleted
   workspaces. Deleting one makes the server move the pages still in it to Personal, which would win
   over a page the user had moved out before. For each result: replace the local page with
   `result.page` and set `base_rev = page.rev`; clear `dirty` **only if** `local_version` has not
   changed since the push began (otherwise keep the local edits, keep `dirty`, and set
   `base_rev = page.rev` so the next push merges server-side). Insert `conflict_copy` if present.
2. **Pull** from `cursor`. For each page: if the local copy is not dirty, overwrite it and set
   `base_rev = rev`; if it is dirty, leave the local fields and `base_rev` alone (the next push will
   merge). Delete purged pages locally. Save `cursor`.
3. When to sync: at launch/login, ~2 s after the last edit (debounced), every 60 s while the app is in
   the foreground, when connectivity returns, and on a manual "Sync now". Android also schedules a
   periodic background sync (WorkManager, 15 min, network required).
4. Sync status shown in the UI: `synced` / `syncing` / `offline` (server unreachable) / `error`
   (e.g. needs login), plus a count of pending changes and conflicts.

---

## 6. Search and AI (server)

### 6.1 Indexing
After every accepted change, the server (re)indexes the page in the background (debounced ~2 s):
- **Chunking** (Markdown-aware): split into sections at headings, keeping the heading path
  (e.g. `["Ideas", "Mobile"]`); split long sections at block boundaries (paragraph, list, code fence;
  never inside a code fence) into chunks of ~1200 chars (hard max 2000) with ~150 chars of overlap
  from the previous chunk. Short pages are one chunk. Every chunk is embedded as
  `"<page title> > <heading path>\n\n<chunk text>"`.
- **Full-text**: PostgreSQL `tsvector` (config `simple`, with `unaccent`) on title (weight A),
  headings (B) and text (C), plus `pg_trgm` on titles for fuzzy matching.
- **Vectors**: Ollama embeddings (default model `bge-m3`, 1024 dims) in a pgvector column with an
  HNSW index (cosine).
- Trashed and purged pages are removed from the index (search can include trash on request).

### 6.2 `GET /api/v1/search?q=<text>&mode=hybrid|keyword|semantic&limit=20&include_trash=false&workspace_id=<uuid|personal>`
```json
{
  "results": [
    { "page_id": "…", "title": "…", "icon": "💡", "heading_path": ["Ideas"],
      "snippet": "…with <mark>matched</mark> words…", "score": 0.031, "chunk_id": "…" }
  ],
  "mode": "hybrid"
}
```
`hybrid` = reciprocal rank fusion (k = 60) of keyword and semantic results, one result per page
(best chunk). If embeddings are unavailable, `hybrid` falls back to `keyword` and the response says
`"mode": "keyword"`.

### 6.3 AI endpoints (LLM via Ollama, default model `qwen2.5:7b`, configurable)
- `POST /api/v1/ai/ask` `{ "question": "…", "page_id": null, "limit": 8 }` →
  `{ "answer": "<markdown>", "sources": [ { "page_id", "title", "heading_path", "snippet" } ], "model": "…" }`.
  Retrieval-augmented: hybrid search (scoped to `page_id` and its subtree if given), then the LLM
  answers only from those chunks and cites them as `[1]`, `[2]`… matching `sources` order.
- `POST /api/v1/ai/transform` `{ "action": "summarize|improve|fix_grammar|shorter|longer|continue|action_items|explain|translate|custom", "text": "…", "instruction": "…optional…", "page_id": null }`
  → `{ "result": "<markdown>", "model": "…" }`. Used by the editors' AI menu on a selection or a whole page.
- `GET /api/v1/pages/{id}/related?limit=5` → `{ "results": [ same shape as search results ] }`
  (nearest pages by embedding, excluding itself).
- `GET /api/v1/ai/status` →
  `{ "embeddings": { "model": "bge-m3", "ready": true }, "llm": { "model": "qwen2.5:7b", "ready": true }, "index": { "pages": 42, "chunks": 180, "pending": 0 } }`

If Ollama is down: AI endpoints return `503 ai_unavailable`; search falls back to keyword.

### 6.4 Pages and Workspaces REST (used by MCP internally and by scripts)
- `GET /api/v1/workspaces` → `{ "workspaces": [ workspace plus "page_count" ] }`
- `GET /api/v1/pages?parent_id=<id|root>&workspace_id=<id|personal>&include_trash=false` → `{ "pages": [ page without content, plus "child_count" ] }`
- `GET /api/v1/pages/{id}` → `{ "page": {…} }`
- `GET /api/v1/pages/{id}/revisions?limit=200` → `{ "revisions": [ { "rev", "title", "icon", "source", "app_name", "created_at", "chars" } ] }`,
  newest first; revisions that changed neither title nor content are left out.
- `GET /api/v1/pages/{id}/revisions/{rev}` → `{ "revision": { …, "content" } }`. An app restores a version by
  writing its content to the page as a normal edit.
- `GET /api/v1/pages-made-by?workspace_id=<id|personal>` → `{ "made_by": { "<page id>": { "source", "app_name", "key_name" } } }`
  (0.9.0): who wrote the first version of each top-level page. `app_name` and `key_name` are null when the
  history does not know them, as for everything written before 0.9.0.

**Tidying up Personal** (0.9.0; a person, not an `nsk_` token). Nothing here happens by itself.
- `GET /api/v1/collections/suggestions` → `{ "groups": [ { "basis": "app"|"key"|"unknown", "app_name", "key_name", "note",
  "pages": [ { "id", "title", "icon", "updated_at", "sub_pages" } ] } ] }`: top-level pages in Personal that an
  agent made, grouped by what the history knows. `note` says it in a sentence. It never guesses an app.
- `POST /api/v1/collections/suggestions/move` `{ "page_ids": […], "app_name": "…" }` or `{ "page_ids": […], "collection": "<id or name>" }`
  → `{ "workspace", "created", "moved": [ { "id", "sort_order" } ] }`. All of them move or, with `409 conflict`,
  none. Sub-pages follow, and `updated_at` stays.
- `POST /api/v1/collections/suggestions/undo` with the `workspace` id as `workspace_id`, `created` and `moved` of that
  answer → `{ "returned", "left" }`. Pages that were moved elsewhere since stay there (`left`). A
  collection the move made goes too, if nothing is left in it.

Apart from these two, the endpoints here are read-only; all writes go through sync push or MCP (both use the same server-side service,
so every write creates a revision, bumps `seq` and syncs to every device).

### 6.5 Health
`GET /api/v1/health` (no auth) → `{ "status": "ok", "version": "0.1.0", "db": true, "ollama": true }`

### 6.6 Files and text import
Images (PNG, JPEG, GIF, WebP, TIFF, BMP) and PDFs, at most 25 MB. The type is detected from the bytes,
not from the name. Files belong to their user, never change once uploaded, and are stored outside
page content; pages refer to them with `nsfile://<file-id>` (§3).
- `POST /api/v1/files` (multipart, field `file`) → `201 { "file": { "id", "filename", "mime_type",
  "size", "created_at", "url": "nsfile://…", "markdown": "![name](nsfile://…)" } }`. The client inserts
  `markdown` into the page. Clients may convert HEIC and other images to JPEG first.
- `GET /api/v1/files/{id}` → the bytes, with `Cache-Control: private, max-age=31536000, immutable`.
- `POST /api/v1/import/text` (multipart: `file`, or form field `file_id` of an uploaded file) →
  `{ "text", "method": "text_layer"|"ocr"|"mixed", "pages", "ocr_pages", "chars" }`. Nothing is stored:
  `text` is note Markdown (paragraphs, `- ` bullets) that the client inserts where it wants. A PDF page
  with a text layer is read directly; scanned pages and images go through Tesseract OCR
  (`OCR_LANGUAGES`, default `eng`). PDFs over `OCR_MAX_PDF_PAGES` (100) → `413 payload_too_large`;
  OCR missing or failing → `503 ocr_unavailable`.

---

## 7. MCP server

Mounted at `/mcp` on the same server, **Streamable HTTP** transport, auth with a personal API token
(`Authorization: Bearer nsk_…`). Every write is a normal revision with `source = "mcp"` and syncs to
all devices. Tools (all IDs are page UUIDs; outputs are concise text/Markdown so an LLM can read them):

| Tool | Input | Does |
|---|---|---|
| `list_workspaces` | | lists active workspaces and collections with id, icon, name, kind, page_count, sort_order, rev |
| `create_workspace` | `name`, `icon?`, `color?`, `cover?` | creates a workspace; returns id and rev |
| `update_workspace` | `workspace_id`, `name?`, `icon?`, `color?`, `cover?` (`""` clears), `after_workspace_id?` | renames, changes the look of, or reorders a workspace or collection |
| `delete_workspace` | `workspace_id` | deletes the workspace and moves all its pages safely to Personal (never deletes pages) |
| `list_pages` | `parent_id?` (omit = top level), `workspace_id?` (UUID, name, or `"personal"`), `include_trash?` | children with id, icon, title, workspace_id, child count, updated_at |
| `get_page_tree` | `root_id?`, `workspace_id?` (UUID, name, or `"personal"`), `max_depth?` (default 3) | indented outline of the hierarchy with ids (workspaces, Personal, then collections, when workspaces exist and no filter is given) |
| `search_notes` | `query`, `mode?` (hybrid), `limit?` (10), `workspace_id?` | ranked results with page id, title, heading path, snippet |
| `read_page` | `page_id`, `with_line_numbers?` (false) | title, icon, cover, parent, workspace, rev, updated_at, children list, full Markdown content |
| `create_page` | `title`, `content?`, `parent_id?`, `workspace_id?` or `collection?` (UUID or name; `collection` is made if there is none), `icon?`, `cover?` | creates; returns id and rev. Where it goes: §2.3 |
| `update_page` | `page_id`, `title?`, `content?`, `icon?`, `cover?` (`""` removes), `is_favorite?`, `expected_rev?` | full replace of the given fields; if `expected_rev` is given and stale → error explaining the current rev |
| `edit_page` | `page_id`, `edits: [{old_text, new_text}]`, `expected_rev?` | exact find-and-replace edits applied in order; each `old_text` must match exactly once (else nothing is applied and the error says which edit failed and why) |
| `append_to_page` | `page_id`, `content`, `under_heading?` | appends at the end, or at the end of the named section |
| `move_page` | `page_id`, `new_parent_id?` (null = top level), `workspace_id?` (UUID, name, or `"personal"`), `after_page_id?` | moves between workspaces, out to Personal, into a parent page, and/or reorders |
| `delete_page` | `page_id`, `permanent?` (false) | moves to Trash (or purges) |
| `restore_page` | `page_id` | restores from Trash |
| `list_recent` | `limit?` (10), `workspace_id?` | recently edited pages |
| `find_related` | `page_id`, `limit?` (5) | semantically related pages |
| `ask_notes` | `question`, `page_id?`, `workspace_id?` | server-side RAG answer with sources (optional helper; the calling AI can also search and read itself) |
| `upload_file` | `filename`, `content_base64`, `page_id?` | stores an image or PDF (§6.6); returns the Markdown to insert, and appends it to `page_id` if given |
| `import_text` | `file_id?` or `content_base64?`, `page_id?`, `under_heading?`, `title?`, `collection?` | extracts the text of an image or PDF; returns it, appends it to the page (under a heading), or with `title` or `collection` keeps it as a new page (§2.3) |
| `get_note_taste` | | the user's note-taking taste (§4) |
| `update_note_taste` | `taste` | replaces it (only when the user asks) |

MCP server instructions (sent on initialize) explain the Markdown subset (§3, colors and `nsfile://`
links included), that `search_notes` then `read_page` is the normal way to find things, that
`edit_page` is preferred for small edits, and that `get_note_taste` should be read once before writing
so new content matches how the user takes notes. Since 0.9.0 they also say what a collection is.

---

## 8. Client features (both apps)

Both apps implement the same product. Look and feel: calm and minimal like Notion: a sidebar plus a
wide editor, a neutral palette with one accent, light and dark mode following the system.

1. **Login screen**: server URL, username, password; "Create account" (register); errors shown
   inline. Tokens in the Keychain (macOS) / Android Keystore-backed encrypted storage. The app stays
   usable offline after the first login.
2. **Sidebar**: Search, Favorites, the page tree (expand/collapse, drag to reorder/nest on macOS,
   long-press menu on Android), "+ New page", Trash, Settings, and a sync status line.
3. **Editor**: optional cover banner (gallery of presets, uploaded picture or link, reposition), emoji icon + big title, then a block editor over the §3 Markdown: Enter makes a new
   block (continuing lists/to-dos), Backspace at the start of an empty block removes it, Markdown
   shortcuts while typing (`# `, `- `, `1. `, `[] `, `> `, ```` ``` ````, `---`), a `/` slash menu to
   insert or turn into any block type, to-do checkboxes, inline formatting, page links. Sub-pages are
   listed at the bottom of the page and can be added from there. Autosave on every edit.
4. **Search**: Cmd+K (macOS) / search screen (Android). Online: server hybrid search; offline: local
   full-text search (SQLite FTS5 on macOS, Room FTS4 on Android) over title + content.
5. **AI**: an "Ask AI" panel (questions over all notes or the current page, answer with clickable
   source links), AI actions on the current page or selection (summarize, improve, fix grammar,
   shorter, longer, continue writing, action items, translate, custom instruction) whose result can
   be inserted below or replace the selection, and a "Related pages" list. AI needs the server
   (show a clear "AI needs a connection" state offline).
6. **Trash**: restore, delete forever.
7. **Settings**: server URL, account, sync now, last sync time, pending changes, log out, and
   **"AI access" (create/revoke personal API tokens, with copyable MCP setup snippets)**.
8. **Conflicts**: conflict copies appear next to the original with a badge.

### 8.1 Web app (0.8.0)
The server serves it at `/app/`, with a small front page at `/` (`server/app/web/`, plain ES modules, no
build step). It has everything above in the browser, plus accounts: invite and reset links, devices,
people. It is one more client of §5: it keeps the notes in IndexedDB, one database per account, works
offline, syncs like the apps, and takes the same shared test fixtures for §3. Signing out deletes the
browser's copy. It must work on plain `http://`, where browsers have no clipboard API, no
`crypto.randomUUID` and no service worker, so an offline browser needs the tab to be open already.
"Add cover" picks one of the six geometric artworks at random.
Since 0.9.0 a workspace or collection opens as a page of its own (cards or a list, sorting, search), and
collections have their own section below Personal, shown only when there is one. Deleting either asks
whether its pages go to Personal or the Trash; the Trash is the client's doing: it trashes the pages it
knows of and purges the workspace, so a page an app wrote meanwhile ends up in Personal.
Addresses: `/app/#/p/<page id>`, `#/w/<workspace id>`, `#/ask`, `#/trash`, `#/settings/<section>`, `#/invite/<code>`, `#/reset/<code>`.

### 8.2 Collections in the macOS and Android apps (0.9.0)
Like the web app: a **Collections** section below Personal, only when there is one; "Open as a page" (macOS:
button on hover, menu, Option+Command+O; Android: the options menu, or the name above a page) with cards or a
list, sorting and search, remembered per workspace on the device; deleting asks Personal or Trash, and can be
undone; a key can be for an app; Tidy up. An app never makes a collection by itself.
- **After the update** both apps pull once from cursor 0 to learn `kind`, `app_name`, `color` and `cover`. That
  pull marks nothing as changed and leaves unsent edits, and pages the server had refused, alone.
- **What isn't known isn't sent:** until a server has told an app a workspace's `color` or `cover`, a push leaves
  the key out. `kind` and `app_name` go out only with a new workspace.
- **Order of a push:** live workspaces, pages, then deleted workspaces, so that a page moved out of a workspace
  before it was deleted stays where it went.
- **Undoing a deletion** the server already knows of makes a new workspace with the same name, look and app, or
  uses the app's collection if it was made again meanwhile. Pages that were moved elsewhere since stay there.
- **Older servers:** below version 0.9.0, or when a new address answers 404 or 405, everything new is hidden and
  every workspace is an ordinary one.
