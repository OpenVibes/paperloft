"""Collections: which workspace a new page goes into, who made a page, and tidying up Personal.

A collection is a workspace of kind `app`. The rule for new pages is `place_new_page`; everything
that makes a top-level page for an agent goes through it.
"""
from __future__ import annotations

import uuid
from dataclasses import dataclass

from sqlalchemy import func, select, text
from sqlalchemy.ext.asyncio import AsyncSession

from app.errors import AppError
from app.models import ApiToken, Page, PageRevision, Workspace
from app.schemas import (
    KeyRef,
    MadeByOut,
    MovePagesResponse,
    PageSpotOut,
    SuggestedPageOut,
    SuggestionGroupOut,
    SyncChangeIn,
    SyncWorkspaceChangeIn,
    UndoMoveResponse,
    WorkspaceOut,
    now_utc_ms,
)
from app.services import pages as pages_service
from app.services.pages import PageSource


def _said(value: str | None) -> bool:
    return value is not None and value.strip() != ""


async def find_workspace(
    session: AsyncSession, *, user_id: uuid.UUID, ref: str
) -> Workspace | None:
    """A live workspace or collection by id or name; None is Personal ('personal', 'open', 'none', '').

    Case doesn't matter. A collection that was renamed is still found by its app's name."""
    wanted = ref.strip()
    if wanted == "" or wanted.lower() in ("open", "none"):
        return None
    live = select(Workspace).where(Workspace.user_id == user_id, Workspace.purged.is_(False))
    try:
        found = await session.scalar(live.where(Workspace.id == uuid.UUID(wanted)))
        if found is None:
            raise AppError(404, "not_found", f"Workspace '{wanted}' not found.")
        return found
    except ValueError:
        pass
    named = list(
        (await session.scalars(live.where(func.lower(Workspace.name) == wanted.lower()))).all()
    )
    if len(named) == 1:
        return named[0]
    if len(named) > 1:
        ids = ", ".join(f"`{w.id}`" for w in named)
        raise AppError(
            409,
            "conflict",
            f"Multiple workspaces named '{wanted}'; pass its UUID instead ({ids}).",
        )
    renamed = await session.scalar(live.where(*pages_service.same_app(wanted)))
    if renamed is not None:
        return renamed
    # "Personal" is what the apps call pages in no workspace. A real workspace of that name wins.
    if wanted.lower() == "personal":
        return None
    raise AppError(404, "not_found", f"Workspace '{wanted}' not found.")


async def find_or_make(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    ref: str,
    source: PageSource,
    key: KeyRef | None = None,
) -> Workspace | None:
    """What `collection` means: the workspace with this id or name, made when no such name exists.
    The name of the key's own app always means that app's collection. None is Personal."""
    await pages_service.lock_user(session, user_id)
    if means_own_app(ref, key):
        assert key and key.app_name
        return await pages_service.app_collection(
            session, user_id=user_id, app_name=key.app_name, source=source, key=key
        )
    try:
        return await find_workspace(session, user_id=user_id, ref=ref)
    except AppError as exc:
        if exc.code != "not_found" or _is_uuid(ref):
            raise
    now = now_utc_ms()
    made = await pages_service.apply_workspace_change(
        session,
        user_id=user_id,
        change=SyncWorkspaceChangeIn(
            id=uuid.uuid4(),
            base_rev=0,
            name=ref,
            sort_order=await pages_service.next_workspace_order(session, user_id),
            created_at=now,
            updated_at=now,
        ),
        source=source,
        key=key,
    )
    if made.workspace is None:
        raise AppError(422, "invalid_request", made.error or "The workspace could not be made.")
    return await session.get(Workspace, made.id)


def means_own_app(name: str, key: KeyRef | None) -> bool:
    return bool(key and key.app_name and " ".join(name.split()).lower() == key.app_name.lower())


def _is_uuid(ref: str) -> bool:
    try:
        uuid.UUID(ref.strip())
        return True
    except ValueError:
        return False


@dataclass(frozen=True)
class Place:
    workspace_id: uuid.UUID | None
    # Set when the page goes to the top level of a workspace or collection.
    workspace: Workspace | None = None


