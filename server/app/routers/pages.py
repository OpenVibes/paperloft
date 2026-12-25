from __future__ import annotations

import uuid
from typing import Literal

from fastapi import APIRouter, Depends, Query
from sqlalchemy.ext.asyncio import AsyncSession

from app.db import get_session
from app.deps import get_current_user
from app.errors import AppError
from app.models import User
from app.schemas import (
    PageDetailResponse,
    PageListResponse,
    RevisionDetailResponse,
    RevisionListResponse,
    WorkspaceListResponse,
)
from app.services import pages as pages_service

router = APIRouter(prefix="/api/v1", tags=["pages"])


def _parse_parent_id(parent_id: str | None) -> uuid.UUID | None:
    if parent_id is None or parent_id == "" or parent_id == "root":
        return None
    try:
        return uuid.UUID(parent_id)
    except ValueError as exc:
        raise AppError(
            422,
            "invalid_request",
            "parent_id must be 'root' or a valid UUID.",
        ) from exc


def _parse_workspace_filter(workspace_id: str | None) -> Literal["all", "open"] | uuid.UUID:
    if workspace_id is None or workspace_id == "":
        return "all"
    if workspace_id.lower() in ("personal", "open", "none"):
        return "open"
    try:
        return uuid.UUID(workspace_id)
    except ValueError as exc:
        raise AppError(
            422,
            "invalid_request",
            "workspace_id must be 'personal' or a valid UUID.",
        ) from exc


@router.get("/workspaces", response_model=WorkspaceListResponse)
async def list_workspaces(
    current_user: User = Depends(get_current_user),
    session: AsyncSession = Depends(get_session),
) -> WorkspaceListResponse:
    workspaces = await pages_service.list_workspaces(session, user_id=current_user.id)
    return WorkspaceListResponse(workspaces=workspaces)


@router.get("/pages", response_model=PageListResponse)
async def list_pages(
    parent_id: str | None = Query(default=None),
    workspace_id: str | None = Query(default=None),
    include_trash: bool = Query(default=False),
    current_user: User = Depends(get_current_user),
    session: AsyncSession = Depends(get_session),
) -> PageListResponse:
    parsed_parent = _parse_parent_id(parent_id)
    ws_filter = _parse_workspace_filter(workspace_id)
    pages = await pages_service.list_pages(
        session,
        user_id=current_user.id,
        parent_id=parsed_parent,
        include_trash=include_trash,
        workspace_filter=ws_filter,
    )
    return PageListResponse(pages=pages)


@router.get("/pages/{page_id}", response_model=PageDetailResponse)
async def get_page(
    page_id: uuid.UUID,
    current_user: User = Depends(get_current_user),
    session: AsyncSession = Depends(get_session),
) -> PageDetailResponse:
    page = await pages_service.get_page(
        session,
        user_id=current_user.id,
        page_id=page_id,
    )
    return PageDetailResponse(page=page)


@router.get("/pages/{page_id}/revisions", response_model=RevisionListResponse)
async def list_revisions(
    page_id: uuid.UUID,
    limit: int = Query(default=200, ge=1, le=1000),
    current_user: User = Depends(get_current_user),
    session: AsyncSession = Depends(get_session),
) -> RevisionListResponse:
    revisions = await pages_service.list_revisions(
        session, user_id=current_user.id, page_id=page_id, limit=limit
    )
    return RevisionListResponse(revisions=revisions)


@router.get("/pages/{page_id}/revisions/{rev}", response_model=RevisionDetailResponse)
async def get_revision(
    page_id: uuid.UUID,
    rev: int,
    current_user: User = Depends(get_current_user),
    session: AsyncSession = Depends(get_session),
) -> RevisionDetailResponse:
    revision = await pages_service.get_revision(
        session, user_id=current_user.id, page_id=page_id, rev=rev
    )
    return RevisionDetailResponse(revision=revision)
