from __future__ import annotations

import uuid
from datetime import datetime
from typing import Literal

from sqlalchemy import ColumnElement, delete, func, select, text
from sqlalchemy.dialects.postgresql import insert as pg_insert
from sqlalchemy.ext.asyncio import AsyncSession

from app.errors import AppError
from app.models import IndexQueue, Page, PageChunk, PageRevision, Workspace
from app.schemas import (
    MAX_APP_NAME_CHARS,
    KeyRef,
    PageOut,
    PageSummaryOut,
    RevisionOut,
    RevisionSummaryOut,
    SyncChangeIn,
    SyncChangeResultOut,
    SyncPullResponse,
    SyncPushResponse,
    SyncWorkspaceChangeIn,
    SyncWorkspaceResultOut,
    WorkspaceOut,
    WorkspaceSummaryOut,
    clean_app_name,
    normalize_utc_ms,
    now_utc_ms,
)
from app.services.merge import (
    FieldSnapshot,
    merge_scalar_fields,
    three_way_merge_content,
)

MAX_TITLE_CHARS = 500
MAX_CONTENT_BYTES = 1_048_576
MAX_ICON_CHARS = 64
MAX_WORKSPACE_NAME_CHARS = 120
MAX_COVER_CHARS = 2048
# A workspace's colour: the names of the text colours (docs/CONTRACT.md §3).
WORKSPACE_COLORS = ("gray", "brown", "orange", "yellow", "green", "blue", "purple", "pink", "red")
# A cover is a built-in "preset:<name>", an uploaded "nsfile://<id>" or an http(s) image URL,
# optionally followed by "#y=<0-100>" (vertical position of the picture, 50 = centred).
COVER_PREFIXES = ("preset:", "nsfile://", "https://", "http://")
# Built-in covers (colours in docs/CONTRACT.md §2.1; the apps draw them). Unknown names are kept and
# drawn as "gray", so a newer app can add presets without breaking older ones.
COVER_PRESETS = (
    "gray", "brown", "orange", "yellow", "green", "blue", "purple", "pink", "red",
    "loft", "highlighter", "dusk", "sea", "meadow", "ember", "night", "sand",
    # artwork, drawn by brand/make-covers.py: geometric, nature, space
    "tiles", "ribbons", "facets", "blocks", "overprint", "arches",
    "ridges", "dunes", "pines", "harbour", "valley", "poppies",
    "saturn", "eclipse", "earthrise", "nebula", "spiral", "starchart",
)


def cover_error(cover: str | None) -> str | None:
    if cover is None:
        return None
    if len(cover) > MAX_COVER_CHARS:
        return f"invalid_request: cover exceeds {MAX_COVER_CHARS} characters"
    bad = "invalid_request: cover must be preset:<name>, nsfile://<id> or an http(s) URL"
    if not cover.startswith(COVER_PREFIXES) or any(c.isspace() for c in cover):
        return bad
    base = cover.split("#y=", 1)[0] if "#y=" in cover else cover
    if base.startswith("nsfile://"):
        try:
            uuid.UUID(base[len("nsfile://"):])
        except ValueError:
            return bad
    elif base.startswith("preset:") and not base[len("preset:"):]:
        return bad
    elif base.startswith("http") and "://" in base and not base.split("://", 1)[1]:
        return bad
    return None

PageSource = Literal["app", "mcp", "ai", "api"]


def _advisory_lock_key(user_id: uuid.UUID) -> int:
    return int.from_bytes(user_id.bytes[:8], "big", signed=True)


async def lock_user(session: AsyncSession, user_id: uuid.UUID) -> None:
    """One writer at a time per person, until the transaction ends."""
    await session.execute(
        text("SELECT pg_advisory_xact_lock(:key)"), {"key": _advisory_lock_key(user_id)}
    )


def same_app(name: str) -> tuple[ColumnElement[bool], ...]:
    """Matches this app's live collection, the way the unique index compares names."""
    return (
        Workspace.kind == "app",
        Workspace.purged.is_(False),
        func.lower(func.btrim(Workspace.app_name)) == func.lower(func.btrim(name)),
    )


async def _next_seq(session: AsyncSession) -> int:
    val = await session.scalar(text("SELECT nextval('page_seq')"))
    assert val is not None
    return int(val)


async def _enqueue_index(
    session: AsyncSession,
    *,
    page_id: uuid.UUID,
    user_id: uuid.UUID,
    now: datetime,
) -> None:
    stmt = (
        pg_insert(IndexQueue)
        .values(page_id=page_id, user_id=user_id, enqueued_at=now)
        .on_conflict_do_update(
            index_elements=[IndexQueue.page_id],
            set_={"user_id": user_id, "enqueued_at": now},
        )
    )
    await session.execute(stmt)


async def _enqueue_descendants(
    session: AsyncSession,
    *,
    root_id: uuid.UUID,
    user_id: uuid.UUID,
    now: datetime,
) -> None:
    sql = text(
        """
        WITH RECURSIVE subtree AS (
            SELECT id FROM pages
            WHERE parent_id = :root_id AND user_id = :user_id AND purged IS FALSE
            UNION ALL
            SELECT p.id FROM pages p
            JOIN subtree s ON p.parent_id = s.id
            WHERE p.user_id = :user_id AND p.purged IS FALSE
        )
        INSERT INTO index_queue (page_id, user_id, enqueued_at)
        SELECT id, :user_id, :now FROM subtree
        ON CONFLICT (page_id) DO UPDATE
        SET user_id = EXCLUDED.user_id,
            enqueued_at = EXCLUDED.enqueued_at
        """
    )
    await session.execute(sql, {"root_id": root_id, "user_id": user_id, "now": now})


def _create_revision(
    session: AsyncSession,
    *,
    page: Page,
    device_id: uuid.UUID | None,
    key: KeyRef | None = None,
    source: PageSource,
    now: datetime,
) -> None:
    session.add(
        PageRevision(
            id=uuid.uuid4(),
            page_id=page.id,
            user_id=page.user_id,
            rev=page.rev,
            parent_id=page.parent_id,
            workspace_id=page.workspace_id,
            title=page.title,
            icon=page.icon,
            cover=page.cover,
            content=page.content,
            sort_order=page.sort_order,
            is_favorite=page.is_favorite,
            page_created_at=page.created_at,
            page_updated_at=page.updated_at,
            deleted_at=page.deleted_at,
            purged=page.purged,
            seq=page.seq,
            device_id=device_id,
            token_id=key.id if key else None,
            app_name=key.app_name if key else None,
            source=source,
            created_at=now,
        )
    )


