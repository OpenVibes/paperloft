from __future__ import annotations

import base64
import binascii
import contextvars
import re
import uuid
from datetime import datetime, timezone
from typing import Annotated, Literal

from fastapi import FastAPI
from mcp.server.fastmcp import FastMCP
from mcp.server.fastmcp.exceptions import ToolError
from mcp.server.transport_security import TransportSecuritySettings
from pydantic import BaseModel, Field
from sqlalchemy import func, select, text
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker
from starlette.types import ASGIApp, Receive, Scope, Send

from app.deps import Identity, identify_bearer
from app.errors import AppError, error_response
from app.models import Page, User, Workspace
from app.schemas import KeyRef, PageOut, SyncChangeIn, SyncWorkspaceChangeIn, WorkspaceOut, now_utc_ms
from app.services import ai as ai_service
from app.services import collections as collections_service
from app.services import files as files_service
from app.services import tables as tables_service
from app.services import taste as taste_service
from app.services.merge import canonical_content
from app.services import pages as pages_service
from app.services.pages import COVER_PRESETS, WORKSPACE_COLORS
from app.services import search as search_service
from app.services.ollama import OllamaClient

MCP_INSTRUCTIONS = """Paperloft MCP Server (Paperloft was called NotesSync AI before 0.2.0)

Use these tools to read, search, organize, and edit the user's nested Markdown notes.

Workflow:
- Before you write, rewrite or reformat anything in the notes, call `get_note_taste` once and follow it: it is the user's own description of how they write notes (structure, formatting, tone, how they think).
- Use `search_notes` followed by `read_page` to find and inspect relevant notes before editing.
- Use `list_workspaces` to see workspaces, `list_pages` or `get_page_tree` to browse the page hierarchy (unassigned pages live in Personal; filter by `workspace_id` as a UUID, workspace name, or `"personal"`).
- Use `create_workspace`, `update_workspace`, `delete_workspace` (moves its pages safely to Personal without deleting them), and `move_page` (`workspace_id` or `new_parent_id`) to organize pages into, between, or out of workspaces.
- Pages you write for an app go into that app's collection (a workspace kept for one app): a key made for an app puts them there by itself, otherwise name it with `collection` on `create_page` or `import_text`.
- Prefer `edit_page` for targeted changes (each `old_text` must match uniquely; pass `expected_rev` to prevent overwriting concurrent edits), `append_to_page` to add content to the end of a page or section, and `update_page` when replacing an entire title or body.
- All page IDs are UUID v4 strings. Always preserve IDs when referencing pages.

Markdown subset (all content uses canonical Markdown):
- Headings: `# `, `## `, `### `
- Paragraphs (consecutive non-blank lines) and dividers (`---`)
- Lists: `- ` (2-space nesting), `1. ` (3-space nesting), `- [ ] ` / `- [x] ` (2-space nesting)
- Quotes (`> `) and GitHub callouts (`> [!NOTE]`, `> [!TIP]`, `> [!IMPORTANT]`, `> [!WARNING]`, `> [!CAUTION]`)
- Fenced code blocks (```` ```lang ... ``` ````), images (`![alt](url)`), GFM pipe tables
- Tables: the apps show pipe tables as real grids. Whenever you present structured data (comparisons, rankings, schedules, items with several attributes), use `create_table` to add one and `update_table` to change one; don't hand-write pipe tables or put them in code blocks. Keep cells short and put longer reasoning in a list under the table. A body cell that starts with `[ ]` (or `[x]` when done), alone or followed by a space and a label, is a checkbox the user can tick in the apps: use it for to-do or status columns (e.g. "Called", "Booked"). Tick one with `update_table` `set_cells`, rewriting `[ ]` as `[x]`. A line like `<!-- widths: 120 - 340 -->` right under a table holds the column widths the user set: leave it there.
- Colors: `[text]{.red}` colors text, `[text]{.bg-yellow}` colors its background (both: `[text]{.red .bg-yellow}`), `==text==` is the yellow highlighter. Colors: gray, brown, orange, yellow, green, blue, purple, pink, red.
- Uploaded files are linked as `nsfile://<file_id>`: `![alt](nsfile://<id>)` for images, `[📄 name](nsfile://<id>)` for PDFs (alone on a line it is shown as a PDF reader in the page). Use `import_text` with that id to read the text inside one, and `upload_file` to add a new one.
- Inline: `**bold**`, `*italic*`, `` `code` ``, `~~strike~~`, `[text](https://...)`, and page links `[Title](page://<page-id>)`
"""

_current_caller: contextvars.ContextVar[Identity | None] = contextvars.ContextVar(
    "notessync_mcp_caller", default=None
)

_COLOR_HELP = "One of " + ", ".join(WORKSPACE_COLORS)
_COLLECTION_HELP = (
    "Optional collection or workspace, by name or UUID; made if no such name exists. "
    "Instead of workspace_id, not with it (ignored when parent_id is given)."
)
_SPACE_COVER_HELP = "Banner of the workspace's own page, in the same form as a page's cover"

_HEADING_LINE_RE = re.compile(r"^(#{1,3}) (.*)$")
_FENCE_LINE_RE = re.compile(r"^(```+|~~~+)(.*)$")
_LIST_LINE_RE = re.compile(r"^ *(?:- \[[ xX]\](?: |$)|- |\d+\. )")


class EditOperation(BaseModel):
    old_text: str = Field(..., description="Exact existing substring to replace (must appear once).")
    new_text: str = Field(..., description="Replacement text.")


def _parse_uuid(raw: str, field_name: str) -> uuid.UUID:
    try:
        return uuid.UUID(raw.strip())
    except (ValueError, AttributeError) as exc:
        raise ToolError(f"Invalid {field_name}: '{raw}' is not a valid UUID.") from exc


def _parse_optional_parent_id(raw: str | None, field_name: str = "parent_id") -> uuid.UUID | None:
    if raw is None:
        return None
    cleaned = raw.strip()
    if cleaned == "" or cleaned.lower() == "root":
        return None
    return _parse_uuid(cleaned, field_name)


def _decode_base64(raw: str) -> bytes:
    cleaned = raw.strip()
    if cleaned.startswith("data:") and "," in cleaned:
        cleaned = cleaned.split(",", 1)[1]
    try:
        return base64.b64decode(re.sub(r"\s+", "", cleaned), validate=True)
    except (binascii.Error, ValueError) as exc:
        raise ToolError("content_base64 is not valid base64.") from exc


def _fmt_ts(dt: datetime | None) -> str:
    if dt is None:
        return "null"
    utc = dt.astimezone(timezone.utc)
    return f"{utc:%Y-%m-%dT%H:%M:%S}.{utc.microsecond // 1000:03d}Z"


def _kind_label(ws: Workspace | WorkspaceOut) -> str:
    return f"kind: app, collection of {ws.app_name}" if ws.kind == "app" else "kind: own"


def _strip_heading_hashes(raw: str) -> str:
    return re.sub(r"^#{1,6}\s+", "", raw.strip()).strip()


def _append_content_text(
    existing_content: str,
    new_content: str,
    under_heading: str | None,
) -> str:
    addition = new_content.strip("\n")
    if not addition.strip():
        raise ToolError("content must not be empty.")

    if under_heading is None or not under_heading.strip():
        if not existing_content.strip():
            return addition + "\n"
        existing_trimmed = existing_content.rstrip("\n")
        last_line = existing_trimmed.rsplit("\n", 1)[-1]
        first_new_line = addition.split("\n", 1)[0]
        sep = (
            "\n"
            if (_LIST_LINE_RE.match(last_line) and _LIST_LINE_RE.match(first_new_line))
            else "\n\n"
        )
        return f"{existing_trimmed}{sep}{addition}\n"

    target_heading = _strip_heading_hashes(under_heading)
    lines = existing_content.splitlines()

    # Scan headings outside code fences
    headings: list[tuple[int, int, str]] = []
    in_fence_char: str | None = None
    in_fence_len = 0
    for idx, ln in enumerate(lines):
        if in_fence_char is not None:
            stripped = ln.strip()
            if len(stripped) >= in_fence_len and set(stripped) == {in_fence_char}:
                in_fence_char = None
            continue
        fence_m = _FENCE_LINE_RE.match(ln)
        if fence_m:
            in_fence_char = fence_m.group(1)[0]
            in_fence_len = len(fence_m.group(1))
            continue
        h_m = _HEADING_LINE_RE.match(ln)
        if h_m:
            headings.append((idx, len(h_m.group(1)), h_m.group(2).strip()))

    matched: tuple[int, int, str] | None = None
    for h in headings:
        if h[2] == target_heading:
            matched = h
            break
    if matched is None:
        target_lower = target_heading.lower()
        for h in headings:
            if h[2].lower() == target_lower:
                matched = h
                break

    if matched is None:
        raise ToolError(f"Heading '{under_heading}' not found in page.")

    match_line_idx, match_level, _ = matched
    section_end_idx = len(lines)
    for idx, lvl, _ in headings:
        if idx > match_line_idx and lvl <= match_level:
            section_end_idx = idx
            break

    before = lines[:section_end_idx]
    after = lines[section_end_idx:]

    while before and before[-1].strip() == "":
        before.pop()
    while after and after[0].strip() == "":
        after.pop(0)

    add_lines = addition.splitlines()
    last_before = before[-1] if before else ""
    first_add = add_lines[0] if add_lines else ""
    is_list_join = bool(
        before
        and len(before) - 1 > match_line_idx
        and _LIST_LINE_RE.match(last_before)
        and _LIST_LINE_RE.match(first_add)
    )

    new_lines: list[str] = list(before)
    if not is_list_join:
        new_lines.append("")
    new_lines.extend(add_lines)
    if after:
        new_lines.append("")
        new_lines.extend(after)

    return "\n".join(new_lines) + "\n"


