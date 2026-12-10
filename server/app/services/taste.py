"""The user's note-taking taste: free text describing how they write notes (structure, formatting,
tone, how they think). The AI endpoints and MCP clients follow it when they write in the user's notes."""
from __future__ import annotations

import uuid
from datetime import datetime

from sqlalchemy import select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.models import User
from app.schemas import now_utc_ms


def normalize(taste: str) -> str:
    text = taste.replace("\r\n", "\n").replace("\r", "\n").strip()
    return text + "\n" if text else ""


async def get_taste(session: AsyncSession, *, user_id: uuid.UUID) -> tuple[str, datetime | None]:
    row = (
        await session.execute(
            select(User.note_taste, User.note_taste_updated_at).where(User.id == user_id)
        )
    ).first()
    if row is None:
        return "", None
    return row[0] or "", row[1]


async def set_taste(session: AsyncSession, *, user_id: uuid.UUID, taste: str) -> tuple[str, datetime]:
    text = normalize(taste)
    now = now_utc_ms()
    await session.execute(
        update(User).where(User.id == user_id).values(note_taste=text, note_taste_updated_at=now)
    )
    return text, now


def prompt_section(taste: str) -> str:
    """The system-prompt block that tells a model to write like the user."""
    if not taste.strip():
        return ""
    return (
        "\n\nThe user's note-taking taste (how they like their notes written: structure, formatting, "
        "tone, wording, how they think). Follow it for anything you write into their notes, unless the "
        "request says otherwise:\n<note_taste>\n" + taste.strip() + "\n</note_taste>"
    )