def _opt_ts(dt: datetime | None) -> datetime | None:
    return normalize_utc_ms(dt) if dt is not None else None


def _is_identical_to_page(change: SyncChangeIn, existing: Page) -> bool:
    return (
        existing.parent_id == change.parent_id
        and existing.workspace_id == change.workspace_id
        and existing.title == change.title
        and existing.icon == change.icon
        and existing.cover == change.cover
        and existing.content == change.content
        and existing.sort_order == change.sort_order
        and existing.is_favorite == change.is_favorite
        and normalize_utc_ms(existing.created_at) == normalize_utc_ms(change.created_at)
        and normalize_utc_ms(existing.updated_at) == normalize_utc_ms(change.updated_at)
        and _opt_ts(existing.deleted_at) == _opt_ts(change.deleted_at)
        and existing.purged == change.purged
    )


def _is_identical_to_workspace(change: SyncWorkspaceChangeIn, existing: Workspace) -> bool:
    return (
        existing.name == change.name
        and existing.icon == change.icon
        and existing.color == change.color
        and existing.cover == change.cover
        and existing.sort_order == change.sort_order
        and normalize_utc_ms(existing.created_at) == normalize_utc_ms(change.created_at)
        and normalize_utc_ms(existing.updated_at) == normalize_utc_ms(change.updated_at)
        and existing.purged == change.purged
    )


async def resolve_effective_workspace(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    parent_id: uuid.UUID | None,
    candidate_workspace_id: uuid.UUID | None,
) -> uuid.UUID | None:
    """Resolve a page's effective workspace_id.

    Sub-pages inherit their root ancestor's workspace. If a workspace is missing,
    belongs to another user, or has been purged, coerce to None (Open) so offline
    note edits never get rejected due to a deleted workspace.
    """
    ws_id: uuid.UUID | None = candidate_workspace_id
    if parent_id is not None:
        curr_id: uuid.UUID | None = parent_id
        visited: set[uuid.UUID] = set()
        root_ws: uuid.UUID | None = None
        while curr_id is not None and len(visited) < 1000:
            if curr_id in visited:
                break
            visited.add(curr_id)
            row = (
                await session.execute(
                    select(Page.parent_id, Page.workspace_id, Page.user_id, Page.purged).where(
                        Page.id == curr_id
                    )
                )
            ).first()
            if row is None or row.user_id != user_id or row.purged:
                break
            root_ws = row.workspace_id
            curr_id = row.parent_id
        ws_id = root_ws

    if ws_id is None:
        return None
    ws_row = (
        await session.execute(
            select(Workspace.id).where(
                Workspace.id == ws_id,
                Workspace.user_id == user_id,
                Workspace.purged.is_(False),
            )
        )
    ).first()
    return ws_row.id if ws_row is not None else None


