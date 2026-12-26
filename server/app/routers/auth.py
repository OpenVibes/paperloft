from __future__ import annotations

import uuid

from fastapi import APIRouter, Depends, Response
from sqlalchemy.ext.asyncio import AsyncSession

from app.config import Settings
from app.db import get_session
from app.deps import Identity, get_app_settings, get_current_user, get_person
from app.models import User
from app.schemas import (
    ApiTokenOut,
    AuthResponse,
    CreateTokenRequest,
    CreateTokenResponse,
    LoginRequest,
    LogoutRequest,
    MeResponse,
    NoteTasteIn,
    NoteTasteOut,
    PatchTokenRequest,
    RefreshRequest,
    RegisterRequest,
    TokenListResponse,
    UserOut,
)
from app.services import auth as auth_service
from app.services import taste as taste_service

router = APIRouter(prefix="/api/v1", tags=["auth"])


@router.post("/auth/register", response_model=AuthResponse, status_code=201)
async def register(
    body: RegisterRequest,
    session: AsyncSession = Depends(get_session),
    settings: Settings = Depends(get_app_settings),
) -> AuthResponse:
    return await auth_service.register_user(
        session,
        username=body.username,
        password=body.password,
        device_name=body.device_name,
        settings=settings,
        display_name=body.display_name,
        invite=body.invite,
    )


@router.post("/auth/login", response_model=AuthResponse)
async def login(
    body: LoginRequest,
    session: AsyncSession = Depends(get_session),
    settings: Settings = Depends(get_app_settings),
) -> AuthResponse:
    return await auth_service.login_user(
        session,
        username=body.username,
        password=body.password,
        device_name=body.device_name,
        settings=settings,
    )


@router.post("/auth/refresh", response_model=AuthResponse)
async def refresh(
    body: RefreshRequest,
    session: AsyncSession = Depends(get_session),
    settings: Settings = Depends(get_app_settings),
) -> AuthResponse:
    return await auth_service.refresh_session(
        session,
        refresh_token=body.refresh_token,
        settings=settings,
    )


@router.post("/auth/logout", status_code=204)
async def logout(
    body: LogoutRequest,
    current_user: User = Depends(get_current_user),
    session: AsyncSession = Depends(get_session),
) -> Response:
    await auth_service.logout_session(
        session,
        user_id=current_user.id,
        refresh_token=body.refresh_token,
    )
    return Response(status_code=204)


@router.get("/me", response_model=MeResponse)
async def get_me(current_user: User = Depends(get_current_user)) -> MeResponse:
    return MeResponse(user=UserOut.model_validate(current_user))


@router.get("/me/taste", response_model=NoteTasteOut)
async def get_note_taste(current_user: User = Depends(get_current_user)) -> NoteTasteOut:
    return NoteTasteOut(taste=current_user.note_taste or "", updated_at=current_user.note_taste_updated_at)


@router.put("/me/taste", response_model=NoteTasteOut)
async def put_note_taste(
    body: NoteTasteIn,
    current_user: User = Depends(get_current_user),
    session: AsyncSession = Depends(get_session),
) -> NoteTasteOut:
    taste, at = await taste_service.set_taste(session, user_id=current_user.id, taste=body.taste)
    await session.commit()
    return NoteTasteOut(taste=taste, updated_at=at)


@router.post("/tokens", response_model=CreateTokenResponse, status_code=201)
async def create_token(
    body: CreateTokenRequest,
    current_user: User = Depends(get_current_user),
    session: AsyncSession = Depends(get_session),
) -> CreateTokenResponse:
    return await auth_service.create_api_token(
        session,
        user_id=current_user.id,
        name=body.name,
        app_name=body.app_name,
    )


@router.patch("/tokens/{token_id}", response_model=ApiTokenOut)
async def patch_token(
    token_id: uuid.UUID,
    body: PatchTokenRequest,
    person: Identity = Depends(get_person),
    session: AsyncSession = Depends(get_session),
) -> ApiTokenOut:
    return await auth_service.set_token_app(
        session, user_id=person.user.id, token_id=token_id, app_name=body.app_name
    )


@router.get("/tokens", response_model=TokenListResponse)
async def list_tokens(
    current_user: User = Depends(get_current_user),
    session: AsyncSession = Depends(get_session),
) -> TokenListResponse:
    tokens = await auth_service.list_api_tokens(session, user_id=current_user.id)
    return TokenListResponse(tokens=tokens)


@router.delete("/tokens/{token_id}", status_code=204)
async def delete_token(
    token_id: uuid.UUID,
    current_user: User = Depends(get_current_user),
    session: AsyncSession = Depends(get_session),
) -> Response:
    await auth_service.delete_api_token(
        session,
        user_id=current_user.id,
        token_id=token_id,
    )
    return Response(status_code=204)