async def place_new_page(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    parent_id: uuid.UUID | None,
    workspace_id: str | None = None,
    collection: str | None = None,
    source: PageSource,
    key: KeyRef | None = None,
) -> Place:
    """Where a new page goes: its parent, the workspace or collection that was named, the collection
    of the key's app, Personal. Call it inside the transaction that writes the page."""
    if _said(workspace_id) and _said(collection):
        raise AppError(
            422,
            "invalid_request",
            "Give either `collection` or `workspace_id`, not both: they name the same thing.",
        )
    await pages_service.lock_user(session, user_id)
    if parent_id is not None:
        return Place(
            await pages_service.resolve_effective_workspace(
                session, user_id=user_id, parent_id=parent_id, candidate_workspace_id=None
            )
        )
    home: Workspace | None = None
    if _said(collection):
        home = await find_or_make(session, user_id=user_id, ref=collection or "", source=source, key=key)
    elif workspace_id is not None:
        home = await find_workspace(session, user_id=user_id, ref=workspace_id)
    elif key and key.app_name:
        home = await pages_service.app_collection(
            session, user_id=user_id, app_name=key.app_name, source=source, key=key
        )
    return Place(home.id if home else None, home)


# --- who made a page ---------------------------------------------------------------------------


async def made_by(
    session: AsyncSession, *, user_id: uuid.UUID, workspace_id: uuid.UUID | None
) -> dict[uuid.UUID, MadeByOut]:
    """Who wrote the first version of each top-level page in a workspace (None = Personal)."""
    pages = [
        Page.user_id == user_id,
        Page.purged.is_(False),
        Page.parent_id.is_(None),
        Page.workspace_id.is_not_distinct_from(workspace_id),
    ]
    first = (
        select(PageRevision.page_id, PageRevision.source, PageRevision.app_name, PageRevision.token_id)
        .join(Page, Page.id == PageRevision.page_id)
        .where(*pages)
        .distinct(PageRevision.page_id)
        .order_by(PageRevision.page_id, PageRevision.rev)
        .subquery()
    )
    rows = await session.execute(
        select(first.c.page_id, first.c.source, first.c.app_name, first.c.token_id, ApiToken.name)
        .select_from(first)
        .outerjoin(ApiToken, (ApiToken.id == first.c.token_id) & (ApiToken.user_id == user_id))
    )
    return {
        r.page_id: MadeByOut(
            source=r.source,
            app_name=r.app_name,
            # The key was revoked since: still say that it was a key, and that its name is gone.
            key_name=r.name if r.name is not None else ("a revoked key" if r.token_id else None),
        )
        for r in rows
    }


# --- tidying up Personal, only when asked --------------------------------------------------------

UNKNOWN_NOTE = (
    "Written by an agent before Paperloft kept track of keys, so it can't know which app they are from."
)


async def suggestions(session: AsyncSession, *, user_id: uuid.UUID) -> list[SuggestionGroupOut]:
    """Top-level pages in Personal that an agent made, by what the page history really knows."""
    makers = {
        pid: m
        for pid, m in (await made_by(session, user_id=user_id, workspace_id=None)).items()
        if m.source != "app" or m.key_name is not None
    }
    if not makers:
        return []
    pages = (
        await session.scalars(
            select(Page)
            .where(Page.id.in_(makers), Page.deleted_at.is_(None))
            .order_by(Page.sort_order, Page.created_at, Page.id)
        )
    ).all()
    below = await _count_below(session, user_id=user_id)
    groups: dict[tuple[str, str], SuggestionGroupOut] = {}
    for p in pages:
        m = makers[p.id]
        if m.app_name:
            at = ("app", m.app_name.lower())
            note = f"Made with a key for {m.app_name}."
        elif m.key_name:
            at = ("key", m.key_name)
            note = f"Made with the key “{m.key_name}”, which wasn't for a named app at the time."
        else:
            at = ("unknown", "")
            note = UNKNOWN_NOTE
        group = groups.setdefault(
            at,
            SuggestionGroupOut(
                basis=at[0], app_name=m.app_name, key_name=m.key_name, note=note, pages=[]
            ),
        )
        group.pages.append(
            SuggestedPageOut(
                id=p.id,
                title=p.title,
                icon=p.icon,
                updated_at=p.updated_at,
                sub_pages=below.get(p.id, 0),
            )
        )
    rank = {"app": 0, "key": 1, "unknown": 2}
    return [groups[at] for at in sorted(groups, key=lambda at: (rank[at[0]], at[1]))]


async def _count_below(session: AsyncSession, *, user_id: uuid.UUID) -> dict[uuid.UUID, int]:
    """Live pages under each top-level page in Personal."""
    rows = await session.execute(
        text(
            """
            WITH RECURSIVE tree AS (
                SELECT id, id AS root FROM pages
                WHERE user_id = :user_id AND parent_id IS NULL AND workspace_id IS NULL
                  AND purged IS FALSE AND deleted_at IS NULL
                UNION ALL
                SELECT p.id, t.root FROM pages p JOIN tree t ON p.parent_id = t.id
                WHERE p.user_id = :user_id AND p.purged IS FALSE AND p.deleted_at IS NULL
            )
            SELECT root, count(*) - 1 AS below FROM tree GROUP BY root
            """
        ),
        {"user_id": user_id},
    )
    return {r.root: int(r.below) for r in rows}