async def _resolve_workspace_filter(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    raw: str | None,
    allow_none: bool = True,
) -> uuid.UUID | Literal["open"] | None:
    """Resolve a workspace reference: UUID, exact case-insensitive name, or 'personal' (also 'open'/'none')."""
    if raw is None:
        return None if allow_none else "open"
    try:
        found = await collections_service.find_workspace(session, user_id=user_id, ref=raw)
    except AppError as exc:
        raise ToolError(exc.message) from exc
    return "open" if found is None else found.id


async def _resolve_effective_workspace_id(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    parent_id: uuid.UUID | None,
    workspace_id: uuid.UUID | None,
) -> uuid.UUID | None:
    ws_id = workspace_id
    if parent_id is not None:
        curr: uuid.UUID | None = parent_id
        visited: set[uuid.UUID] = set()
        while curr is not None and len(visited) < 1000:
            if curr in visited:
                break
            visited.add(curr)
            row = (
                await session.execute(
                    select(Page.parent_id, Page.workspace_id).where(
                        Page.id == curr,
                        Page.user_id == user_id,
                        Page.purged.is_(False),
                    )
                )
            ).first()
            if row is None:
                break
            ws_id = row.workspace_id
            curr = row.parent_id
    if ws_id is None:
        return None
    exists = await session.scalar(
        select(Workspace.id).where(
            Workspace.id == ws_id,
            Workspace.user_id == user_id,
            Workspace.purged.is_(False),
        )
    )
    return exists


class McpAuthASGIApp:
    """ASGI wrapper authenticating Bearer tokens before requests enter FastMCP."""

    def __init__(self, *, fastapi_app: FastAPI, mcp_app: ASGIApp) -> None:
        self.fastapi_app = fastapi_app
        self.mcp_app = mcp_app

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.mcp_app(scope, receive, send)
            return

        headers = dict(scope.get("headers") or [])
        auth_raw = headers.get(b"authorization")
        auth_header = auth_raw.decode("latin1") if auth_raw is not None else None

        session_factory: async_sessionmaker[AsyncSession] = (
            self.fastapi_app.state.session_factory
        )
        settings = self.fastapi_app.state.settings

        try:
            caller = await identify_bearer(
                auth_header,
                session_factory=session_factory,
                settings=settings,
            )
        except AppError as exc:
            resp = error_response(exc.status_code, exc.code, exc.message, exc.headers)
            await resp(scope, receive, send)
            return

        state = scope.setdefault("state", {})
        if isinstance(state, dict):
            state["user_id"] = str(caller.user.id)

        child_scope = dict(scope)
        child_scope["path"] = "/"
        child_scope["raw_path"] = b"/"
        child_scope["root_path"] = ""

        token = _current_caller.set(caller)
        try:
            await self.mcp_app(child_scope, receive, send)
        finally:
            _current_caller.reset(token)


