from __future__ import annotations

import uuid
from dataclasses import dataclass
from datetime import timedelta
from typing import Literal

from fastapi import Depends, Request
from sqlalchemy import exists, select, update
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

from app.config import Settings, get_settings
from app.errors import AppError
from app.models import ApiToken, RefreshToken, User, WebSession
from app.schemas import KeyRef, now_utc_ms
from app.services.auth import decode_access_claims, hash_token

SESSION_COOKIE = "paperloft_session"
# Cookies are shared by every port of a host, so a browser's writes must also carry this header, which
# a page from another app cannot add without the server allowing it.
CSRF_HEADER = "X-Paperloft"
_TOUCH_AFTER = timedelta(minutes=5)


@dataclass(frozen=True)
class Identity:
    """Who is calling, and through what: a browser, a signed-in app (device) or an AI token."""

    user: User
    kind: Literal["web", "app", "token"]
    id: uuid.UUID | None
    app_name: str | None = None

    @property
    def key(self) -> KeyRef | None:
        """The API key behind this call, for the page history and for where new pages go."""
        return KeyRef(self.id, self.app_name) if self.kind == "token" and self.id else None


def get_app_settings(request: Request) -> Settings:
    settings = getattr(request.app.state, "settings", None)
    if settings is not None:
        return settings
    return get_settings()


def _check_enabled(user: User) -> None:
    if user.disabled_at is not None:
        raise AppError(401, "unauthorized", "This account has been turned off by the server's owner.")


async def identify_bearer(
    auth_header: str | None,
    *,
    session_factory: async_sessionmaker[AsyncSession],
    settings: Settings,
) -> Identity:
    if not auth_header:
        raise AppError(401, "unauthorized", "Missing authentication token.")

    parts = auth_header.split(None, 1)
    if len(parts) != 2 or parts[0].lower() != "bearer":
        raise AppError(401, "unauthorized", "Invalid Authorization header.")

    token = parts[1].strip()
    if not token:
        raise AppError(401, "unauthorized", "Missing authentication token.")

    if token.startswith("nsk_"):
        token_hash = hash_token(token)
        async with session_factory() as auth_session:
            async with auth_session.begin():
                row = (
                    await auth_session.execute(
                        select(ApiToken.id, ApiToken.app_name, User)
                        .join(User, User.id == ApiToken.user_id)
                        .where(ApiToken.token_hash == token_hash)
                    )
                ).first()
                if row is None:
                    raise AppError(401, "unauthorized", "Invalid API token.")
                token_id, app_name, user = row
                _check_enabled(user)
                await auth_session.execute(
                    update(ApiToken)
                    .where(ApiToken.id == token_id)
                    .values(last_used_at=now_utc_ms())
                )
        return Identity(user, "token", token_id, app_name)

    user_id, device_id = decode_access_claims(token, settings)
    async with session_factory() as auth_session:
        user = await auth_session.scalar(select(User).where(User.id == user_id))
        if user is None:
            raise AppError(401, "unauthorized", "Invalid authentication token.")
        _check_enabled(user)
        if device_id is not None:
            alive = await auth_session.scalar(
                select(
                    exists().where(
                        RefreshToken.family_id == device_id, RefreshToken.revoked_at.is_(None)
                    )
                )
            )
            if not alive:
                raise AppError(401, "unauthorized", "This device has been signed out.")
    return Identity(user, "app", device_id)


async def _identify_cookie(request: Request, raw: str, settings: Settings) -> Identity:
    if request.method not in ("GET", "HEAD", "OPTIONS") and request.headers.get(CSRF_HEADER) is None:
        raise AppError(403, "forbidden", f"Browser requests need the {CSRF_HEADER} header.")
    now = now_utc_ms()
    factory: async_sessionmaker[AsyncSession] = request.app.state.session_factory
    async with factory() as session:
        async with session.begin():
            row = (
                await session.execute(
                    select(WebSession, User)
                    .join(User, User.id == WebSession.user_id)
                    .where(WebSession.token_hash == hash_token(raw), WebSession.expires_at > now)
                )
            ).first()
            if row is None:
                raise AppError(401, "unauthorized", "Please sign in again.")
            web, user = row
            _check_enabled(user)
            web_id = web.id
            if now - web.last_used_at > _TOUCH_AFTER:
                await session.execute(
                    update(WebSession)
                    .where(WebSession.id == web_id)
                    .values(
                        last_used_at=now,
                        expires_at=now + timedelta(days=settings.web_session_ttl_days),
                    )
                )
    return Identity(user, "web", web_id)


async def get_identity(
    request: Request,
    settings: Settings = Depends(get_app_settings),
) -> Identity:
    header = request.headers.get("Authorization")
    cookie = request.cookies.get(SESSION_COOKIE)
    if header is None and cookie:
        identity = await _identify_cookie(request, cookie, settings)
    else:
        identity = await identify_bearer(
            header, session_factory=request.app.state.session_factory, settings=settings
        )
    request.state.user_id = str(identity.user.id)
    return identity


async def get_current_user(identity: Identity = Depends(get_identity)) -> User:
    return identity.user


async def get_person(identity: Identity = Depends(get_identity)) -> Identity:
    """Account settings are for the person who signed in, not for an AI token."""
    if identity.kind == "token":
        raise AppError(403, "forbidden", "AI tokens cannot change the account.")
    return identity


async def get_owner(identity: Identity = Depends(get_person)) -> Identity:
    if not identity.user.is_owner:
        raise AppError(403, "forbidden", "Only the server's owner can do this.")
    return identity