async def _put_in(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    page: Page,
    workspace_id: uuid.UUID | None,
    sort_order: float,
) -> None:
    """Moves one page and changes nothing else; its sub-pages follow it. Moving isn't editing, so
    `updated_at` stays."""
    result = await pages_service.apply_change(
        session,
        user_id=user_id,
        change=SyncChangeIn(
            id=page.id,
            base_rev=page.rev,
            parent_id=None,
            workspace_id=workspace_id,
            title=page.title,
            icon=page.icon,
            cover=page.cover,
            content=page.content,
            sort_order=sort_order,
            is_favorite=page.is_favorite,
            created_at=page.created_at,
            updated_at=page.updated_at,
            deleted_at=page.deleted_at,
        ),
        source="app",
    )
    if result.status != "applied":
        raise AppError(409, "conflict", "The pages could not be moved. Nothing was changed.")


async def move_pages(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    page_ids: list[uuid.UUID],
    app_name: str | None,
    collection: str | None,
) -> MovePagesResponse:
    """Moves exactly these pages out of Personal, all of them or none."""
    if _said(app_name) == _said(collection):
        raise AppError(422, "invalid_request", "Give either `app_name` or `collection`.")
    wanted = list(dict.fromkeys(page_ids))
    async with session.begin():
        await pages_service.lock_user(session, user_id)
        found = (
            await session.scalars(
                select(Page).where(
                    Page.id.in_(wanted),
                    Page.user_id == user_id,
                    Page.parent_id.is_(None),
                    Page.workspace_id.is_(None),
                    Page.deleted_at.is_(None),
                    Page.purged.is_(False),
                )
            )
        ).all()
        if len(found) != len(wanted):
            raise AppError(
                409,
                "conflict",
                f"{len(wanted) - len(found)} of these pages are not at the top of Personal any more. "
                "Nothing was moved.",
            )
        before = set(
            (await session.scalars(select(Workspace.id).where(Workspace.user_id == user_id))).all()
        )
        if app_name:
            home: Workspace | None = await pages_service.app_collection(
                session, user_id=user_id, app_name=app_name, source="app"
            )
        else:
            home = await find_or_make(session, user_id=user_id, ref=collection or "", source="app")
        if home is None:
            raise AppError(422, "invalid_request", "These pages are in Personal already.")
        order = await pages_service.next_page_order(
            session, user_id=user_id, parent_id=None, workspace_id=home.id
        )
        moved: list[PageSpotOut] = []
        for page in sorted(found, key=lambda p: (p.sort_order, p.created_at, p.id)):
            moved.append(PageSpotOut(id=page.id, sort_order=page.sort_order))
            await _put_in(
                session, user_id=user_id, page=page, workspace_id=home.id, sort_order=order
            )
            order += 1024.0
        return MovePagesResponse(
            workspace=WorkspaceOut.model_validate(home), created=home.id not in before, moved=moved
        )


async def undo_move(
    session: AsyncSession,
    *,
    user_id: uuid.UUID,
    workspace_id: uuid.UUID,
    created: bool,
    moved: list[PageSpotOut],
) -> UndoMoveResponse:
    """Puts pages of one move back where they were in Personal. A page that went somewhere else since
    stays there. A workspace the move made goes too, if nothing is left in it."""
    spots = {m.id: m.sort_order for m in moved}
    async with session.begin():
        await pages_service.lock_user(session, user_id)
        found = (
            await session.scalars(
                select(Page).where(
                    Page.id.in_(spots),
                    Page.user_id == user_id,
                    Page.parent_id.is_(None),
                    Page.workspace_id == workspace_id,
                    Page.purged.is_(False),
                )
            )
        ).all()
        for page in found:
            await _put_in(
                session,
                user_id=user_id,
                page=page,
                workspace_id=None,
                sort_order=spots[page.id],
            )
        home = await session.get(Workspace, workspace_id)
        if created and home is not None and home.user_id == user_id and not home.purged:
            inside = await session.scalar(
                select(func.count())
                .select_from(Page)
                .where(
                    Page.user_id == user_id,
                    Page.purged.is_(False),
                    Page.workspace_id == workspace_id,
                )
            )
            if not inside:
                now = now_utc_ms()
                await pages_service.apply_workspace_change(
                    session,
                    user_id=user_id,
                    change=SyncWorkspaceChangeIn(
                        id=home.id,
                        base_rev=home.rev,
                        name="",
                        sort_order=home.sort_order,
                        created_at=home.created_at,
                        updated_at=now,
                        purged=True,
                    ),
                    source="app",
                )
        return UndoMoveResponse(returned=len(found), left=len(spots) - len(found))