def create_mcp_bundle(fastapi_app: FastAPI) -> tuple[FastMCP, ASGIApp]:
    """Create the FastMCP server with all §7 tools and its auth-wrapped ASGI app."""
    mcp = FastMCP(
        name="Paperloft",
        instructions=MCP_INSTRUCTIONS,
        stateless_http=True,
        streamable_http_path="/",
        transport_security=TransportSecuritySettings(
            enable_dns_rebinding_protection=False,
        ),
        # `upload_file` takes a file as base64 (4/3 of its size); the library's own limit is about 4 MB.
        max_request_body_size=fastapi_app.state.settings.max_upload_bytes * 4 // 3 + 1024 * 1024,
    )

    def _require_user() -> User:
        caller = _current_caller.get()
        if caller is None:
            raise ToolError("Authentication context missing.")
        return caller.user

    def _key() -> KeyRef | None:
        caller = _current_caller.get()
        return caller.key if caller else None

    def _session_factory() -> async_sessionmaker[AsyncSession]:
        return fastapi_app.state.session_factory

    def _ollama() -> OllamaClient:
        client = getattr(fastapi_app.state, "ollama_client", None)
        if client is None:
            cfg = fastapi_app.state.settings
            client = OllamaClient(
                base_url=cfg.ollama_url,
                embed_model=cfg.embed_model,
                llm_model=cfg.llm_model,
                embed_dim=cfg.embed_dim,
                llm_num_ctx=cfg.llm_num_ctx,
                embed_timeout=cfg.ollama_embed_timeout_seconds,
                llm_timeout=cfg.ollama_llm_timeout_seconds,
                cache_size=cfg.embed_cache_size,
            )
            fastapi_app.state.ollama_client = client
        return client

    def _is_semantic_enabled() -> bool:
        return bool(getattr(fastapi_app.state, "semantic_enabled", True))

    def _disable_semantic() -> None:
        fastapi_app.state.semantic_enabled = False

    @mcp.tool(
        description=(
            "List active workspaces with id, icon, name, kind, page_count, sort_order, and rev. "
            "Kind `app` is a collection: the place for the pages of the app it names. "
            "Pages without a workspace live in Personal."
        )
    )
    async def list_workspaces() -> str:
        user = _require_user()
        async with _session_factory()() as session:
            workspaces = await pages_service.list_workspaces(session, user_id=user.id)

        if not workspaces:
            return "No workspaces found. All pages are currently in Personal."

        lines: list[str] = []
        for ws in workspaces:
            icon_prefix = f"{ws.icon} " if ws.icon else ""
            color = f", color: {ws.color}" if ws.color else ""
            lines.append(
                f"- {icon_prefix}**{ws.name}** "
                f"(id: `{ws.id}`, {_kind_label(ws)}{color}, pages: {ws.page_count}, rev: {ws.rev}, "
                f"sort_order: {ws.sort_order})"
            )
        return "\n".join(lines)

    @mcp.tool(
        description=(
            "Create a new workspace with a name and optional emoji icon, color and cover. "
            "Not needed for an app's own pages: their collection makes itself."
        )
    )
    async def create_workspace(
        name: Annotated[str, Field(description="Workspace name (max 120 chars).")],
        icon: Annotated[
            str | None,
            Field(description="Optional single emoji icon."),
        ] = None,
        color: Annotated[str | None, Field(description=f"Optional color. {_COLOR_HELP}.")] = None,
        cover: Annotated[str | None, Field(description=f"Optional. {_SPACE_COVER_HELP}.")] = None,
    ) -> str:
        user = _require_user()
        now = now_utc_ms()
        new_id = uuid.uuid4()
        key = _key()
        async with _session_factory()() as session:
            async with session.begin():
                # Named after the key's own app, it is that app's collection, not a second place beside it.
                own_app = collections_service.means_own_app(name, key)
                if own_app:
                    await pages_service.lock_user(session, user.id)
                    there = await session.scalar(
                        select(Workspace).where(
                            Workspace.user_id == user.id,
                            *pages_service.same_app(key.app_name),
                        )
                    )
                    if there is not None:
                        raise ToolError(
                            f"{key.app_name} already has its collection (id: `{there.id}`); "
                            "use `update_workspace` to change it."
                        )
                change = SyncWorkspaceChangeIn(
                    id=new_id,
                    base_rev=0,
                    kind="app" if own_app else "own",
                    app_name=key.app_name if own_app else None,
                    name=name,
                    icon=icon or None,
                    color=color,
                    cover=cover,
                    sort_order=await pages_service.next_workspace_order(session, user.id),
                    created_at=now,
                    updated_at=now,
                    purged=False,
                )
                res = await pages_service.apply_workspace_change(
                    session,
                    user_id=user.id,
                    change=change,
                    source="mcp",
                    device_id=None,
                    key=_key(),
                )
                if res.status == "rejected" or res.workspace is None:
                    raise ToolError(res.error or "Failed to create workspace.")

        ws = res.workspace
        icon_prefix = f"{ws.icon} " if ws.icon else ""
        return (
            f"Created workspace {icon_prefix}**{ws.name}**.\n"
            f"- id: `{ws.id}`\n"
            f"- rev: {ws.rev}\n"
            f"- seq: {ws.seq}"
        )

    @mcp.tool(
        description=(
            "Update a workspace's or collection's name, icon, color, cover (pass '' to remove one of these), "
            "or order (`after_workspace_id`). A renamed collection stays the collection of its app."
        )
    )
    async def update_workspace(
        workspace_id: Annotated[str, Field(description="UUID (or exact name) of the workspace.")],
        name: Annotated[str | None, Field(description="New workspace name.")] = None,
        icon: Annotated[
            str | None,
            Field(description="New emoji icon (pass '' to clear)."),
        ] = None,
        color: Annotated[
            str | None, Field(description=f"New color (pass '' to clear). {_COLOR_HELP}.")
        ] = None,
        cover: Annotated[
            str | None, Field(description=f"New cover (pass '' to remove). {_SPACE_COVER_HELP}.")
        ] = None,
        after_workspace_id: Annotated[
            str | None,
            Field(description="Optional workspace UUID to place this workspace after (or '' to move first)."),
        ] = None,
    ) -> str:
        user = _require_user()
        if all(v is None for v in (name, icon, color, cover, after_workspace_id)):
            raise ToolError(
                "Provide at least one field to update (name, icon, color, cover, or after_workspace_id)."
            )
        now = now_utc_ms()
        async with _session_factory()() as session:
            async with session.begin():
                resolved = await _resolve_workspace_filter(
                    session, user_id=user.id, raw=workspace_id, allow_none=False
                )
                if resolved == "open" or resolved is None:
                    raise ToolError("Specify a valid workspace UUID or name.")
                existing = await session.scalar(
                    select(Workspace)
                    .where(
                        Workspace.id == resolved,
                        Workspace.user_id == user.id,
                        Workspace.purged.is_(False),
                    )
                    .with_for_update()
                )
                if existing is None:
                    raise ToolError(f"Workspace '{workspace_id}' not found.")

                new_sort = existing.sort_order
                if after_workspace_id is not None:
                    siblings = list(
                        (
                            await session.scalars(
                                select(Workspace)
                                .where(
                                    Workspace.user_id == user.id,
                                    Workspace.id != existing.id,
                                    Workspace.purged.is_(False),
                                )
                                .order_by(
                                    Workspace.sort_order.asc(),
                                    Workspace.created_at.asc(),
                                    Workspace.id.asc(),
                                )
                            )
                        ).all()
                    )
                    if after_workspace_id.strip() == "":
                        new_sort = (float(siblings[0].sort_order) - 1024.0) if siblings else 1024.0
                    else:
                        after_uuid = _parse_uuid(after_workspace_id, "after_workspace_id")
                        after_idx = next(
                            (i for i, s in enumerate(siblings) if s.id == after_uuid),
                            None,
                        )
                        if after_idx is None:
                            raise ToolError(f"after_workspace_id '{after_uuid}' not found.")
                        a = float(siblings[after_idx].sort_order)
                        if after_idx + 1 < len(siblings):
                            b = float(siblings[after_idx + 1].sort_order)
                            mid = (a + b) / 2.0
                            new_sort = mid if (a < mid < b) else (a + 1.0)
                        else:
                            new_sort = a + 1024.0

                new_icon = (
                    existing.icon if icon is None else (None if icon == "" else icon)
                )
                change = SyncWorkspaceChangeIn(
                    id=existing.id,
                    base_rev=existing.rev,
                    name=existing.name if name is None else name,
                    icon=new_icon,
                    color=existing.color if color is None else color,
                    cover=existing.cover if cover is None else cover,
                    sort_order=new_sort,
                    created_at=existing.created_at,
                    updated_at=now,
                    purged=False,
                )
                res = await pages_service.apply_workspace_change(
                    session,
                    user_id=user.id,
                    change=change,
                    source="mcp",
                    device_id=None,
                    key=_key(),
                )
                if res.status == "rejected" or res.workspace is None:
                    raise ToolError(res.error or "Failed to update workspace.")

        ws = res.workspace
        icon_prefix = f"{ws.icon} " if ws.icon else ""
        return (
            f"Updated workspace {icon_prefix}**{ws.name}**.\n"
            f"- id: `{ws.id}`\n"
            f"- rev: {ws.rev}\n"
            f"- sort_order: {ws.sort_order}"
        )

    @mcp.tool(
        description=(
            "Delete a workspace. Its pages are never deleted or trashed; they move safely back to Personal."
        )
    )
    async def delete_workspace(
        workspace_id: Annotated[str, Field(description="UUID (or exact name) of the workspace to delete.")],
    ) -> str:
        user = _require_user()
        now = now_utc_ms()
        async with _session_factory()() as session:
            async with session.begin():
                resolved = await _resolve_workspace_filter(
                    session, user_id=user.id, raw=workspace_id, allow_none=False
                )
                if resolved == "open" or resolved is None:
                    raise ToolError("Specify a valid workspace UUID or name.")
                existing = await session.scalar(
                    select(Workspace)
                    .where(
                        Workspace.id == resolved,
                        Workspace.user_id == user.id,
                        Workspace.purged.is_(False),
                    )
                    .with_for_update()
                )
                if existing is None:
                    raise ToolError(f"Workspace '{workspace_id}' not found.")

                ws_name = existing.name
                change = SyncWorkspaceChangeIn(
                    id=existing.id,
                    base_rev=existing.rev,
                    name="",
                    icon=None,
                    sort_order=existing.sort_order,
                    created_at=existing.created_at,
                    updated_at=now,
                    purged=True,
                )
                res = await pages_service.apply_workspace_change(
                    session,
                    user_id=user.id,
                    change=change,
                    source="mcp",
                    device_id=None,
                    key=_key(),
                )
                if res.status == "rejected" or res.workspace is None:
                    raise ToolError(res.error or "Failed to delete workspace.")

        return (
            f"Deleted workspace **{ws_name}** (id: `{res.workspace.id}`). "
            "All its pages were moved back to Personal."
        )

    @mcp.tool(
        description=(
            "List child pages under a parent page (or top-level pages if parent_id is omitted). "
            "Optionally filter top-level pages by workspace_id (UUID, workspace name, or 'personal'). "
            "Returns id, icon, title, workspace_id, child_count, and updated_at."
        )
    )
    async def list_pages(
        parent_id: Annotated[
            str | None,
            Field(description="Parent page UUID, or omit/'root' for top-level pages."),
        ] = None,
        workspace_id: Annotated[
            str | None,
            Field(description="Optional workspace UUID, exact name, or 'personal' (for top-level pages)."),
        ] = None,
        include_trash: Annotated[
            bool,
            Field(description="Whether to include trashed pages."),
        ] = False,
    ) -> str:
        user = _require_user()
        parsed_parent = _parse_optional_parent_id(parent_id)
        async with _session_factory()() as session:
            ws_filter: Literal["all", "open"] | uuid.UUID = "all"
            if workspace_id is not None:
                resolved = await _resolve_workspace_filter(
                    session, user_id=user.id, raw=workspace_id
                )
                ws_filter = resolved if resolved is not None else "all"
            pages = await pages_service.list_pages(
                session,
                user_id=user.id,
                parent_id=parsed_parent,
                include_trash=include_trash,
                workspace_filter=ws_filter,
            )

        if not pages:
            loc = f"under {parsed_parent}" if parsed_parent else "at top level"
            return f"No pages found {loc}."

        lines: list[str] = []
        for p in pages:
            icon_prefix = f"{p.icon} " if p.icon else ""
            title = p.title or "Untitled"
            trash_tag = " [TRASHED]" if p.deleted_at is not None else ""
            ws_tag = f", workspace_id: `{p.workspace_id}`" if p.workspace_id else ""
            lines.append(
                f"- {icon_prefix}**{title}**{trash_tag} "
                f"(id: `{p.id}`{ws_tag}, children: {p.child_count}, updated_at: {_fmt_ts(p.updated_at)})"
            )
        return "\n".join(lines)

    @mcp.tool(
        description=(
            "Get an indented outline of the page hierarchy with page IDs. "
            "When workspaces exist and no root_id or workspace_id is given, groups pages by workspace, then Personal, "
            "then collections (the pages of one app each)."
        )
    )
    async def get_page_tree(
        root_id: Annotated[
            str | None,
            Field(description="Optional root page UUID to start from; omit for full outline."),
        ] = None,
        workspace_id: Annotated[
            str | None,
            Field(description="Optional workspace UUID, exact name, or 'personal'."),
        ] = None,
        max_depth: Annotated[
            int,
            Field(description="Maximum nesting depth to return (1-10, default 3).", ge=1, le=10),
        ] = 3,
    ) -> str:
        user = _require_user()
        parsed_root = _parse_optional_parent_id(root_id, "root_id")

        async with _session_factory()() as session:
            ws_rows = list(
                (
                    await session.scalars(
                        select(Workspace)
                        .where(Workspace.user_id == user.id, Workspace.purged.is_(False))
                        .order_by(
                            Workspace.sort_order.asc(),
                            Workspace.created_at.asc(),
                            Workspace.id.asc(),
                        )
                    )
                ).all()
            )
            ws_filter: uuid.UUID | Literal["open"] | None = None
            if workspace_id is not None:
                ws_filter = await _resolve_workspace_filter(
                    session, user_id=user.id, raw=workspace_id
                )
            all_rows = list(
                (
                    await session.scalars(
                        select(Page)
                        .where(
                            Page.user_id == user.id,
                            Page.purged.is_(False),
                            Page.deleted_at.is_(None),
                        )
                        .order_by(
                            Page.sort_order.asc(),
                            Page.created_at.asc(),
                            Page.id.asc(),
                        )
                    )
                ).all()
            )

        live_ws_ids = {w.id for w in ws_rows}
        by_id: dict[uuid.UUID, Page] = {p.id: p for p in all_rows}
        children_by_parent: dict[uuid.UUID | None, list[Page]] = {}
        for p in all_rows:
            children_by_parent.setdefault(p.parent_id, []).append(p)

        lines: list[str] = []
        visited: set[uuid.UUID] = set()

        def _walk(node: Page, depth: int) -> None:
            if node.id in visited:
                return
            visited.add(node.id)
            indent = "  " * depth
            icon_prefix = f"{node.icon} " if node.icon else ""
            title = node.title or "Untitled"
            kids = children_by_parent.get(node.id, [])
            more_hint = (
                f", {len(kids)} child(ren) omitted"
                if kids and depth + 1 >= max_depth
                else ""
            )
            lines.append(
                f"{indent}- {icon_prefix}{title} (id: `{node.id}`{more_hint})"
            )
            if depth + 1 < max_depth:
                for child in kids:
                    _walk(child, depth + 1)

        if parsed_root is not None:
            root_page = by_id.get(parsed_root)
            if root_page is None:
                raise ToolError(f"Page '{parsed_root}' not found or is trashed.")
            _walk(root_page, 0)
            return "\n".join(lines) if lines else "No active pages found."

        top_pages = children_by_parent.get(None, [])
        if ws_filter is not None:
            if ws_filter == "open":
                filtered = [p for p in top_pages if p.workspace_id is None or p.workspace_id not in live_ws_ids]
            else:
                filtered = [p for p in top_pages if p.workspace_id == ws_filter]
            if not filtered:
                return "No active pages found."
            for p in filtered:
                _walk(p, 0)
            return "\n".join(lines)

        # Keep exact flat output when no workspaces exist.
        if not ws_rows:
            if not top_pages:
                return "No active pages found."
            for p in top_pages:
                _walk(p, 0)
            return "\n".join(lines)

        # Grouped view when workspaces exist: workspaces, Personal, collections.
        def _section(head: str, pages: list[Page]) -> None:
            lines.append(f"## {head}")
            if not pages:
                lines.append("(empty)")
            for p in pages:
                _walk(p, 0)
            lines.append("")

        def _workspaces(kind: str) -> None:
            for ws in ws_rows:
                if ws.kind != kind:
                    continue
                icon_prefix = f"{ws.icon} " if ws.icon else ""
                of_app = f", collection of {ws.app_name}" if ws.kind == "app" else ""
                _section(
                    f"{icon_prefix}{ws.name} (workspace_id: `{ws.id}`{of_app})",
                    [p for p in top_pages if p.workspace_id == ws.id],
                )

        _workspaces("own")
        _section(
            "Personal",
            [p for p in top_pages if p.workspace_id is None or p.workspace_id not in live_ws_ids],
        )
        _workspaces("app")
        return "\n".join(lines).strip()

    @mcp.tool(
        description=(
            "Search the user's notes using hybrid (keyword + semantic), keyword, or semantic search. "
            "Optionally filter by workspace_id (UUID, exact name, or 'personal'). "
            "Returns ranked matches with page_id, title, heading_path, and snippet."
        )
    )
    async def search_notes(
        query: Annotated[str, Field(description="Search query text.", min_length=1)],
        mode: Annotated[
            Literal["hybrid", "keyword", "semantic"],
            Field(description="Search mode: 'hybrid' (default), 'keyword', or 'semantic'."),
        ] = "hybrid",
        limit: Annotated[
            int,
            Field(description="Maximum results to return (1-50, default 10).", ge=1, le=50),
        ] = 10,
        workspace_id: Annotated[
            str | None,
            Field(description="Optional workspace UUID, exact name, or 'personal'."),
        ] = None,
    ) -> str:
        user = _require_user()
        if not query.strip():
            raise ToolError("query must not be empty.")
        async with _session_factory()() as session:
            allowed_ids: list[uuid.UUID] | None = None
            if workspace_id is not None:
                ws_filter = await _resolve_workspace_filter(
                    session, user_id=user.id, raw=workspace_id
                )
                if ws_filter is not None:
                    allowed_ids = await search_service.get_workspace_page_ids(
                        session, user_id=user.id, workspace_filter=ws_filter
                    )
            hits, effective_mode = await search_service.run_search(
                session,
                user_id=user.id,
                query=query,
                mode=mode,
                limit=limit,
                include_trash=False,
                ollama=_ollama(),
                semantic_enabled=_is_semantic_enabled(),
                disable_semantic=_disable_semantic,
                allowed_page_ids=allowed_ids,
            )

        if not hits:
            return f"No matching notes found (mode: {effective_mode})."

        lines: list[str] = [f"Search results (mode: {effective_mode}):", ""]
        for idx, h in enumerate(hits, start=1):
            icon_prefix = f"{h.icon} " if h.icon else ""
            title = h.title or "Untitled"
            heading = " > ".join(h.heading_path) if h.heading_path else "(Top level)"
            lines.append(
                f"{idx}. {icon_prefix}**{title}** (page_id: `{h.page_id}`, score: {h.score:.4f})\n"
                f"   Section: {heading}\n"
                f"   Snippet: {h.snippet}"
            )
        return "\n".join(lines)

    @mcp.tool(
        description=(
            "Read a page's full metadata, children list, and Markdown content. "
            "Optionally include 1-based line numbers."
        )
    )
    async def read_page(
        page_id: Annotated[str, Field(description="UUID of the page to read.")],
        with_line_numbers: Annotated[
            bool,
            Field(description="Prefix each content line with its 1-based line number."),
        ] = False,
    ) -> str:
        user = _require_user()
        page_uuid = _parse_uuid(page_id, "page_id")
        async with _session_factory()() as session:
            try:
                page = await pages_service.get_page(
                    session, user_id=user.id, page_id=page_uuid
                )
            except AppError as exc:
                raise ToolError(exc.message) from exc

            eff_ws_id = await _resolve_effective_workspace_id(
                session,
                user_id=user.id,
                parent_id=page.parent_id,
                workspace_id=page.workspace_id,
            )
            ws_label = "personal"
            if eff_ws_id is not None:
                ws = await session.scalar(
                    select(Workspace).where(
                        Workspace.id == eff_ws_id,
                        Workspace.user_id == user.id,
                        Workspace.purged.is_(False),
                    )
                )
                if ws is not None:
                    ws_label = f"{(ws.icon + ' ') if ws.icon else ''}{ws.name} (id: `{ws.id}`)"

            children = await pages_service.list_pages(
                session,
                user_id=user.id,
                parent_id=page_uuid,
                include_trash=page.deleted_at is not None,
            )

        icon_str = page.icon or "none"
        parent_str = str(page.parent_id) if page.parent_id else "root"
        header_lines = [
            f"# {page.title or 'Untitled'}",
            "",
            f"- id: `{page.id}`",
            f"- icon: {icon_str}",
            f"- cover: {page.cover or 'none'}",
            f"- parent_id: `{parent_str}`",
            f"- workspace: {ws_label}",
            f"- rev: {page.rev}",
            f"- is_favorite: {str(page.is_favorite).lower()}",
            f"- updated_at: {_fmt_ts(page.updated_at)}",
        ]
        if page.deleted_at is not None:
            header_lines.append(f"- deleted_at: {_fmt_ts(page.deleted_at)} (TRASHED)")

        if children:
            header_lines.append("- children:")
            for ch in children:
                c_icon = f"{ch.icon} " if ch.icon else ""
                header_lines.append(
                    f"  - {c_icon}{ch.title or 'Untitled'} (id: `{ch.id}`)"
                )
        else:
            header_lines.append("- children: none")

        body = page.content
        if with_line_numbers and body:
            numbered = [
                f"{idx}: {ln}" for idx, ln in enumerate(body.splitlines(), start=1)
            ]
            body = "\n".join(numbered)

        header_lines.extend(["", "## Content", "", body if body else "(empty)"])
        return "\n".join(header_lines)

    async def _new_page(
        *,
        title: str,
        content: str,
        icon: str | None = None,
        cover: str | None = None,
        parent_id: uuid.UUID | None = None,
        workspace_id: str | None = None,
        collection: str | None = None,
    ) -> tuple[PageOut, WorkspaceOut | None]:
        """Every page an agent makes: `place_new_page` says where it goes."""
        user = _require_user()
        now = now_utc_ms()
        async with _session_factory()() as session:
            async with session.begin():
                try:
                    place = await collections_service.place_new_page(
                        session,
                        user_id=user.id,
                        parent_id=parent_id,
                        workspace_id=workspace_id,
                        collection=collection,
                        source="mcp",
                        key=_key(),
                    )
                except AppError as exc:
                    raise ToolError(exc.message) from exc
                change = SyncChangeIn(
                    id=uuid.uuid4(),
                    base_rev=0,
                    parent_id=parent_id,
                    workspace_id=place.workspace_id,
                    title=title,
                    icon=icon,
                    cover=cover or None,
                    content=canonical_content(content),
                    sort_order=await pages_service.next_page_order(
                        session,
                        user_id=user.id,
                        parent_id=parent_id,
                        workspace_id=place.workspace_id,
                    ),
                    is_favorite=False,
                    created_at=now,
                    updated_at=now,
                )
                res = await pages_service.apply_change(
                    session, user_id=user.id, change=change, source="mcp", key=_key()
                )
                if res.status == "rejected" or res.page is None:
                    raise ToolError(res.error or "Failed to create page.")
                home = WorkspaceOut.model_validate(place.workspace) if place.workspace else None
        return res.page, home

    @mcp.tool(
        description=(
            "Create a new Markdown note page. Optionally place it inside a workspace (workspace_id as UUID, "
            "exact name, or 'personal'), in a collection, or under a parent page (sub-pages inherit their "
            "parent's workspace). With none of these, a key made for an app puts the page into that app's "
            "collection, any other key into Personal. Returns the created page's id and rev."
        )
    )
    async def create_page(
        title: Annotated[str, Field(description="Page title (max 500 chars).")],
        content: Annotated[
            str,
            Field(description="Markdown content following §3 subset."),
        ] = "",
        parent_id: Annotated[
            str | None,
            Field(description="Optional parent page UUID (omit for top-level page)."),
        ] = None,
        workspace_id: Annotated[
            str | None,
            Field(description="Optional workspace UUID, exact name, or 'personal' (ignored when parent_id is given)."),
        ] = None,
        collection: Annotated[str | None, Field(description=_COLLECTION_HELP)] = None,
        icon: Annotated[
            str | None,
            Field(description="Optional single emoji icon."),
        ] = None,
        cover: Annotated[
            str | None,
            Field(
                description=(
                    "Banner across the top of the page, like a Notion cover: 'preset:<name>' for a built-in one "
                "(" + ", ".join(COVER_PRESETS) + "), 'nsfile://<id>' for an image uploaded with `upload_file`, "
                "or an https image URL. Add '#y=<0-100>' to choose which part of a picture shows "
                "(0 = top, 50 = middle, 100 = bottom)."
                )
            ),
        ] = None,
    ) -> str:
        user = _require_user()
        parsed_parent = _parse_optional_parent_id(parent_id)
        p, home = await _new_page(
            title=title,
            content=content,
            icon=icon,
            cover=cover,
            parent_id=parsed_parent,
            workspace_id=workspace_id,
            collection=collection,
        )
        ws_line = f"\n- workspace_id: `{p.workspace_id}`" if p.workspace_id else ""
        if home is not None and home.kind == "app":
            ws_line += f"\n- collection: {home.name}"
        return (
            f"Created page **{p.title or 'Untitled'}**.\n"
            f"- id: `{p.id}`{ws_line}\n"
            f"- rev: {p.rev}\n"
            f"- seq: {p.seq}"
        )

    @mcp.tool(
        description=(
            "Replace one or more fields of an existing page (`title`, `content`, `icon`, `cover`, `is_favorite`). "
            "Pass `expected_rev` to prevent overwriting concurrent edits."
        )
    )
    async def update_page(
        page_id: Annotated[str, Field(description="UUID of the page to update.")],
        title: Annotated[str | None, Field(description="New page title.")] = None,
        content: Annotated[str | None, Field(description="Full replacement Markdown content.")] = None,
        icon: Annotated[
            str | None,
            Field(description="New emoji icon (pass empty string '' to clear)."),
        ] = None,
        cover: Annotated[
            str | None,
            Field(
                description=(
                    "Banner across the top of the page, like a Notion cover: 'preset:<name>' for a built-in one "
                "(" + ", ".join(COVER_PRESETS) + "), 'nsfile://<id>' for an image uploaded with `upload_file`, "
                "or an https image URL. Add '#y=<0-100>' to choose which part of a picture shows "
                "(0 = top, 50 = middle, 100 = bottom). Pass '' to remove the cover."
                )
            ),
        ] = None,
        is_favorite: Annotated[bool | None, Field(description="Favorite flag.")] = None,
        expected_rev: Annotated[
            int | None,
            Field(description="Expected current server rev; rejects if stale.", ge=1),
        ] = None,
    ) -> str:
        user = _require_user()
        page_uuid = _parse_uuid(page_id, "page_id")
        if (
            title is None
            and content is None
            and icon is None
            and cover is None
            and is_favorite is None
        ):
            raise ToolError(
                "Provide at least one field to update (title, content, icon, cover, or is_favorite)."
            )

        now = now_utc_ms()
        async with _session_factory()() as session:
            async with session.begin():
                existing = await session.scalar(
                    select(Page)
                    .where(
                        Page.id == page_uuid,
                        Page.user_id == user.id,
                        Page.purged.is_(False),
                    )
                    .with_for_update()
                )
                if existing is None:
                    raise ToolError(f"Page '{page_uuid}' not found.")

                if expected_rev is not None and expected_rev != existing.rev:
                    raise ToolError(
                        f"Revision mismatch: expected rev {expected_rev}, "
                        f"but current server rev is {existing.rev}. "
                        f"Call read_page again before retrying."
                    )

                new_icon = (
                    existing.icon
                    if icon is None
                    else (None if icon == "" else icon)
                )
                change = SyncChangeIn(
                    id=existing.id,
                    base_rev=existing.rev,
                    parent_id=existing.parent_id,
                    workspace_id=existing.workspace_id,
                    title=existing.title if title is None else title,
                    icon=new_icon,
                    cover=existing.cover if cover is None else (cover or None),
                    content=existing.content if content is None else canonical_content(content),
                    sort_order=existing.sort_order,
                    is_favorite=(
                        existing.is_favorite if is_favorite is None else is_favorite
                    ),
                    created_at=existing.created_at,
                    updated_at=now,
                    deleted_at=existing.deleted_at,
                    purged=False,
                )
                res = await pages_service.apply_change(
                    session,
                    user_id=user.id,
                    change=change,
                    source="mcp",
                    device_id=None,
                    key=_key(),
                )
                if res.status == "rejected" or res.page is None:
                    raise ToolError(res.error or "Failed to update page.")

        p = res.page
        return (
            f"Updated page **{p.title or 'Untitled'}**.\n"
            f"- id: `{p.id}`\n"
            f"- rev: {p.rev}\n"
            f"- seq: {p.seq}"
        )

    @mcp.tool(
        description=(
            "Apply atomic exact find-and-replace edits in order to a page's Markdown content. "
            "Each `old_text` must match exactly once; otherwise no edits are applied."
        )
    )
    async def edit_page(
        page_id: Annotated[str, Field(description="UUID of the page to edit.")],
        edits: Annotated[
            list[EditOperation],
            Field(description="Ordered list of {old_text, new_text} replacements.", min_length=1),
        ],
        expected_rev: Annotated[
            int | None,
            Field(description="Expected current server rev; rejects if stale.", ge=1),
        ] = None,
    ) -> str:
        user = _require_user()
        page_uuid = _parse_uuid(page_id, "page_id")
        if not edits:
            raise ToolError("edits must contain at least one {old_text, new_text} item.")

        now = now_utc_ms()
        async with _session_factory()() as session:
            async with session.begin():
                existing = await session.scalar(
                    select(Page)
                    .where(
                        Page.id == page_uuid,
                        Page.user_id == user.id,
                        Page.purged.is_(False),
                    )
                    .with_for_update()
                )
                if existing is None:
                    raise ToolError(f"Page '{page_uuid}' not found.")

                if expected_rev is not None and expected_rev != existing.rev:
                    raise ToolError(
                        f"Revision mismatch: expected rev {expected_rev}, "
                        f"but current server rev is {existing.rev}. "
                        f"Call read_page again before retrying."
                    )

                working = existing.content
                for idx, op in enumerate(edits, start=1):
                    if not op.old_text:
                        raise ToolError(
                            f"Edit {idx} failed: old_text must not be empty. No edits applied."
                        )
                    matches = working.count(op.old_text)
                    if matches == 0:
                        raise ToolError(
                            f"Edit {idx} failed: old_text not found. No edits applied."
                        )
                    if matches > 1:
                        raise ToolError(
                            f"Edit {idx} failed: matches {matches} times, add more context. "
                            "No edits applied."
                        )
                    working = working.replace(op.old_text, op.new_text, 1)

                change = SyncChangeIn(
                    id=existing.id,
                    base_rev=existing.rev,
                    parent_id=existing.parent_id,
                    title=existing.title,
                    icon=existing.icon,
                    content=canonical_content(working),
                    sort_order=existing.sort_order,
                    is_favorite=existing.is_favorite,
                    created_at=existing.created_at,
                    updated_at=now,
                    deleted_at=existing.deleted_at,
                    purged=False,
                )
                res = await pages_service.apply_change(
                    session,
                    user_id=user.id,
                    change=change,
                    source="mcp",
                    device_id=None,
                    key=_key(),
                )
                if res.status == "rejected" or res.page is None:
                    raise ToolError(res.error or "Failed to edit page.")

        p = res.page
        return (
            f"Applied {len(edits)} edit(s) to **{p.title or 'Untitled'}**.\n"
            f"- id: `{p.id}`\n"
            f"- rev: {p.rev}\n"
            f"- seq: {p.seq}"
        )

    @mcp.tool(
        description=(
            "Append Markdown content to the end of a page, or to the end of a specific heading section."
        )
    )
    async def append_to_page(
        page_id: Annotated[str, Field(description="UUID of the page.")],
        content: Annotated[str, Field(description="Markdown content to append.")],
        under_heading: Annotated[
            str | None,
            Field(description="Optional heading title; appends at the end of that section."),
        ] = None,
    ) -> str:
        user = _require_user()
        page_uuid = _parse_uuid(page_id, "page_id")
        now = now_utc_ms()

        async with _session_factory()() as session:
            async with session.begin():
                existing = await session.scalar(
                    select(Page)
                    .where(
                        Page.id == page_uuid,
                        Page.user_id == user.id,
                        Page.purged.is_(False),
                    )
                    .with_for_update()
                )
                if existing is None:
                    raise ToolError(f"Page '{page_uuid}' not found.")

                updated_content = _append_content_text(
                    existing.content, content, under_heading
                )
                change = SyncChangeIn(
                    id=existing.id,
                    base_rev=existing.rev,
                    parent_id=existing.parent_id,
                    title=existing.title,
                    icon=existing.icon,
                    content=canonical_content(updated_content),
                    sort_order=existing.sort_order,
                    is_favorite=existing.is_favorite,
                    created_at=existing.created_at,
                    updated_at=now,
                    deleted_at=existing.deleted_at,
                    purged=False,
                )
                res = await pages_service.apply_change(
                    session,
                    user_id=user.id,
                    change=change,
                    source="mcp",
                    device_id=None,
                    key=_key(),
                )
                if res.status == "rejected" or res.page is None:
                    raise ToolError(res.error or "Failed to append to page.")

        p = res.page
        return (
            f"Appended content to **{p.title or 'Untitled'}**.\n"
            f"- id: `{p.id}`\n"
            f"- rev: {p.rev}\n"
            f"- seq: {p.seq}"
        )

    async def _rewrite_content(page_id: str, change_fn, failure: str):  # type: ignore[no-untyped-def]
        """Locks the page, runs `change_fn(content) -> (new_content, info)`, saves a revision."""
        user = _require_user()
        page_uuid = _parse_uuid(page_id, "page_id")
        async with _session_factory()() as session:
            async with session.begin():
                existing = await session.scalar(
                    select(Page)
                    .where(Page.id == page_uuid, Page.user_id == user.id, Page.purged.is_(False))
                    .with_for_update()
                )
                if existing is None:
                    raise ToolError(f"Page '{page_uuid}' not found.")
                new_content, info = change_fn(existing.content)
                change = SyncChangeIn(
                    id=existing.id,
                    base_rev=existing.rev,
                    parent_id=existing.parent_id,
                    title=existing.title,
                    icon=existing.icon,
                    content=canonical_content(new_content),
                    sort_order=existing.sort_order,
                    is_favorite=existing.is_favorite,
                    created_at=existing.created_at,
                    updated_at=now_utc_ms(),
                    deleted_at=existing.deleted_at,
                    purged=False,
                )
                res = await pages_service.apply_change(
                    session, user_id=user.id, change=change, source="mcp", key=_key()
                )
                if res.status == "rejected" or res.page is None:
                    raise ToolError(res.error or failure)
        return res.page, info

    def _build_table(columns: list[str], rows: list[list[str]], align: list[str] | None) -> tables_service.Table:
        if not columns or not any(str(c).strip() for c in columns):
            raise ToolError("columns must name at least one column.")
        if len(columns) > 20:
            raise ToolError("A table can have at most 20 columns.")
        if len(rows) > 500:
            raise ToolError("A table can have at most 500 rows; split it into several tables.")
        if any(len(r) > len(columns) for r in rows):
            raise ToolError("A row has more cells than there are columns; add a column name for each.")
        bad = [a for a in (align or []) if a not in tables_service.ALIGNS]
        if bad:
            raise ToolError(f"align values must be one of {', '.join(tables_service.ALIGNS)}; got {bad[0]!r}.")
        return tables_service.Table(header=list(columns), align=list(align or []), rows=[list(r) for r in rows])

    @mcp.tool(
        description=(
            "Add a table to a page. Use it whenever you present structured data (a comparison, "
            "ranking, schedule, list of items with several attributes): the apps show it as a real "
            "grid the user can edit cell by cell. Give the column names and the rows as lists of cell "
            "strings; cells may use inline Markdown (bold, italic, code, links, page links) but no "
            "line breaks. A body cell that is `[ ]` or `[x]`, or starts with one and a space, shows as "
            "a checkbox the user can tick (good for a to-do or status column). Keep cells short (a few "
            "words or a number); put longer explanations in a "
            "list under the table. Numbers read best right-aligned. The table is appended to the end "
            "of the page, or of the section under `under_heading`, optionally after an `intro` line."
        )
    )
    async def create_table(
        page_id: Annotated[str, Field(description="UUID of the page.")],
        columns: Annotated[list[str], Field(description="Column names, left to right (1-20).")],
        rows: Annotated[
            list[list[str]],
            Field(description="Body rows, each a list of cell strings in column order. Short rows are padded."),
        ],
        align: Annotated[
            list[str] | None,
            Field(description="Optional per-column alignment: 'left', 'center', 'right' or 'none'."),
        ] = None,
        under_heading: Annotated[
            str | None,
            Field(description="Optional heading title; the table goes at the end of that section."),
        ] = None,
        intro: Annotated[
            str | None,
            Field(description="Optional one-line paragraph to put right above the table."),
        ] = None,
    ) -> str:
        table = _build_table(columns, rows, align)
        md = table.serialize()
        block = (intro.strip() + "\n\n" + md) if intro and intro.strip() else md

        def change(content: str):  # type: ignore[no-untyped-def]
            new = _append_content_text(content, block, under_heading)
            return new, len(tables_service.find_tables(canonical_content(new)))

        p, count = await _rewrite_content(page_id, change, "Failed to add the table.")
        return (
            f"Added a {table.column_count}-column, {len(table.rows)}-row table to **{p.title or 'Untitled'}** "
            f"(table {count} on the page).\n"
            f"- id: `{p.id}`\n- rev: {p.rev}\n\n{md}"
        )

    @mcp.tool(
        description=(
            "Change a table that is already on a page, found by its number (1 = the first table on the "
            "page, in reading order; `read_page` shows them). Pass `columns` and/or `rows` to replace "
            "them, `append_rows` to add rows at the bottom, `set_cells` to change single cells, `align` "
            "to change alignment, `column_widths` to size columns, or `delete=true` to remove the table. The "
            "table is rewritten in the canonical, column-aligned form; widths the user set by dragging are kept."
        )
    )
    async def update_table(
        page_id: Annotated[str, Field(description="UUID of the page.")],
        table_number: Annotated[int, Field(description="Which table on the page, counting from 1.", ge=1)] = 1,
        columns: Annotated[list[str] | None, Field(description="New column names (replaces the header).")] = None,
        rows: Annotated[list[list[str]] | None, Field(description="New body rows (replaces every row).")] = None,
        append_rows: Annotated[list[list[str]] | None, Field(description="Rows to add at the bottom.")] = None,
        set_cells: Annotated[
            list[dict] | None,
            Field(
                description=(
                    "Single-cell changes: objects {row, column, text}. `row` counts body rows from 1 "
                    "(0 = the header row); `column` counts from 1 or is a column name."
                )
            ),
        ] = None,
        align: Annotated[list[str] | None, Field(description="Per-column alignment: left, center, right, none.")] = None,
        column_widths: Annotated[
            list[int | None] | None,
            Field(description="Column widths in points, 40-2000 (about 780 fit on a Mac page); null = automatic. [] resets all."),
        ] = None,
        delete: Annotated[bool, Field(description="Remove the table from the page.")] = False,
    ) -> str:
        def change(content: str):  # type: ignore[no-untyped-def]
            found = tables_service.find_tables(content)
            if not found:
                raise ToolError("This page has no tables.")
            if table_number > len(found):
                raise ToolError(f"The page has {len(found)} table(s); there is no table {table_number}.")
            f = found[table_number - 1]
            if delete:
                lines = content.split("\n")
                after = lines[f.end :]
                if after and after[0] == "" and (f.start == 0 or lines[f.start - 1] == ""):
                    after = after[1:]
                return "\n".join(lines[: f.start] + after), None
            t = f.table
            header = list(columns) if columns is not None else list(t.header)
            body = [list(r) for r in rows] if rows is not None else [list(r) for r in t.rows]
            body += [list(r) for r in (append_rows or [])]
            new_align = list(align) if align is not None else (list(t.align) if columns is None else [])
            new = _build_table(header, body, new_align)
            if column_widths is not None:
                new.widths = tables_service.Table(header=new.header, widths=list(column_widths)).widths
            elif new.column_count == t.column_count:
                new.widths = list(t.widths)
            for cell in set_cells or []:
                if not isinstance(cell, dict) or "row" not in cell or "column" not in cell:
                    raise ToolError("Each set_cells item needs row, column and text.")
                r = int(cell["row"])
                col = cell["column"]
                if isinstance(col, str) and not col.isdigit():
                    names = [h.lower() for h in new.header]
                    if col.lower() not in names:
                        raise ToolError(f"No column named {col!r}; columns are {new.header}.")
                    c = names.index(col.lower())
                else:
                    c = int(col) - 1
                if not 0 <= c < new.column_count:
                    raise ToolError(f"Column {col} is out of range (1-{new.column_count}).")
                if r == 0:
                    new.header[c] = tables_service._clean(cell.get("text", ""))
                elif 1 <= r <= len(new.rows):
                    new.rows[r - 1][c] = tables_service._clean(cell.get("text", ""))
                else:
                    raise ToolError(f"Row {r} is out of range (0-{len(new.rows)}).")
            return tables_service.replace_table(content, f, new), new

        p, new = await _rewrite_content(page_id, change, "Failed to update the table.")
        if new is None:
            return f"Deleted table {table_number} from **{p.title or 'Untitled'}**.\n- id: `{p.id}`\n- rev: {p.rev}"
        return (
            f"Updated table {table_number} on **{p.title or 'Untitled'}** "
            f"({new.column_count} columns, {len(new.rows)} rows).\n"
            f"- id: `{p.id}`\n- rev: {p.rev}\n\n{new.serialize()}"
        )

    @mcp.tool(
        description=(
            "Move a page to a workspace (workspace_id = UUID or exact name), out to Personal "
            "(workspace_id = 'personal'), or under a new parent page (new_parent_id = page UUID). "
            "Optionally place it right after a specific sibling (`after_page_id`)."
        )
    )
    async def move_page(
        page_id: Annotated[str, Field(description="UUID of the page to move.")],
        new_parent_id: Annotated[
            str | None,
            Field(description="New parent page UUID, or null/omit/'root' for top level."),
        ] = None,
        workspace_id: Annotated[
            str | None,
            Field(description="Target workspace UUID, exact name, or 'personal' to move out of any workspace."),
        ] = None,
        after_page_id: Annotated[
            str | None,
            Field(description="Optional sibling UUID under the destination to place this page after."),
        ] = None,
    ) -> str:
        user = _require_user()
        page_uuid = _parse_uuid(page_id, "page_id")
        target_parent = _parse_optional_parent_id(new_parent_id, "new_parent_id")
        after_uuid = (
            _parse_uuid(after_page_id, "after_page_id")
            if after_page_id is not None and after_page_id.strip() != ""
            else None
        )
        now = now_utc_ms()

        async with _session_factory()() as session:
            async with session.begin():
                existing = await session.scalar(
                    select(Page)
                    .where(
                        Page.id == page_uuid,
                        Page.user_id == user.id,
                        Page.purged.is_(False),
                    )
                    .with_for_update()
                )
                if existing is None:
                    raise ToolError(f"Page '{page_uuid}' not found.")

                if target_parent is not None:
                    parent_ws = await _resolve_effective_workspace_id(
                        session, user_id=user.id, parent_id=target_parent, workspace_id=None
                    )
                    if workspace_id is not None:
                        requested_ws = await _resolve_workspace_filter(
                            session, user_id=user.id, raw=workspace_id
                        )
                        req_val = None if requested_ws == "open" else requested_ws
                        if req_val != parent_ws:
                            raise ToolError(
                                "Cannot set workspace_id that differs from new_parent_id's workspace."
                            )
                    target_ws: uuid.UUID | None = parent_ws
                elif workspace_id is not None:
                    requested_ws = await _resolve_workspace_filter(
                        session, user_id=user.id, raw=workspace_id
                    )
                    target_ws = None if requested_ws == "open" else requested_ws
                else:
                    # Keep the page's current workspace if moving to top level without specifying workspace_id.
                    target_ws = await _resolve_effective_workspace_id(
                        session,
                        user_id=user.id,
                        parent_id=existing.parent_id,
                        workspace_id=existing.workspace_id,
                    )

                parent_filter = (
                    Page.parent_id == target_parent
                    if target_parent is not None
                    else Page.parent_id.is_(None)
                )
                sibling_conds = [
                    Page.user_id == user.id,
                    parent_filter,
                    Page.id != page_uuid,
                    Page.purged.is_(False),
                    Page.deleted_at.is_(None),
                ]
                if target_parent is None:
                    if target_ws is None:
                        sibling_conds.append(Page.workspace_id.is_(None))
                    else:
                        sibling_conds.append(Page.workspace_id == target_ws)

                siblings = list(
                    (
                        await session.scalars(
                            select(Page)
                            .where(*sibling_conds)
                            .order_by(
                                Page.sort_order.asc(),
                                Page.created_at.asc(),
                                Page.id.asc(),
                            )
                        )
                    ).all()
                )

                if after_uuid is not None:
                    after_idx = next(
                        (i for i, s in enumerate(siblings) if s.id == after_uuid),
                        None,
                    )
                    if after_idx is None:
                        raise ToolError(
                            f"after_page_id '{after_uuid}' was not found among active siblings "
                            f"under parent '{target_parent or 'root'}'."
                        )
                    a = float(siblings[after_idx].sort_order)
                    if after_idx + 1 < len(siblings):
                        b = float(siblings[after_idx + 1].sort_order)
                        mid = (a + b) / 2.0
                        new_sort_order = mid if (a < mid < b) else (a + 1.0)
                    else:
                        new_sort_order = a + 1024.0
                elif siblings:
                    new_sort_order = float(siblings[-1].sort_order) + 1024.0
                else:
                    new_sort_order = 1024.0

                change = SyncChangeIn(
                    id=existing.id,
                    base_rev=existing.rev,
                    parent_id=target_parent,
                    workspace_id=target_ws,
                    title=existing.title,
                    icon=existing.icon,
                    content=existing.content,
                    sort_order=new_sort_order,
                    is_favorite=existing.is_favorite,
                    created_at=existing.created_at,
                    updated_at=now,
                    deleted_at=existing.deleted_at,
                    purged=False,
                )
                res = await pages_service.apply_change(
                    session,
                    user_id=user.id,
                    change=change,
                    source="mcp",
                    device_id=None,
                    key=_key(),
                )
                if res.status == "rejected" or res.page is None:
                    raise ToolError(res.error or "Failed to move page.")

        p = res.page
        return (
            f"Moved page **{p.title or 'Untitled'}**.\n"
            f"- id: `{p.id}`\n"
            f"- parent_id: `{p.parent_id or 'root'}`\n"
            f"- workspace_id: `{p.workspace_id or 'personal'}`\n"
            f"- sort_order: {p.sort_order}\n"
            f"- rev: {p.rev}"
        )

    @mcp.tool(
        description=(
            "Move a page to Trash, or permanently delete it and its descendants when permanent=true."
        )
    )
    async def delete_page(
        page_id: Annotated[str, Field(description="UUID of the page to delete.")],
        permanent: Annotated[
            bool,
            Field(description="If true, permanently purge the page and its subtree."),
        ] = False,
    ) -> str:
        user = _require_user()
        page_uuid = _parse_uuid(page_id, "page_id")
        now = now_utc_ms()

        async with _session_factory()() as session:
            async with session.begin():
                existing = await session.scalar(
                    select(Page)
                    .where(
                        Page.id == page_uuid,
                        Page.user_id == user.id,
                        Page.purged.is_(False),
                    )
                    .with_for_update()
                )
                if existing is None:
                    raise ToolError(f"Page '{page_uuid}' not found.")

                title_before = existing.title or "Untitled"
                change = SyncChangeIn(
                    id=existing.id,
                    base_rev=existing.rev,
                    parent_id=existing.parent_id,
                    title=existing.title,
                    icon=existing.icon,
                    content=existing.content,
                    sort_order=existing.sort_order,
                    is_favorite=existing.is_favorite,
                    created_at=existing.created_at,
                    updated_at=now,
                    deleted_at=existing.deleted_at or now,
                    purged=permanent,
                )
                res = await pages_service.apply_change(
                    session,
                    user_id=user.id,
                    change=change,
                    source="mcp",
                    device_id=None,
                    key=_key(),
                )
                if res.status == "rejected" or res.page is None:
                    raise ToolError(res.error or "Failed to delete page.")

        p = res.page
        action_word = "Permanently purged" if permanent else "Moved to Trash"
        return (
            f"{action_word} page **{title_before}**.\n"
            f"- id: `{p.id}`\n"
            f"- rev: {p.rev}\n"
            f"- purged: {str(p.purged).lower()}"
        )

    @mcp.tool(description="Restore a trashed page from Trash.")
    async def restore_page(
        page_id: Annotated[str, Field(description="UUID of the trashed page to restore.")],
    ) -> str:
        user = _require_user()
        page_uuid = _parse_uuid(page_id, "page_id")
        now = now_utc_ms()

        async with _session_factory()() as session:
            async with session.begin():
                existing = await session.scalar(
                    select(Page)
                    .where(Page.id == page_uuid, Page.user_id == user.id)
                    .with_for_update()
                )
                if existing is None:
                    raise ToolError(f"Page '{page_uuid}' not found.")
                if existing.purged:
                    raise ToolError(
                        f"Page '{page_uuid}' has been permanently purged and cannot be restored."
                    )
                if existing.deleted_at is None:
                    return (
                        f"Page **{existing.title or 'Untitled'}** is already active "
                        f"(id: `{existing.id}`, rev: {existing.rev})."
                    )

                change = SyncChangeIn(
                    id=existing.id,
                    base_rev=existing.rev,
                    parent_id=existing.parent_id,
                    title=existing.title,
                    icon=existing.icon,
                    content=existing.content,
                    sort_order=existing.sort_order,
                    is_favorite=existing.is_favorite,
                    created_at=existing.created_at,
                    updated_at=now,
                    deleted_at=None,
                    purged=False,
                )
                res = await pages_service.apply_change(
                    session,
                    user_id=user.id,
                    change=change,
                    source="mcp",
                    device_id=None,
                    key=_key(),
                )
                if res.status == "rejected" or res.page is None:
                    raise ToolError(res.error or "Failed to restore page.")

        p = res.page
        return (
            f"Restored page **{p.title or 'Untitled'}**.\n"
            f"- id: `{p.id}`\n"
            f"- rev: {p.rev}\n"
            f"- seq: {p.seq}"
        )

    @mcp.tool(
        description=(
            "List the most recently updated active pages. "
            "Optionally filter by workspace_id (UUID, exact name, or 'personal')."
        )
    )
    async def list_recent(
        limit: Annotated[
            int,
            Field(description="Number of recent pages to return (1-50, default 10).", ge=1, le=50),
        ] = 10,
        workspace_id: Annotated[
            str | None,
            Field(description="Optional workspace UUID, exact name, or 'personal'."),
        ] = None,
    ) -> str:
        user = _require_user()
        async with _session_factory()() as session:
            allowed_ids: list[uuid.UUID] | None = None
            if workspace_id is not None:
                ws_filter = await _resolve_workspace_filter(
                    session, user_id=user.id, raw=workspace_id
                )
                if ws_filter is not None:
                    allowed_ids = await search_service.get_workspace_page_ids(
                        session, user_id=user.id, workspace_filter=ws_filter
                    )
                    if not allowed_ids:
                        return "No active pages found."
            if allowed_ids is not None:
                sql = text(
                    """
                    SELECT p.id, p.title, p.icon, p.updated_at, p.rev
                    FROM pages p
                    WHERE p.user_id = :user_id
                      AND p.id = ANY(:allowed_ids)
                      AND p.purged IS FALSE
                      AND p.deleted_at IS NULL
                    ORDER BY p.updated_at DESC, p.seq DESC
                    LIMIT :limit
                    """
                )
                rows = (
                    await session.execute(
                        sql, {"user_id": user.id, "allowed_ids": allowed_ids, "limit": limit}
                    )
                ).all()
            else:
                sql = text(
                    """
                    WITH RECURSIVE active_pages AS (
                        SELECT id FROM pages
                        WHERE user_id = :user_id AND parent_id IS NULL AND purged IS FALSE AND deleted_at IS NULL
                        UNION ALL
                        SELECT p.id FROM pages p
                        JOIN active_pages ap ON p.parent_id = ap.id
                        WHERE p.user_id = :user_id AND p.purged IS FALSE AND p.deleted_at IS NULL
                    )
                    SELECT p.id, p.title, p.icon, p.updated_at, p.rev
                    FROM pages p
                    WHERE p.id IN (SELECT id FROM active_pages)
                    ORDER BY p.updated_at DESC, p.seq DESC
                    LIMIT :limit
                    """
                )
                rows = (
                    await session.execute(sql, {"user_id": user.id, "limit": limit})
                ).all()

        if not rows:
            return "No active pages found."

        lines = [
            f"- {(r.icon + ' ') if r.icon else ''}**{r.title or 'Untitled'}** "
            f"(id: `{r.id}`, rev: {r.rev}, updated_at: {_fmt_ts(r.updated_at)})"
            for r in rows
        ]
        return "\n".join(lines)

    @mcp.tool(description="Find pages semantically related to a given page.")
    async def find_related(
        page_id: Annotated[str, Field(description="UUID of the reference page.")],
        limit: Annotated[
            int,
            Field(description="Maximum related pages to return (1-20, default 5).", ge=1, le=20),
        ] = 5,
    ) -> str:
        user = _require_user()
        page_uuid = _parse_uuid(page_id, "page_id")
        async with _session_factory()() as session:
            try:
                results = await search_service.find_related_pages(
                    session,
                    user_id=user.id,
                    page_id=page_uuid,
                    limit=limit,
                    ollama=_ollama(),
                    semantic_enabled=_is_semantic_enabled(),
                    disable_semantic=_disable_semantic,
                )
            except AppError as exc:
                raise ToolError(exc.message) from exc

        if not results:
            return f"No related pages found for `{page_uuid}`."

        lines: list[str] = []
        for idx, r in enumerate(results, start=1):
            icon_prefix = f"{r.icon} " if r.icon else ""
            heading = " > ".join(r.heading_path) if r.heading_path else "(Top level)"
            lines.append(
                f"{idx}. {icon_prefix}**{r.title or 'Untitled'}** "
                f"(page_id: `{r.page_id}`, score: {r.score:.4f})\n"
                f"   Section: {heading}\n"
                f"   Snippet: {r.snippet}"
            )
        return "\n".join(lines)

    @mcp.tool(
        description=(
            "Ask a natural-language question answered strictly from the user's notes (RAG) with citations. "
            "Optionally scope the search to a page and its subtree, or to a workspace (UUID, name, or 'personal')."
        )
    )
    async def ask_notes(
        question: Annotated[str, Field(description="Question to answer from the notes.", min_length=1)],
        page_id: Annotated[
            str | None,
            Field(description="Optional page UUID to scope the question to its subtree."),
        ] = None,
        workspace_id: Annotated[
            str | None,
            Field(description="Optional workspace UUID, exact name, or 'personal'."),
        ] = None,
    ) -> str:
        user = _require_user()
        if not question.strip():
            raise ToolError("question must not be empty.")
        scoped_page = (
            _parse_uuid(page_id, "page_id")
            if page_id is not None and page_id.strip() != ""
            else None
        )
        cfg = fastapi_app.state.settings
        async with _session_factory()() as session:
            ws_filter: uuid.UUID | Literal["open"] | None = None
            if workspace_id is not None:
                ws_filter = await _resolve_workspace_filter(
                    session, user_id=user.id, raw=workspace_id
                )
            try:
                resp = await ai_service.ask_notes(
                    session,
                    user_id=user.id,
                    question=question.strip(),
                    page_id=scoped_page,
                    limit=8,
                    ollama=_ollama(),
                    settings=cfg,
                    semantic_enabled=_is_semantic_enabled(),
                    disable_semantic=_disable_semantic,
                    workspace_filter=ws_filter,
                )
            except AppError as exc:
                raise ToolError(exc.message) from exc

        out_lines = [resp.answer, "", f"Model: {resp.model}"]
        if resp.sources:
            out_lines.append("")
            out_lines.append("Sources:")
            for idx, src in enumerate(resp.sources, start=1):
                heading = " > ".join(src.heading_path) if src.heading_path else "(Top level)"
                out_lines.append(
                    f"[{idx}] **{src.title or 'Untitled'}** (page_id: `{src.page_id}`, section: {heading})"
                )
        return "\n".join(out_lines)

    @mcp.tool(
        description=(
            "Upload an image (PNG, JPEG, GIF, WebP, TIFF, BMP) or PDF, given as base64. Returns its file id "
            "and the Markdown that shows it in a page (`![name](nsfile://<id>)` for an image, "
            "`[📄 name](nsfile://<id>)` for a PDF). Pass `page_id` to append that Markdown to a page."
        )
    )
    async def upload_file(
        filename: Annotated[str, Field(description="File name with extension, e.g. 'receipt.jpg'.")],
        content_base64: Annotated[str, Field(description="The file's bytes, base64-encoded.")],
        page_id: Annotated[
            str | None,
            Field(description="Optional page UUID; the file's Markdown is appended to it."),
        ] = None,
    ) -> str:
        user = _require_user()
        data = _decode_base64(content_base64)
        cfg = fastapi_app.state.settings
        async with _session_factory()() as session:
            async with session.begin():
                try:
                    row = await files_service.save_upload(
                        session, settings=cfg, user_id=user.id, data=data, filename=filename
                    )
                except AppError as exc:
                    raise ToolError(exc.message) from exc
        md = files_service.markdown_for(row)
        lines = [
            f"Uploaded **{row.filename}** ({row.mime_type}, {row.size} bytes).",
            f"- file_id: `{row.id}`",
            f"- markdown: `{md}`",
        ]
        if page_id:
            lines.append("")
            lines.append(await append_to_page(page_id=page_id, content=md))
        return "\n".join(lines)

    @mcp.tool(
        description=(
            "Import the text of an image or PDF: reads a PDF's text layer and runs OCR on images and scanned "
            "pages. Give either `file_id` (an uploaded file, e.g. from an `nsfile://<id>` link in a page) or "
            "`content_base64`. Returns the text as Markdown paragraphs; pass `page_id` to append it to a page, or "
            "`title` and/or `collection` to keep it as a new page, instead of returning it all."
        )
    )
    async def import_text(
        file_id: Annotated[
            str | None, Field(description="UUID of an uploaded file (the id in nsfile://<id>).")
        ] = None,
        content_base64: Annotated[
            str | None, Field(description="An image or PDF, base64-encoded (instead of file_id).")
        ] = None,
        page_id: Annotated[
            str | None,
            Field(description="Optional page UUID; the imported text is appended to it."),
        ] = None,
        under_heading: Annotated[
            str | None,
            Field(description="With page_id: append at the end of this heading's section."),
        ] = None,
        collection: Annotated[
            str | None,
            Field(
                description=(
                    "Keep the text as a new page in this collection or workspace, by name or UUID; "
                    "made if no such name exists."
                )
            ),
        ] = None,
        title: Annotated[
            str | None,
            Field(
                description=(
                    "Keep the text as a new page with this title. Without `collection` it goes where "
                    "`create_page` would put it."
                )
            ),
        ] = None,
    ) -> str:
        user = _require_user()
        new_page = bool((collection or "").strip() or (title or "").strip())
        if new_page and page_id:
            raise ToolError(
                "Give either `page_id` (append to a page) or `title`/`collection` (a new page), not both."
            )
        if (file_id is None or not file_id.strip()) == (content_base64 is None or not content_base64.strip()):
            raise ToolError("Give exactly one of `file_id` or `content_base64`.")
        cfg = fastapi_app.state.settings
        try:
            file_title = "Imported text"
            if content_base64:
                data, mime = _decode_base64(content_base64), None
            else:
                fid = _parse_uuid(file_id.removeprefix("nsfile://"), "file_id")
                async with _session_factory()() as session:
                    row = await files_service.get_file(session, user_id=user.id, file_id=fid)
                data, mime = await files_service.read_bytes(cfg, row), row.mime_type
                file_title = row.filename.rsplit(".", 1)[0] or file_title
            result = await files_service.extract_text(cfg, data, mime)
        except AppError as exc:
            raise ToolError(exc.message) from exc

        summary = (
            f"Imported {len(result.text)} characters from {result.pages} page(s) "
            f"(method: {result.method}, OCR pages: {result.ocr_pages})."
        )
        if not result.text.strip():
            return summary + "\nNo text was found."
        if page_id:
            appended = await append_to_page(page_id=page_id, content=result.text, under_heading=under_heading)
            return summary + "\n\n" + appended
        if new_page:
            created = await create_page(
                title=(title or "").strip() or file_title, content=result.text, collection=collection
            )
            return summary + "\n\n" + created
        return summary + "\n\n" + result.text

    @mcp.tool(
        description=(
            "Get the user's note-taking taste: their own description of how they like notes written "
            "(structure, formatting, tone, wording, thought process). Read it before writing or rewriting notes."
        )
    )
    async def get_note_taste() -> str:
        user = _require_user()
        async with _session_factory()() as session:
            taste, at = await taste_service.get_taste(session, user_id=user.id)
        if not taste.strip():
            return (
                "The user has not written a note-taking taste yet (Settings → Note-taking taste in the apps). "
                "Match the style of their existing notes instead."
            )
        return f"Note-taking taste (updated {_fmt_ts(at)}):\n\n{taste}"

    @mcp.tool(
        description=(
            "Replace the user's note-taking taste (the style guide the AI follows). Only do this when the "
            "user asks you to; read it with `get_note_taste` first and keep what they wrote unless told otherwise."
        )
    )
    async def update_note_taste(
        taste: Annotated[str, Field(description="The full new taste text (Markdown, max 20000 chars).", max_length=20000)],
    ) -> str:
        user = _require_user()
        async with _session_factory()() as session:
            async with session.begin():
                text, _ = await taste_service.set_taste(session, user_id=user.id, taste=taste)
        return f"Saved the note-taking taste ({len(text)} characters)."

    mcp_subapp = mcp.streamable_http_app()
    mcp_asgi = McpAuthASGIApp(fastapi_app=fastapi_app, mcp_app=mcp_subapp)
    return mcp, mcp_asgi