async def _apply_workspace_change_in_tx(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    change: SyncWorkspaceChangeIn,
    source: PageSource,
    device_id: uuid.UUID | None,
    key: KeyRef | None = None,
) -> SyncWorkspaceResultOut:
    await lock_user(session, user_id)

    clean_name = change.name.strip()
    if not change.purged and not clean_name:
        return SyncWorkspaceResultOut(
            id=change.id,
            status="rejected",
            error="invalid_request: workspace name cannot be empty",
        )
    if len(change.name) > MAX_WORKSPACE_NAME_CHARS:
        return SyncWorkspaceResultOut(
            id=change.id,
            status="rejected",
            error=f"too_large: workspace name exceeds {MAX_WORKSPACE_NAME_CHARS} characters",
        )
    if change.icon is not None and len(change.icon) > MAX_ICON_CHARS:
        return SyncWorkspaceResultOut(
            id=change.id,
            status="rejected",
            error=f"invalid_request: icon exceeds {MAX_ICON_CHARS} characters",
        )

    existing = await session.scalar(
        select(Workspace).where(Workspace.id == change.id).with_for_update()
    )
    if existing is not None and existing.user_id != user_id:
        return SyncWorkspaceResultOut(id=change.id, status="rejected", error="not_found")

    # Apps from before 0.9.0 send no `color` or `cover`: their edits keep what the server has.
    looks = {
        field: (
            (getattr(change, field) or None)
            if field in change.model_fields_set
            else getattr(existing, field, None)
        )
        for field in ("color", "cover")
    }
    if looks["color"] is not None and looks["color"] not in WORKSPACE_COLORS:
        return SyncWorkspaceResultOut(
            id=change.id,
            status="rejected",
            error=f"invalid_request: color must be one of {', '.join(WORKSPACE_COLORS)}",
        )
    cover_err = cover_error(looks["cover"])
    if cover_err is not None:
        return SyncWorkspaceResultOut(id=change.id, status="rejected", error=cover_err)

    now = now_utc_ms()
    normalized_name = "" if change.purged else clean_name
    normalized_icon = None if change.purged else (change.icon or None)
    if change.purged:
        looks = {"color": None, "cover": None}

    if existing is not None and existing.purged:
        if change.purged:
            return SyncWorkspaceResultOut(
                id=change.id,
                status="applied",
                workspace=WorkspaceOut.model_validate(existing),
            )
        return SyncWorkspaceResultOut(
            id=change.id,
            status="rejected",
            error="purged: workspace has been deleted",
        )

    async def _release_pages_to_open(ws_id: uuid.UUID) -> None:
        assigned = list(
            (
                await session.scalars(
                    select(Page)
                    .where(
                        Page.user_id == user_id,
                        Page.workspace_id == ws_id,
                        Page.purged.is_(False),
                    )
                    .order_by(Page.id)
                    .with_for_update()
                )
            ).all()
        )
        for p in assigned:
            p.workspace_id = None
            p.updated_at = now
            p.rev += 1
            p.seq = await _next_seq(session)
            await session.flush()
            _create_revision(session, page=p, device_id=device_id, key=key, source=source, now=now)

    if existing is None:
        if change.base_rev != 0:
            return SyncWorkspaceResultOut(id=change.id, status="rejected", error="not_found")
        # Only here can a client say that this is an app's collection; later pushes never change it.
        app_name = clean_app_name(change.app_name) if change.kind == "app" else None
        if change.kind == "app" and (app_name is None or len(app_name) > MAX_APP_NAME_CHARS):
            return SyncWorkspaceResultOut(
                id=change.id,
                status="rejected",
                error=f"invalid_request: a collection needs an app_name of 1-{MAX_APP_NAME_CHARS} characters",
            )
        if app_name is not None and not change.purged:
            taken = await session.scalar(
                select(Workspace.id).where(Workspace.user_id == user_id, *same_app(app_name))
            )
            if taken is not None:
                # The app has its collection already. Keep this one, with its pages, as an own workspace.
                app_name = None
        seq = await _next_seq(session)
        ws = Workspace(
            id=change.id,
            user_id=user_id,
            name=normalized_name,
            icon=normalized_icon,
            sort_order=change.sort_order,
            created_at=change.created_at,
            updated_at=now if change.purged else change.updated_at,
            purged=change.purged,
            rev=1,
            seq=seq,
            kind="own" if app_name is None else "app",
            app_name=app_name,
            **looks,
        )
        session.add(ws)
        await session.flush()
        if change.purged:
            await _release_pages_to_open(ws.id)
        return SyncWorkspaceResultOut(
            id=change.id,
            status="applied",
            workspace=WorkspaceOut.model_validate(ws),
        )

    if _is_identical_to_workspace(
        change.model_copy(update={"name": normalized_name, "icon": normalized_icon, **looks}),
        existing,
    ):
        return SyncWorkspaceResultOut(
            id=change.id,
            status="applied",
            workspace=WorkspaceOut.model_validate(existing),
        )

    effective_base_rev = 1 if change.base_rev == 0 else change.base_rev
    if effective_base_rev > existing.rev:
        return SyncWorkspaceResultOut(
            id=change.id,
            status="rejected",
            error=f"invalid_base_rev: base_rev {change.base_rev} exceeds server rev {existing.rev}",
        )

    if effective_base_rev == existing.rev:
        existing.name = normalized_name
        existing.icon = normalized_icon
        existing.color = looks["color"]
        existing.cover = looks["cover"]
        existing.sort_order = change.sort_order
        existing.updated_at = now if change.purged else change.updated_at
        existing.purged = change.purged
        existing.rev += 1
        existing.seq = await _next_seq(session)
        await session.flush()
        if change.purged:
            await _release_pages_to_open(existing.id)
        return SyncWorkspaceResultOut(
            id=change.id,
            status="applied",
            workspace=WorkspaceOut.model_validate(existing),
        )

    # Behind: LWW merge on updated_at; purging always wins.
    if change.purged:
        existing.name = ""
        existing.icon = None
        existing.color = None
        existing.cover = None
        existing.purged = True
        existing.updated_at = now
        existing.rev += 1
        existing.seq = await _next_seq(session)
        await session.flush()
        await _release_pages_to_open(existing.id)
    elif normalize_utc_ms(change.updated_at) > normalize_utc_ms(existing.updated_at):
        existing.name = normalized_name
        existing.icon = normalized_icon
        existing.color = looks["color"]
        existing.cover = looks["cover"]
        existing.sort_order = change.sort_order
        existing.updated_at = change.updated_at
        existing.rev += 1
        existing.seq = await _next_seq(session)
        await session.flush()

    return SyncWorkspaceResultOut(
        id=change.id,
        status="merged",
        workspace=WorkspaceOut.model_validate(existing),
    )


async def apply_workspace_change(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    change: SyncWorkspaceChangeIn,
    source: PageSource = "app",
    device_id: uuid.UUID | None = None,
    key: KeyRef | None = None,
) -> SyncWorkspaceResultOut:
    """Single transactional entry point for all workspace writes (sync push & MCP)."""
    if session.in_transaction():
        async with session.begin_nested():
            return await _apply_workspace_change_in_tx(
                session,
                user_id=user_id,
                change=change,
                source=source,
                device_id=device_id,
                key=key,
            )

    async with session.begin():
        return await _apply_workspace_change_in_tx(
            session,
            user_id=user_id,
            change=change,
            source=source,
            device_id=device_id,
            key=key,
        )


async def next_workspace_order(session: AsyncSession, user_id: uuid.UUID) -> float:
    last = await session.scalar(
        select(func.max(Workspace.sort_order)).where(
            Workspace.user_id == user_id, Workspace.purged.is_(False)
        )
    )
    return 1024.0 if last is None else float(last) + 1024.0


async def app_collection(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    app_name: str,
    source: PageSource,
    key: KeyRef | None = None,
) -> Workspace:
    """The app's collection, made now if it isn't there. Call it inside the transaction that writes
    the page: the lock makes two agents at the same moment end up with one, and lets a collection
    that is being deleted finish first, so it never catches a page."""
    await lock_user(session, user_id)
    find = select(Workspace).where(Workspace.user_id == user_id, *same_app(app_name))
    found = await session.scalar(find)
    if found is not None:
        return found
    now = now_utc_ms()
    result = await apply_workspace_change(
        session,
        user_id=user_id,
        change=SyncWorkspaceChangeIn(
            id=uuid.uuid4(),
            base_rev=0,
            name=app_name,
            sort_order=await next_workspace_order(session, user_id),
            created_at=now,
            updated_at=now,
            kind="app",
            app_name=app_name,
        ),
        source=source,
        key=key,
    )
    made = await session.scalar(find)
    if made is None:
        raise AppError(400, "invalid_request", result.error or "The collection could not be made.")
    return made


async def next_page_order(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    parent_id: uuid.UUID | None,
    workspace_id: uuid.UUID | None = None,
) -> float:
    """sort_order for a page at the end of its parent, workspace or Personal."""
    conditions = [Page.user_id == user_id, Page.purged.is_(False)]
    if parent_id is not None:
        conditions.append(Page.parent_id == parent_id)
    else:
        conditions += [Page.parent_id.is_(None), Page.workspace_id.is_not_distinct_from(workspace_id)]
    last = await session.scalar(select(func.max(Page.sort_order)).where(*conditions))
    return 1024.0 if last is None else float(last) + 1024.0


