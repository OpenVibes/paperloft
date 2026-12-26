"""tools/check_migration.py: the migration changes no note, and the check would notice if it did."""
from __future__ import annotations

import importlib.util
from collections.abc import AsyncIterator
from pathlib import Path

import pytest
import pytest_asyncio
from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncEngine, create_async_engine

from tests.conftest import TEST_DB, _test_database_urls

PATH = Path(__file__).resolve().parent.parent / "tools" / "check_migration.py"
spec = importlib.util.spec_from_file_location("check_migration", PATH)
assert spec and spec.loader
tool = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tool)


@pytest_asyncio.fixture
async def filled() -> AsyncIterator[AsyncEngine]:
    admin_url, test_url = _test_database_urls()
    name = f"{TEST_DB}_migration"
    admin = create_async_engine(admin_url, isolation_level="AUTOCOMMIT")
    async with admin.connect() as conn:
        await conn.execute(text(f'DROP DATABASE IF EXISTS "{name}"'))
        await conn.execute(text(f'CREATE DATABASE "{name}"'))
    engine = create_async_engine(test_url.rsplit("/", 1)[0] + f"/{name}")
    await tool.fill(engine, 300)
    yield engine
    await engine.dispose()
    async with admin.connect() as conn:
        await conn.execute(text(f'DROP DATABASE "{name}"'))
    await admin.dispose()


async def test_no_note_changes(filled: AsyncEngine, capsys: pytest.CaptureFixture[str]) -> None:
    assert await tool.check(filled) is True
    out = capsys.readouterr().out
    assert "300 pages" in out and "NO" not in out and "Everything the same: yes" in out
    assert "Head" not in out and "Page 1" not in out and "Space" not in out


async def test_the_check_notices_one_moved_page(
    filled: AsyncEngine, capsys: pytest.CaptureFixture[str], monkeypatch: pytest.MonkeyPatch
) -> None:
    real = tool.migrate

    async def meddling(engine: AsyncEngine, how: str, to: str) -> None:
        await real(engine, how, to)
        async with engine.begin() as conn:
            await conn.execute(
                text("UPDATE pages SET sort_order = sort_order + 1 WHERE id = (SELECT min(id::text)::uuid FROM pages)")
            )

    monkeypatch.setattr(tool, "migrate", meddling)
    assert await tool.check(filled) is False
    assert "NO  (300 rows, 1 differ)" in capsys.readouterr().out
