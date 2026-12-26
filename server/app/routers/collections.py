from __future__ import annotations

import uuid

from fastapi import APIRouter, Depends, Query
from sqlalchemy.ext.asyncio import AsyncSession

from app.db import get_session
from app.deps import Identity, get_current_user, get_person
from app.errors import AppError
from app.models import User
from app.schemas import (
    MadeByResponse,
    MovePagesRequest,
    MovePagesResponse,
    SuggestionsResponse,
    UndoMoveRequest,
    UndoMoveResponse,
)
from app.services import collections as collections_service

router = APIRouter(prefix="/api/v1", tags=["collections"])


@router.get("/pages-made-by", response_model=MadeByResponse)
async def get_made_by(
    workspace_id: str = Query(description="A workspace's id, or 'personal'."),
    current_user: User = Depends(get_current_user),
    session: AsyncSession = Depends(get_session),
) -> MadeByResponse:
    try:
        home = None if workspace_id == "personal" else uuid.UUID(workspace_id)
    except ValueError as exc:
        raise AppError(
            422, "invalid_request", "workspace_id must be 'personal' or a valid UUID."
        ) from exc
    return MadeByResponse(
        made_by=await collections_service.made_by(
            session, user_id=current_user.id, workspace_id=home
        )
    )


@router.get("/collections/suggestions", response_model=SuggestionsResponse)
async def get_suggestions(
    person: Identity = Depends(get_person),
    session: AsyncSession = Depends(get_session),
) -> SuggestionsResponse:
    return SuggestionsResponse(
        groups=await collections_service.suggestions(session, user_id=person.user.id)
    )


@router.post("/collections/suggestions/move", response_model=MovePagesResponse)
async def move_suggested(
    body: MovePagesRequest,
    person: Identity = Depends(get_person),
    session: AsyncSession = Depends(get_session),
) -> MovePagesResponse:
    return await collections_service.move_pages(
        session,
        user_id=person.user.id,
        page_ids=body.page_ids,
        app_name=body.app_name,
        collection=body.collection,
    )


@router.post("/collections/suggestions/undo", response_model=UndoMoveResponse)
async def undo_suggested(
    body: UndoMoveRequest,
    person: Identity = Depends(get_person),
    session: AsyncSession = Depends(get_session),
) -> UndoMoveResponse:
    return await collections_service.undo_move(
        session,
        user_id=person.user.id,
        workspace_id=body.workspace_id,
        created=body.created,
        moved=body.moved,
    )