async def _validate_parent_and_no_cycle(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    page_id: uuid.UUID,
    parent_id: uuid.UUID | None,
) -> str | None:
    if parent_id is None:
        return None
    if parent_id == page_id:
        return "cycle: page cannot be its own parent"

    visited: set[uuid.UUID] = {page_id}
    curr_id: uuid.UUID | None = parent_id
    depth = 0
    while curr_id is not None:
        if curr_id in visited:
            return "cycle: parent_id creates a cycle"
        visited.add(curr_id)
        row = (
            await session.execute(
                select(Page.parent_id, Page.user_id, Page.purged).where(
                    Page.id == curr_id
                )
            )
        ).first()
        if row is None or row.user_id != user_id:
            return "not_found"
        if row.purged:
            return "purged: parent page has been permanently deleted"
        curr_id = row.parent_id
        depth += 1
        if depth > 1000:
            return "cycle: parent hierarchy exceeds maximum depth"
    return None


async def _purge_page_and_descendants(
    session: AsyncSession,
    *,
    page: Page,
    deleted_at_hint: datetime | None,
    device_id: uuid.UUID | None,
    key: KeyRef | None = None,
    source: PageSource,
    now: datetime,
) -> None:
    subtree_sql = text(
        """
        WITH RECURSIVE subtree AS (
            SELECT id FROM pages
            WHERE parent_id = :root_id AND user_id = :user_id AND purged IS FALSE
            UNION ALL
            SELECT p.id FROM pages p
            JOIN subtree s ON p.parent_id = s.id
            WHERE p.user_id = :user_id AND p.purged IS FALSE
        )
        SELECT id FROM subtree
        """
    )
    descendant_ids = list(
        (
            await session.scalars(
                subtree_sql, {"root_id": page.id, "user_id": page.user_id}
            )
        ).all()
    )

    # Purge root page first
    page.parent_id = None
    page.workspace_id = None
    page.title = ""
    page.icon = None
    page.cover = None
    page.content = ""
    page.is_favorite = False
    page.deleted_at = page.deleted_at or deleted_at_hint or now
    page.updated_at = now
    page.purged = True
    page.rev += 1
    page.seq = await _next_seq(session)

    await session.flush()
    _create_revision(session, page=page, device_id=device_id, key=key, source=source, now=now)
    await session.execute(delete(PageChunk).where(PageChunk.page_id == page.id))
    await _enqueue_index(session, page_id=page.id, user_id=page.user_id, now=now)

    if descendant_ids:
        descendants = list(
            (
                await session.scalars(
                    select(Page)
                    .where(Page.id.in_(descendant_ids), Page.user_id == page.user_id)
                    .order_by(Page.id)
                    .with_for_update()
                )
            ).all()
        )
        for desc in descendants:
            if desc.purged:
                continue
            desc.parent_id = None
            desc.workspace_id = None
            desc.title = ""
            desc.icon = None
            desc.cover = None
            desc.content = ""
            desc.is_favorite = False
            desc.deleted_at = desc.deleted_at or now
            desc.updated_at = now
            desc.purged = True
            desc.rev += 1
            desc.seq = await _next_seq(session)
            _create_revision(
                session, page=desc, device_id=device_id, key=key, source=source, now=now
            )
            await _enqueue_index(
                session, page_id=desc.id, user_id=desc.user_id, now=now
            )

        await session.execute(
            delete(PageChunk).where(PageChunk.page_id.in_(descendant_ids))
        )


async def _next_conflict_sort_order(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    parent_id: uuid.UUID | None,
    original_id: uuid.UUID,
    original_sort_order: float,
) -> float:
    parent_filter = (
        Page.parent_id == parent_id if parent_id is not None else Page.parent_id.is_(None)
    )
    next_sort = await session.scalar(
        select(func.min(Page.sort_order)).where(
            Page.user_id == user_id,
            parent_filter,
            Page.id != original_id,
            Page.purged.is_(False),
            Page.sort_order > original_sort_order,
        )
    )
    if next_sort is None:
        return original_sort_order + 1024.0
    midpoint = (original_sort_order + float(next_sort)) / 2.0
    if midpoint <= original_sort_order or midpoint >= float(next_sort):
        return original_sort_order + 1.0
    return midpoint


def _build_conflict_title(primary: str, fallback: str) -> str:
    suffix = " (conflict copy)"
    base_title = primary if primary else fallback
    if not base_title:
        return "(conflict copy)"
    max_base = MAX_TITLE_CHARS - len(suffix)
    return f"{base_title[:max_base]}{suffix}"


