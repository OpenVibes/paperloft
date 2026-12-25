"""Accounts for people: browser sign-in, devices, passwords, and the owner's list (CONTRACT §4.1)."""

from __future__ import annotations

import uuid

from fastapi import APIRouter, Depends, Query, Request, Response
from sqlalchemy.ext.asyncio import AsyncSession

from app.config import Settings
from app.db import get_session
from app.deps import SESSION_COOKIE, Identity, get_app_settings, get_identity, get_owner, get_person
from app.schemas import (
    PASSWORD_MAX,
    PASSWORD_MIN,
    AccountLinkListResponse,
    AccountLinkOut,
    AuthStatusResponse,
    ChangePasswordRequest,
    DeviceListResponse,
    InviteRequest,
    LinkCheckRequest,
    LinkCheckResponse,
    LoginRequest,
    MemberListResponse,
    MemberPatch,
    MeResponse,
    ProfilePatch,
    RegisterRequest,
    ResetPasswordRequest,
    UserOut,
)
from app.services import accounts

router = APIRouter(prefix="/api/v1", tags=["accounts"])


def _set_cookie(request: Request, response: Response, raw: str, settings: Settings) -> None:
    response.set_cookie(
        SESSION_COOKIE,
        raw,
        max_age=settings.web_session_ttl_days * 86400,
        httponly=True,
        samesite="strict",
        secure=request.url.scheme == "https",
        path="/",
    )


@router.get("/auth/status", response_model=AuthStatusResponse)
async def auth_status(
    session: AsyncSession = Depends(get_session),
    settings: Settings = Depends(get_app_settings),
) -> AuthStatusResponse:
    return AuthStatusResponse(
        registration=await accounts.registration_mode(session, settings),
        password_min=PASSWORD_MIN,
        password_max=PASSWORD_MAX,
        version=settings.app_version,
    )


@router.post("/auth/links/check", response_model=LinkCheckResponse)
async def check_link(
    body: LinkCheckRequest, session: AsyncSession = Depends(get_session)
) -> LinkCheckResponse:
    # The code travels in the body, never in a URL, so it stays out of the access log.
    username = await accounts.check_link(session, body.code, body.kind)
    return LinkCheckResponse(kind=body.kind, username=username)


@router.post("/web/login", response_model=MeResponse)
async def web_login(
    body: LoginRequest,
    request: Request,
    response: Response,
    session: AsyncSession = Depends(get_session),
    settings: Settings = Depends(get_app_settings),
) -> MeResponse:
    user, raw = await accounts.web_login(
        session,
        username=body.username,
        password=body.password,
        device_name=body.device_name,
        settings=settings,
    )
    _set_cookie(request, response, raw, settings)
    return MeResponse(user=UserOut.model_validate(user))


@router.post("/web/register", response_model=MeResponse, status_code=201)
async def web_register(
    body: RegisterRequest,
    request: Request,
    response: Response,
    session: AsyncSession = Depends(get_session),
    settings: Settings = Depends(get_app_settings),
) -> MeResponse:
    user, raw = await accounts.web_register(
        session,
        username=body.username,
        password=body.password,
        display_name=body.display_name,
        invite=body.invite,
        device_name=body.device_name,
        settings=settings,
    )
    _set_cookie(request, response, raw, settings)
    return MeResponse(user=UserOut.model_validate(user))


@router.post("/web/reset", response_model=MeResponse)
async def web_reset(
    body: ResetPasswordRequest,
    request: Request,
    response: Response,
    session: AsyncSession = Depends(get_session),
    settings: Settings = Depends(get_app_settings),
) -> MeResponse:
    user, raw = await accounts.reset_password(
        session,
        code=body.code,
        password=body.password,
        device_name=body.device_name,
        settings=settings,
    )
    _set_cookie(request, response, raw, settings)
    return MeResponse(user=UserOut.model_validate(user))


@router.post("/web/logout", status_code=204)
async def web_logout(request: Request, session: AsyncSession = Depends(get_session)) -> Response:
    raw = request.cookies.get(SESSION_COOKIE)
    if raw:
        await accounts.end_web_session(session, raw)
    response = Response(status_code=204)
    response.delete_cookie(SESSION_COOKIE, path="/")
    return response


