"""Browser sessions, devices, passwords, and the owner's invite and reset links."""

from __future__ import annotations

import secrets
import uuid
from datetime import datetime, timedelta

from sqlalchemy import delete, func, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.config import Settings
from app.deps import Identity
from app.errors import AppError
from app.models import AccountLink, ApiToken, LoginRateLimit, Page, RefreshToken, User, WebSession
from app.schemas import AccountLinkOut, DeviceOut, MemberOut, now_utc_ms
from app.services import auth as auth_service


async def start_web_session(
    session: AsyncSession, *, user: User, device_name: str, settings: Settings, now: datetime
) -> str:
    raw = f"nss_{secrets.token_urlsafe(32)}"
    await session.execute(
        delete(WebSession).where(WebSession.user_id == user.id, WebSession.expires_at <= now)
    )
    session.add(
        WebSession(
            id=uuid.uuid4(),
            user_id=user.id,
            token_hash=auth_service.hash_token(raw),
            device_name=device_name,
            created_at=now,
            last_used_at=now,
            expires_at=now + timedelta(days=settings.web_session_ttl_days),
        )
    )
    await session.flush()
    return raw


async def end_web_session(session: AsyncSession, raw: str) -> None:
    async with session.begin():
        await session.execute(
            delete(WebSession).where(WebSession.token_hash == auth_service.hash_token(raw))
        )


async def web_login(
    session: AsyncSession, *, username: str, password: str, device_name: str, settings: Settings
) -> tuple[User, str]:
    now = now_utc_ms()
    async with session.begin():
        user = await auth_service.check_credentials(
            session, username=username, password=password, now=now
        )
        raw = await start_web_session(
            session, user=user, device_name=device_name, settings=settings, now=now
        )
        return user, raw


async def web_register(
    session: AsyncSession,
    *,
    username: str,
    password: str,
    display_name: str | None,
    invite: str | None,
    device_name: str,
    settings: Settings,
) -> tuple[User, str]:
    now = now_utc_ms()
    async with session.begin():
        user = await auth_service.create_account(
            session,
            username=username,
            password=password,
            settings=settings,
            display_name=display_name,
            invite=invite,
            now=now,
        )
        raw = await start_web_session(
            session, user=user, device_name=device_name, settings=settings, now=now
        )
        return user, raw


async def registration_mode(session: AsyncSession, settings: Settings) -> str:
    if not await session.scalar(select(func.count()).select_from(User)):
        return "first"
    return "open" if settings.allow_registration else "invite"


# --- devices ---------------------------------------------------------------------------------


async def list_devices(session: AsyncSession, identity: Identity) -> list[DeviceOut]:
    now = now_utc_ms()
    user_id = identity.user.id
    out = [
        DeviceOut(
            id=w.id,
            kind="web",
            name=w.device_name,
            created_at=w.created_at,
            last_used_at=w.last_used_at,
            current=identity.kind == "web" and identity.id == w.id,
        )
        for w in await session.scalars(
            select(WebSession).where(WebSession.user_id == user_id, WebSession.expires_at > now)
        )
    ]
    first_seen = (
        select(RefreshToken.family_id, func.min(RefreshToken.created_at).label("first"))
        .where(RefreshToken.user_id == user_id)
        .group_by(RefreshToken.family_id)
        .subquery()
    )
    rows = await session.execute(
        select(RefreshToken, first_seen.c.first)
        .join(first_seen, first_seen.c.family_id == RefreshToken.family_id)
        .where(
            RefreshToken.user_id == user_id,
            RefreshToken.revoked_at.is_(None),
            RefreshToken.expires_at > now,
        )
    )
    out += [
        DeviceOut(
            id=r.family_id,
            kind="app",
            name=r.device_name,
            created_at=first,
            last_used_at=r.created_at,
            current=identity.kind == "app" and identity.id == r.family_id,
        )
        for r, first in rows
    ]
    return sorted(out, key=lambda d: (not d.current, -d.last_used_at.timestamp()))


async def sign_out_device(session: AsyncSession, identity: Identity, device_id: uuid.UUID) -> None:
    now = now_utc_ms()
    user_id = identity.user.id
    async with session.begin():
        web = await session.execute(
            delete(WebSession).where(WebSession.id == device_id, WebSession.user_id == user_id)
        )
        app = await session.execute(
            update(RefreshToken)
            .where(
                RefreshToken.family_id == device_id,
                RefreshToken.user_id == user_id,
                RefreshToken.revoked_at.is_(None),
            )
            .values(revoked_at=now)
        )
        if web.rowcount + app.rowcount == 0:
            raise AppError(404, "not_found", "That device is not signed in.")


async def _sign_out_all(
    session: AsyncSession, user_id: uuid.UUID, now: datetime, keep: uuid.UUID | None
) -> None:
    web = delete(WebSession).where(WebSession.user_id == user_id)
    app = update(RefreshToken).where(
        RefreshToken.user_id == user_id, RefreshToken.revoked_at.is_(None)
    )
    if keep is not None:
        web = web.where(WebSession.id != keep)
        app = app.where(RefreshToken.family_id != keep)
    await session.execute(web)
    await session.execute(app.values(revoked_at=now))


async def sign_out_others(session: AsyncSession, identity: Identity, *, include_tokens: bool) -> None:
    async with session.begin():
        await _sign_out_all(session, identity.user.id, now_utc_ms(), identity.id)
        if include_tokens:
            await session.execute(delete(ApiToken).where(ApiToken.user_id == identity.user.id))