async def _apply_change_in_tx(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    change: SyncChangeIn,
    source: PageSource,
    device_id: uuid.UUID | None,
    key: KeyRef | None = None,
) -> SyncChangeResultOut:
    await lock_user(session, user_id)

    if len(change.title) > MAX_TITLE_CHARS:
        return SyncChangeResultOut(
            id=change.id,
            status="rejected",
            error=f"too_large: title exceeds {MAX_TITLE_CHARS} characters",
        )
    if len(change.content.encode("utf-8")) > MAX_CONTENT_BYTES:
        return SyncChangeResultOut(
            id=change.id,
            status="rejected",
            error="too_large: content exceeds 1 MB",
        )
    if change.icon is not None and len(change.icon) > MAX_ICON_CHARS:
        return SyncChangeResultOut(
            id=change.id,
            status="rejected",
            error=f"invalid_request: icon exceeds {MAX_ICON_CHARS} characters",
        )

    existing = await session.scalar(
        select(Page).where(Page.id == change.id).with_for_update()
    )

    # Strict user isolation: never reveal whether another user owns this UUID.
    if existing is not None and existing.user_id != user_id:
        return SyncChangeResultOut(id=change.id, status="rejected", error="not_found")

    # Apps from before covers existed send no `cover` key: their edits keep the server's cover.
    if "cover" not in change.model_fields_set:
        change = change.model_copy(
            update={"cover": existing.cover if existing is not None else None}
        )
    elif change.cover == "":
        change = change.model_copy(update={"cover": None})
    names_workspace = "workspace_id" in change.model_fields_set
    # Apps from before workspaces existed send no `workspace_id` key: keep the server's value.
    if "workspace_id" not in change.model_fields_set:
        change = change.model_copy(
            update={"workspace_id": existing.workspace_id if existing is not None else None}
        )
    cover_err = cover_error(change.cover)
    if cover_err is not None:
        return SyncChangeResultOut(id=change.id, status="rejected", error=cover_err)

    now = now_utc_ms()

    if existing is not None and existing.purged:
        if change.purged:
            return SyncChangeResultOut(
                id=change.id,
                status="applied",
                page=PageOut.model_validate(existing),
            )
        return SyncChangeResultOut(
            id=change.id,
            status="rejected",
            error="purged: page has been permanently deleted",
        )

    # New page
    if existing is None:
        if change.base_rev != 0:
            return SyncChangeResultOut(
                id=change.id, status="rejected", error="not_found"
            )

        effective_ws: uuid.UUID | None = None
        if not change.purged:
            parent_err = await _validate_parent_and_no_cycle(
                session,
                user_id=user_id,
                page_id=change.id,
                parent_id=change.parent_id,
            )
            if parent_err is not None:
                return SyncChangeResultOut(
                    id=change.id, status="rejected", error=parent_err
                )
            effective_ws = await resolve_effective_workspace(
                session,
                user_id=user_id,
                parent_id=change.parent_id,
                candidate_workspace_id=change.workspace_id,
            )
            if not names_workspace and change.parent_id is None and key and key.app_name:
                # A script with an app's key that names no place writes into that app's collection.
                home = await app_collection(
                    session, user_id=user_id, app_name=key.app_name, source=source, key=key
                )
                effective_ws = home.id

        seq = await _next_seq(session)
        page = Page(
            id=change.id,
            user_id=user_id,
            parent_id=None if change.purged else change.parent_id,
            workspace_id=None if change.purged else effective_ws,
            title="" if change.purged else change.title,
            icon=None if change.purged else change.icon,
            cover=None if change.purged else change.cover,
            content="" if change.purged else change.content,
            sort_order=change.sort_order,
            is_favorite=False if change.purged else change.is_favorite,
            created_at=change.created_at,
            updated_at=now if change.purged else change.updated_at,
            deleted_at=(change.deleted_at or now) if change.purged else change.deleted_at,
            purged=change.purged,
            rev=1,
            seq=seq,
        )
        session.add(page)
        await session.flush()
        _create_revision(
            session, page=page, device_id=device_id, key=key, source=source, now=now
        )
        await _enqueue_index(session, page_id=page.id, user_id=user_id, now=now)
        await session.flush()
        return SyncChangeResultOut(
            id=change.id,
            status="applied",
            page=PageOut.model_validate(page),
        )

    # Existing non-purged page
    if _is_identical_to_page(change, existing):
        return SyncChangeResultOut(
            id=change.id,
            status="applied",
            page=PageOut.model_validate(existing),
        )

    # If the client's initial base_rev=0 push actually succeeded on the server
    # (response lost) and the client kept editing, treat base_rev=0 as base_rev=1.
    effective_base_rev = 1 if change.base_rev == 0 else change.base_rev

    if effective_base_rev > existing.rev:
        return SyncChangeResultOut(
            id=change.id,
            status="rejected",
            error=f"invalid_base_rev: base_rev {change.base_rev} exceeds server rev {existing.rev}",
        )

    # Fast-forward apply
    if effective_base_rev == existing.rev:
        if change.purged:
            await _purge_page_and_descendants(
                session,
                page=existing,
                deleted_at_hint=change.deleted_at,
                device_id=device_id,
                key=key,
                source=source,
                now=now,
            )
            await session.flush()
            return SyncChangeResultOut(
                id=change.id,
                status="applied",
                page=PageOut.model_validate(existing),
            )

        parent_err = await _validate_parent_and_no_cycle(
            session,
            user_id=user_id,
            page_id=change.id,
            parent_id=change.parent_id,
        )
        if parent_err is not None:
            return SyncChangeResultOut(
                id=change.id, status="rejected", error=parent_err
            )

        effective_ws = await resolve_effective_workspace(
            session,
            user_id=user_id,
            parent_id=change.parent_id,
            candidate_workspace_id=change.workspace_id,
        )

        prev_trashed = existing.deleted_at is not None
        prev_parent = existing.parent_id
        prev_ws = existing.workspace_id
        existing.parent_id = change.parent_id
        existing.workspace_id = effective_ws
        existing.title = change.title
        existing.icon = change.icon
        existing.cover = change.cover
        existing.content = change.content
        existing.sort_order = change.sort_order
        existing.is_favorite = change.is_favorite
        existing.updated_at = change.updated_at
        existing.deleted_at = change.deleted_at
        existing.rev += 1
        existing.seq = await _next_seq(session)

        await session.flush()
        _create_revision(
            session, page=existing, device_id=device_id, key=key, source=source, now=now
        )
        await _enqueue_index(session, page_id=existing.id, user_id=user_id, now=now)
        if (
            prev_trashed != (existing.deleted_at is not None)
            or prev_parent != existing.parent_id
            or prev_ws != existing.workspace_id
        ):
            await _enqueue_descendants(
                session, root_id=existing.id, user_id=user_id, now=now
            )
        await session.flush()
        return SyncChangeResultOut(
            id=change.id,
            status="applied",
            page=PageOut.model_validate(existing),
        )

    # Client is behind (0 < effective_base_rev < existing.rev): merge against base revision
    base_rev_row = await session.scalar(
        select(PageRevision).where(
            PageRevision.page_id == existing.id,
            PageRevision.user_id == user_id,
            PageRevision.rev == effective_base_rev,
        )
    )
    if base_rev_row is None:
        return SyncChangeResultOut(
            id=change.id,
            status="rejected",
            error=f"invalid_base_rev: revision {effective_base_rev} not found",
        )

    merged_fields = merge_scalar_fields(
        base=FieldSnapshot(
            parent_id=base_rev_row.parent_id,
            workspace_id=base_rev_row.workspace_id,
            title=base_rev_row.title,
            icon=base_rev_row.icon,
            sort_order=base_rev_row.sort_order,
            is_favorite=base_rev_row.is_favorite,
            deleted_at=base_rev_row.deleted_at,
            purged=base_rev_row.purged,
            cover=base_rev_row.cover,
        ),
        server=FieldSnapshot(
            parent_id=existing.parent_id,
            workspace_id=existing.workspace_id,
            title=existing.title,
            icon=existing.icon,
            sort_order=existing.sort_order,
            is_favorite=existing.is_favorite,
            deleted_at=existing.deleted_at,
            purged=existing.purged,
            cover=existing.cover,
        ),
        client=FieldSnapshot(
            parent_id=change.parent_id,
            workspace_id=change.workspace_id,
            title=change.title,
            icon=change.icon,
            sort_order=change.sort_order,
            is_favorite=change.is_favorite,
            deleted_at=change.deleted_at,
            purged=change.purged,
            cover=change.cover,
        ),
        server_updated_at=existing.updated_at,
        client_updated_at=change.updated_at,
    )

    if merged_fields.purged:
        await _purge_page_and_descendants(
            session,
            page=existing,
            deleted_at_hint=change.deleted_at,
            device_id=device_id,
            key=key,
            source=source,
            now=now,
        )
        await session.flush()
        return SyncChangeResultOut(
            id=change.id,
            status="merged",
            page=PageOut.model_validate(existing),
        )

    parent_err = await _validate_parent_and_no_cycle(
        session,
        user_id=user_id,
        page_id=change.id,
        parent_id=merged_fields.parent_id,
    )
    if parent_err is not None:
        return SyncChangeResultOut(
            id=change.id, status="rejected", error=parent_err
        )

    merged_ws = await resolve_effective_workspace(
        session,
        user_id=user_id,
        parent_id=merged_fields.parent_id,
        candidate_workspace_id=merged_fields.workspace_id,
    )

    merged_content, has_conflict = three_way_merge_content(
        base_rev_row.content,
        existing.content,
        change.content,
    )

    fields_changed_on_server = (
        existing.parent_id != merged_fields.parent_id
        or existing.workspace_id != merged_ws
        or existing.title != merged_fields.title
        or existing.icon != merged_fields.icon
        or existing.cover != merged_fields.cover
        or existing.sort_order != merged_fields.sort_order
        or existing.is_favorite != merged_fields.is_favorite
        or _opt_ts(existing.deleted_at) != _opt_ts(merged_fields.deleted_at)
    )

    prev_trashed = existing.deleted_at is not None
    prev_parent = existing.parent_id
    prev_ws = existing.workspace_id

    if not has_conflict:
        existing.parent_id = merged_fields.parent_id
        existing.workspace_id = merged_ws
        existing.title = merged_fields.title
        existing.icon = merged_fields.icon
        existing.cover = merged_fields.cover
        existing.content = merged_content
        existing.sort_order = merged_fields.sort_order
        existing.is_favorite = merged_fields.is_favorite
        existing.deleted_at = merged_fields.deleted_at
        existing.updated_at = max(
            normalize_utc_ms(existing.updated_at),
            normalize_utc_ms(change.updated_at),
        )
        existing.rev += 1
        existing.seq = await _next_seq(session)

        await session.flush()
        _create_revision(
            session, page=existing, device_id=device_id, key=key, source=source, now=now
        )
        await _enqueue_index(session, page_id=existing.id, user_id=user_id, now=now)
        if (
            prev_trashed != (existing.deleted_at is not None)
            or prev_parent != existing.parent_id
            or prev_ws != existing.workspace_id
        ):
            await _enqueue_descendants(
                session, root_id=existing.id, user_id=user_id, now=now
            )
        await session.flush()
        return SyncChangeResultOut(
            id=change.id,
            status="merged",
            page=PageOut.model_validate(existing),
        )

    # Conflict: keep server's content on original, apply non-conflicting fields if any,
    # and create a conflict copy holding the client's content.
    if fields_changed_on_server:
        existing.parent_id = merged_fields.parent_id
        existing.workspace_id = merged_ws
        existing.title = merged_fields.title
        existing.icon = merged_fields.icon
        existing.cover = merged_fields.cover
        existing.sort_order = merged_fields.sort_order
        existing.is_favorite = merged_fields.is_favorite
        existing.deleted_at = merged_fields.deleted_at
        existing.updated_at = max(
            normalize_utc_ms(existing.updated_at),
            normalize_utc_ms(change.updated_at),
        )
        existing.rev += 1
        existing.seq = await _next_seq(session)
        await session.flush()
        _create_revision(
            session, page=existing, device_id=device_id, key=key, source=source, now=now
        )
        await _enqueue_index(session, page_id=existing.id, user_id=user_id, now=now)
        if (
            prev_trashed != (existing.deleted_at is not None)
            or prev_parent != existing.parent_id
            or prev_ws != existing.workspace_id
        ):
            await _enqueue_descendants(
                session, root_id=existing.id, user_id=user_id, now=now
            )

    copy_sort_order = await _next_conflict_sort_order(
        session,
        user_id=user_id,
        parent_id=existing.parent_id,
        original_id=existing.id,
        original_sort_order=existing.sort_order,
    )
    copy_seq = await _next_seq(session)
    conflict_copy = Page(
        id=uuid.uuid4(),
        user_id=user_id,
        parent_id=existing.parent_id,
        workspace_id=existing.workspace_id,
        title=_build_conflict_title(change.title, existing.title),
        icon=change.icon,
        cover=change.cover,
        content=change.content,
        sort_order=copy_sort_order,
        is_favorite=False,
        created_at=now,
        updated_at=change.updated_at,
        deleted_at=None,
        purged=False,
        rev=1,
        seq=copy_seq,
    )
    session.add(conflict_copy)
    await session.flush()
    _create_revision(
        session, page=conflict_copy, device_id=device_id, key=key, source=source, now=now
    )
    await _enqueue_index(session, page_id=conflict_copy.id, user_id=user_id, now=now)
    await session.flush()

    return SyncChangeResultOut(
        id=change.id,
        status="conflict",
        page=PageOut.model_validate(existing),
        conflict_copy=PageOut.model_validate(conflict_copy),
    )