@router.get("/web/me", response_model=MeResponse)
async def web_me(
    request: Request,
    response: Response,
    identity: Identity = Depends(get_identity),
    settings: Settings = Depends(get_app_settings),
) -> MeResponse:
    """Who this browser is signed in as. Renews the cookie, so a browser in use stays signed in."""
    if identity.kind == "web":
        _set_cookie(request, response, request.cookies[SESSION_COOKIE], settings)
    return MeResponse(user=UserOut.model_validate(identity.user))


@router.patch("/me", response_model=MeResponse)
async def patch_me(
    body: ProfilePatch,
    identity: Identity = Depends(get_person),
    session: AsyncSession = Depends(get_session),
) -> MeResponse:
    user = await accounts.rename(session, identity.user.id, body.display_name)
    return MeResponse(user=UserOut.model_validate(user))


@router.post("/me/password", status_code=204)
async def change_password(
    body: ChangePasswordRequest,
    identity: Identity = Depends(get_person),
    session: AsyncSession = Depends(get_session),
) -> Response:
    await accounts.change_password(
        session, identity, current=body.current_password, new=body.new_password
    )
    return Response(status_code=204)


@router.get("/me/devices", response_model=DeviceListResponse)
async def list_devices(
    identity: Identity = Depends(get_person), session: AsyncSession = Depends(get_session)
) -> DeviceListResponse:
    return DeviceListResponse(devices=await accounts.list_devices(session, identity))


@router.delete("/me/devices/{device_id}", status_code=204)
async def sign_out_device(
    device_id: uuid.UUID,
    identity: Identity = Depends(get_person),
    session: AsyncSession = Depends(get_session),
) -> Response:
    await accounts.sign_out_device(session, identity, device_id)
    return Response(status_code=204)


@router.delete("/me/devices", status_code=204)
async def sign_out_others(
    include_tokens: bool = Query(default=False),
    identity: Identity = Depends(get_person),
    session: AsyncSession = Depends(get_session),
) -> Response:
    await accounts.sign_out_others(session, identity, include_tokens=include_tokens)
    return Response(status_code=204)


@router.get("/people", response_model=MemberListResponse)
async def list_people(
    _owner: Identity = Depends(get_owner), session: AsyncSession = Depends(get_session)
) -> MemberListResponse:
    return MemberListResponse(people=await accounts.list_members(session))


@router.patch("/people/{user_id}", status_code=204)
async def patch_person(
    user_id: uuid.UUID,
    body: MemberPatch,
    _owner: Identity = Depends(get_owner),
    session: AsyncSession = Depends(get_session),
) -> Response:
    await accounts.set_disabled(session, user_id, body.disabled)
    return Response(status_code=204)


@router.post("/people/{user_id}/reset-link", response_model=AccountLinkOut, status_code=201)
async def create_reset_link(
    user_id: uuid.UUID,
    owner: Identity = Depends(get_owner),
    session: AsyncSession = Depends(get_session),
    settings: Settings = Depends(get_app_settings),
) -> AccountLinkOut:
    return await accounts.create_link(
        session, owner, kind="reset", user_id=user_id, settings=settings
    )


@router.get("/invites", response_model=AccountLinkListResponse)
async def list_links(
    _owner: Identity = Depends(get_owner), session: AsyncSession = Depends(get_session)
) -> AccountLinkListResponse:
    return AccountLinkListResponse(links=await accounts.list_links(session))


@router.post("/invites", response_model=AccountLinkOut, status_code=201)
async def create_invite(
    body: InviteRequest,
    owner: Identity = Depends(get_owner),
    session: AsyncSession = Depends(get_session),
    settings: Settings = Depends(get_app_settings),
) -> AccountLinkOut:
    return await accounts.create_link(session, owner, kind="invite", note=body.note, settings=settings)


@router.delete("/invites/{link_id}", status_code=204)
async def delete_link(
    link_id: uuid.UUID,
    _owner: Identity = Depends(get_owner),
    session: AsyncSession = Depends(get_session),
) -> Response:
    await accounts.delete_link(session, link_id)
    return Response(status_code=204)