# --- profile ---------------------------------------------------------------------------------


async def rename(session: AsyncSession, user_id: uuid.UUID, display_name: str) -> User:
    async with session.begin():
        user = await session.scalar(select(User).where(User.id == user_id))
        assert user is not None
        user.display_name = display_name.strip() or None
    return user


async def change_password(
    session: AsyncSession, identity: Identity, *, current: str, new: str
) -> None:
    now = now_utc_ms()
    async with session.begin():
        try:
            user = await auth_service.check_credentials(
                session, username=identity.user.username, password=current, now=now
            )
        except AppError as exc:
            if exc.code == "invalid_credentials":
                raise AppError(403, "wrong_password", "The current password is not right.") from exc
            raise
        user.password_hash = auth_service.hash_password(new)
        await _sign_out_all(session, user.id, now, identity.id)


# --- people (owner) --------------------------------------------------------------------------


async def list_members(session: AsyncSession) -> list[MemberOut]:
    pages = dict(
        (
            await session.execute(
                select(Page.user_id, func.count())
                .where(Page.purged.is_(False), Page.deleted_at.is_(None))
                .group_by(Page.user_id)
            )
        ).all()
    )
    users = await session.scalars(select(User).order_by(User.created_at, User.id))
    return [
        MemberOut(
            id=u.id,
            username=u.username,
            created_at=u.created_at,
            display_name=u.display_name,
            is_owner=u.is_owner,
            disabled=u.disabled_at is not None,
            page_count=pages.get(u.id, 0),
        )
        for u in users
    ]


async def _member(session: AsyncSession, user_id: uuid.UUID) -> User:
    user = await session.scalar(select(User).where(User.id == user_id))
    if user is None:
        raise AppError(404, "not_found", "Account not found.")
    return user


async def set_disabled(session: AsyncSession, user_id: uuid.UUID, disabled: bool) -> None:
    now = now_utc_ms()
    async with session.begin():
        user = await _member(session, user_id)
        if user.is_owner:
            raise AppError(400, "invalid_request", "The owner's account cannot be turned off.")
        user.disabled_at = now if disabled else None
        if disabled:
            await _sign_out_all(session, user.id, now, None)


def _link_out(link: AccountLink, code: str | None = None) -> AccountLinkOut:
    return AccountLinkOut(
        id=link.id,
        kind=link.kind,
        note=link.note,
        created_at=link.created_at,
        expires_at=link.expires_at,
        code=code,
    )


async def create_link(
    session: AsyncSession,
    identity: Identity,
    *,
    kind: str,
    settings: Settings,
    note: str = "",
    user_id: uuid.UUID | None = None,
) -> AccountLinkOut:
    now = now_utc_ms()
    code = secrets.token_urlsafe(24)
    async with session.begin():
        if user_id is not None:
            target = await _member(session, user_id)
            note = target.username
            # A newer reset link replaces the older ones.
            await session.execute(
                delete(AccountLink).where(
                    AccountLink.kind == kind,
                    AccountLink.user_id == user_id,
                    AccountLink.used_at.is_(None),
                )
            )
        link = AccountLink(
            id=uuid.uuid4(),
            kind=kind,
            code_hash=auth_service.hash_token(code),
            note=note.strip(),
            created_by=identity.user.id,
            user_id=user_id,
            created_at=now,
            expires_at=now + timedelta(days=settings.account_link_ttl_days),
        )
        session.add(link)
    return _link_out(link, code)


async def list_links(session: AsyncSession) -> list[AccountLinkOut]:
    rows = await session.scalars(
        select(AccountLink)
        .where(AccountLink.used_at.is_(None), AccountLink.expires_at > now_utc_ms())
        .order_by(AccountLink.created_at.desc())
    )
    return [_link_out(r) for r in rows]


async def delete_link(session: AsyncSession, link_id: uuid.UUID) -> None:
    async with session.begin():
        result = await session.execute(delete(AccountLink).where(AccountLink.id == link_id))
        if result.rowcount == 0:
            raise AppError(404, "not_found", "Link not found.")


async def check_link(session: AsyncSession, code: str, kind: str) -> str | None:
    """The username a reset link is for (None for an invite). Raises when the link is no good."""
    async with session.begin():
        link = await auth_service.find_account_link(session, code=code, kind=kind, now=now_utc_ms())
        if link.user_id is None:
            return None
        return (await _member(session, link.user_id)).username


async def reset_password(
    session: AsyncSession, *, code: str, password: str, device_name: str, settings: Settings
) -> tuple[User, str]:
    now = now_utc_ms()
    async with session.begin():
        link = await auth_service.find_account_link(session, code=code, kind="reset", now=now)
        assert link.user_id is not None
        user = await _member(session, link.user_id)
        if user.disabled_at is not None:
            raise AppError(403, "account_disabled", "This account has been turned off by the server's owner.")
        user.password_hash = auth_service.hash_password(password)
        link.used_at = now
        await _sign_out_all(session, user.id, now, None)
        await session.execute(
            delete(LoginRateLimit).where(LoginRateLimit.username == user.username)
        )
        raw = await start_web_session(
            session, user=user, device_name=device_name, settings=settings, now=now
        )
        return user, raw