async def apply_change(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    change: SyncChangeIn,
    source: PageSource = "app",
    device_id: uuid.UUID | None = None,
    key: KeyRef | None = None,
) -> SyncChangeResultOut:
    """Single transactional entry point for all page writes (sync push & future MCP)."""
    if session.in_transaction():
        async with session.begin_nested():
            return await _apply_change_in_tx(
                session,
                user_id=user_id,
                change=change,
                source=source,
                device_id=device_id,
                key=key,
            )

    async with session.begin():
        return await _apply_change_in_tx(
            session,
            user_id=user_id,
            change=change,
            source=source,
            device_id=device_id,
            key=key,
        )


def _topological_batch_order(changes: list[SyncChangeIn]) -> list[int]:
    """Order batch indices so parent creations run before children in the same batch.

    Preserves relative order for independent items and same-ID sequences, and falls
    back to original order if a cycle exists within the batch.
    """
    n = len(changes)
    if n <= 1:
        return list(range(n))

    first_idx_by_id: dict[uuid.UUID, int] = {}
    for idx, ch in enumerate(changes):
        first_idx_by_id.setdefault(ch.id, idx)

    deps: dict[int, set[int]] = {i: set() for i in range(n)}
    rev_deps: dict[int, list[int]] = {i: [] for i in range(n)}
    prev_same_id: dict[uuid.UUID, int] = {}

    for idx, ch in enumerate(changes):
        if ch.id in prev_same_id:
            p = prev_same_id[ch.id]
            if p not in deps[idx]:
                deps[idx].add(p)
                rev_deps[p].append(idx)
        prev_same_id[ch.id] = idx

        if ch.parent_id is not None and ch.parent_id != ch.id:
            parent_idx = first_idx_by_id.get(ch.parent_id)
            if parent_idx is not None and parent_idx != idx:
                if parent_idx not in deps[idx]:
                    deps[idx].add(parent_idx)
                    rev_deps[parent_idx].append(idx)

    import heapq

    in_degree = {i: len(deps[i]) for i in range(n)}
    heap = [i for i in range(n) if in_degree[i] == 0]
    heapq.heapify(heap)

    order: list[int] = []
    seen: set[int] = set()
    while heap:
        curr = heapq.heappop(heap)
        order.append(curr)
        seen.add(curr)
        for nxt in rev_deps[curr]:
            in_degree[nxt] -= 1
            if in_degree[nxt] == 0:
                heapq.heappush(heap, nxt)

    if len(order) < n:
        for i in range(n):
            if i not in seen:
                order.append(i)
    return order


async def push_changes(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    device_id: uuid.UUID,
    changes: list[SyncChangeIn],
    workspaces: list[SyncWorkspaceChangeIn] | None = None,
    key: KeyRef | None = None,
) -> SyncPushResponse:
    ws_list = list(workspaces or [])
    ws_results: list[SyncWorkspaceResultOut] = []
    order = _topological_batch_order(changes)
    results_by_idx: dict[int, SyncChangeResultOut] = {}

    async with session.begin():
        # Apply workspaces first so newly created offline pages can reference them in the same push.
        for ws_change in ws_list:
            ws_results.append(
                await apply_workspace_change(
                    session,
                    user_id=user_id,
                    change=ws_change,
                    source="app",
                    device_id=device_id,
                    key=key,
                )
            )

        for idx in order:
            results_by_idx[idx] = await apply_change(
                session,
                user_id=user_id,
                change=changes[idx],
                source="app",
                device_id=device_id,
                key=key,
            )

        max_page_seq = await session.scalar(
            select(func.coalesce(func.max(Page.seq), 0)).where(Page.user_id == user_id)
        )
        max_ws_seq = await session.scalar(
            select(func.coalesce(func.max(Workspace.seq), 0)).where(Workspace.user_id == user_id)
        )
        cursor_val = max(int(max_page_seq or 0), int(max_ws_seq or 0))

    ordered_results = [results_by_idx[i] for i in range(len(changes))]
    return SyncPushResponse(
        results=ordered_results,
        workspace_results=ws_results,
        cursor=cursor_val,
    )


async def pull_pages(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    since: int,
    limit: int,
) -> SyncPullResponse:
    page_rows = list(
        (
            await session.scalars(
                select(Page)
                .where(Page.user_id == user_id, Page.seq > since)
                .order_by(Page.seq.asc())
                .limit(limit + 1)
            )
        ).all()
    )
    if len(page_rows) > limit:
        page_batch = page_rows[:limit]
        cutoff = page_batch[-1].seq
        ws_batch = list(
            (
                await session.scalars(
                    select(Workspace)
                    .where(
                        Workspace.user_id == user_id,
                        Workspace.seq > since,
                        Workspace.seq <= cutoff,
                    )
                    .order_by(Workspace.seq.asc())
                )
            ).all()
        )
        return SyncPullResponse(
            pages=[PageOut.model_validate(p) for p in page_batch],
            workspaces=[WorkspaceOut.model_validate(w) for w in ws_batch],
            cursor=cutoff,
            has_more=True,
        )

    ws_rows = list(
        (
            await session.scalars(
                select(Workspace)
                .where(Workspace.user_id == user_id, Workspace.seq > since)
                .order_by(Workspace.seq.asc())
                .limit(limit + 1)
            )
        ).all()
    )
    if len(ws_rows) > limit:
        ws_batch = ws_rows[:limit]
        cutoff = ws_batch[-1].seq
        page_batch = [p for p in page_rows if p.seq <= cutoff]
        return SyncPullResponse(
            pages=[PageOut.model_validate(p) for p in page_batch],
            workspaces=[WorkspaceOut.model_validate(w) for w in ws_batch],
            cursor=cutoff,
            has_more=True,
        )

    seqs = [since] + [p.seq for p in page_rows] + [w.seq for w in ws_rows]
    return SyncPullResponse(
        pages=[PageOut.model_validate(p) for p in page_rows],
        workspaces=[WorkspaceOut.model_validate(w) for w in ws_rows],
        cursor=max(seqs),
        has_more=False,
    )


async def _has_trashed_or_missing_ancestor(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    parent_id: uuid.UUID,
) -> bool:
    curr_id: uuid.UUID | None = parent_id
    visited: set[uuid.UUID] = set()
    while curr_id is not None:
        if curr_id in visited:
            return True
        visited.add(curr_id)
        row = (
            await session.execute(
                select(Page.parent_id, Page.user_id, Page.deleted_at, Page.purged).where(
                    Page.id == curr_id
                )
            )
        ).first()
        if row is None or row.user_id != user_id or row.purged or row.deleted_at is not None:
            return True
        curr_id = row.parent_id
    return False


async def list_workspaces(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
) -> list[WorkspaceSummaryOut]:
    ws_rows = list(
        (
            await session.scalars(
                select(Workspace)
                .where(Workspace.user_id == user_id, Workspace.purged.is_(False))
                .order_by(
                    Workspace.sort_order.asc(),
                    Workspace.created_at.asc(),
                    Workspace.id.asc(),
                )
            )
        ).all()
    )
    if not ws_rows:
        return []

    count_sql = text(
        """
        WITH RECURSIVE tree AS (
            SELECT id, workspace_id AS root_ws
            FROM pages
            WHERE user_id = :user_id
              AND parent_id IS NULL
              AND purged IS FALSE
              AND deleted_at IS NULL
              AND workspace_id IS NOT NULL
            UNION ALL
            SELECT p.id, t.root_ws
            FROM pages p
            JOIN tree t ON p.parent_id = t.id
            WHERE p.user_id = :user_id
              AND p.purged IS FALSE
              AND p.deleted_at IS NULL
        )
        SELECT root_ws, COUNT(*)::int AS cnt
        FROM tree
        GROUP BY root_ws
        """
    )
    counts = {
        row.root_ws: int(row.cnt)
        for row in (await session.execute(count_sql, {"user_id": user_id})).all()
    }
    return [
        WorkspaceSummaryOut(
            **WorkspaceOut.model_validate(ws).model_dump(), page_count=counts.get(ws.id, 0)
        )
        for ws in ws_rows
    ]


async def list_pages(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    parent_id: uuid.UUID | None,
    include_trash: bool,
    workspace_filter: Literal["all", "open"] | uuid.UUID = "all",
) -> list[PageSummaryOut]:
    if parent_id is not None and not include_trash:
        if await _has_trashed_or_missing_ancestor(
            session, user_id=user_id, parent_id=parent_id
        ):
            return []

    Child = Page.__table__.alias("child_pages")
    child_count_subq = (
        select(func.count(Child.c.id))
        .where(
            Child.c.parent_id == Page.id,
            Child.c.user_id == user_id,
            Child.c.purged.is_(False),
            *(
                [Child.c.deleted_at.is_(None)]
                if not include_trash
                else []
            ),
        )
        .correlate(Page)
        .scalar_subquery()
    )

    conditions = [
        Page.user_id == user_id,
        Page.purged.is_(False),
        Page.parent_id == parent_id if parent_id is not None else Page.parent_id.is_(None),
    ]
    if not include_trash:
        conditions.append(Page.deleted_at.is_(None))
    if parent_id is None and workspace_filter != "all":
        if workspace_filter == "open":
            live_ws = select(Workspace.id).where(
                Workspace.user_id == user_id, Workspace.purged.is_(False)
            )
            conditions.append(
                (Page.workspace_id.is_(None)) | (~Page.workspace_id.in_(live_ws))
            )
        else:
            conditions.append(Page.workspace_id == workspace_filter)

    stmt = (
        select(Page, child_count_subq.label("child_count"))
        .where(*conditions)
        .order_by(Page.sort_order.asc(), Page.created_at.asc(), Page.id.asc())
    )
    rows = (await session.execute(stmt)).all()

    return [
        PageSummaryOut(
            id=page.id,
            parent_id=page.parent_id,
            workspace_id=page.workspace_id,
            title=page.title,
            icon=page.icon,
            cover=page.cover,
            sort_order=page.sort_order,
            is_favorite=page.is_favorite,
            created_at=page.created_at,
            updated_at=page.updated_at,
            deleted_at=page.deleted_at,
            purged=page.purged,
            rev=page.rev,
            seq=page.seq,
            child_count=int(child_count or 0),
        )
        for page, child_count in rows
    ]


async def get_page(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    page_id: uuid.UUID,
) -> PageOut:
    page = await session.scalar(
        select(Page).where(
            Page.id == page_id,
            Page.user_id == user_id,
            Page.purged.is_(False),
        )
    )
    if page is None:
        raise AppError(404, "not_found", "Page not found.")
    return PageOut.model_validate(page)


async def list_revisions(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    page_id: uuid.UUID,
    limit: int = 200,
) -> list[RevisionSummaryOut]:
    """Older versions of a page, newest first. Revisions that changed neither the title nor the text
    (a move, a new icon) are left out."""
    await get_page(session, user_id=user_id, page_id=page_id)
    rows = (
        await session.execute(
            select(
                PageRevision.rev,
                PageRevision.title,
                PageRevision.icon,
                PageRevision.source,
                PageRevision.app_name,
                PageRevision.created_at,
                func.char_length(PageRevision.content).label("chars"),
                func.md5(PageRevision.content).label("digest"),
            )
            .where(
                PageRevision.page_id == page_id,
                PageRevision.user_id == user_id,
                PageRevision.purged.is_(False),
            )
            .order_by(PageRevision.rev)
        )
    ).all()
    out: list[RevisionSummaryOut] = []
    last: tuple[str, str] | None = None
    for r in rows:
        if (r.title, r.digest) == last:
            continue
        last = (r.title, r.digest)
        out.append(
            RevisionSummaryOut(
                rev=r.rev,
                title=r.title,
                icon=r.icon,
                source=r.source,
                app_name=r.app_name,
                created_at=r.created_at,
                chars=r.chars,
            )
        )
    out.reverse()
    return out[:limit]


async def get_revision(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    page_id: uuid.UUID,
    rev: int,
) -> RevisionOut:
    await get_page(session, user_id=user_id, page_id=page_id)
    r = await session.scalar(
        select(PageRevision).where(
            PageRevision.page_id == page_id,
            PageRevision.user_id == user_id,
            PageRevision.rev == rev,
            PageRevision.purged.is_(False),
        )
    )
    if r is None:
        raise AppError(404, "not_found", "That version of the page was not found.")
    return RevisionOut(
        rev=r.rev,
        title=r.title,
        icon=r.icon,
        source=r.source,
        app_name=r.app_name,
        created_at=r.created_at,
        chars=len(r.content),
        content=r.content,
    )
