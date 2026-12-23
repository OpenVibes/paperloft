from __future__ import annotations

from collections.abc import Callable

import httpx
from httpx import ASGITransport, AsyncClient
from mcp import ClientSession
from mcp.client.streamable_http import streamable_http_client
from sqlalchemy.ext.asyncio import AsyncEngine, AsyncSession, async_sessionmaker

from app.config import Settings
from app.main import create_app
from app.services import tables
from tests.test_indexer_search_ai import FakeOllamaServer
from tests.test_mcp import _extract_text, _extract_uuid

# The same expected text as the macOS (TableTests) and Android (MarkdownTableTest) tests: every
# client writes the same bytes for the same table.
CANONICAL = "| Name    | Score |\n| ------- | ----: |\n| Voxdrop | 18    |\n| a\\|b    | 7     |"


def test_serialize_matches_the_apps() -> None:
    t = tables.Table(header=["Name", "Score"], align=["none", "right"], rows=[["Voxdrop", "18"], ["a|b", "7"]])
    assert t.serialize() == CANONICAL
    assert tables.parse(CANONICAL) == t


def test_parse_rules() -> None:
    t = tables.parse("| # | Name |\n|---|:---:|\n| 1 | `a | b` |\n| 2 |")
    assert t is not None
    assert t.align == ["none", "center"]
    assert t.rows == [["1", "`a | b`"], ["2", ""]]
    assert tables.parse("| a | b |\n| c | d |") is None
    # Newlines in cells become spaces; short headers are padded to the widest row.
    t2 = tables.Table(header=["a"], rows=[["x\ny", "z"]])
    assert t2.header == ["a", ""] and t2.rows == [["x y", "z"]]


def test_find_tables_skips_code_and_non_tables() -> None:
    content = (
        "Intro\n\n| a | b |\n| - | - |\n| 1 | 2 |\n\n```\n| x | y |\n| --- | --- |\n```\n\n"
        "| not | a table |\n\n| c |\n| :- |\n| 3 |\n"
    )
    found = tables.find_tables(content)
    assert [f.table.header for f in found] == [["a", "b"], ["c"]]
    out = tables.replace_table(content, found[1], tables.Table(header=["c", "d"], rows=[["3", "4"]]))
    assert "| c   | d   |\n| --- | --- |\n| 3   | 4   |" in out


async def test_mcp_create_and_update_table(
    db_engine: AsyncEngine,
    session_factory: async_sessionmaker[AsyncSession],
    db_session: AsyncSession,
    make_settings: Callable[..., Settings],
) -> None:
    cfg = make_settings(index_debounce_seconds=0.0, index_poll_interval_seconds=0.05)
    app = create_app(cfg)
    app.state.db_engine = db_engine
    app.state.session_factory = session_factory
    app.state.ollama_client = FakeOllamaServer().make_client(cfg)

    async with app.router.lifespan_context(app):
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://testserver") as rest:
            reg = await rest.post(
                "/api/v1/auth/register",
                json={"username": "tina", "password": "password123", "device_name": "Mac"},
            )
            jwt_t = reg.json()["access_token"]
            tok = await rest.post("/api/v1/tokens", json={"name": "Agent"}, headers={"Authorization": f"Bearer {jwt_t}"})
            nsk = tok.json()["token"]

        async with httpx.AsyncClient(
            transport=ASGITransport(app=app), base_url="http://testserver", headers={"Authorization": f"Bearer {nsk}"}
        ) as http:
            async with streamable_http_client("http://testserver/mcp", http_client=http) as (r, w, _):
                async with ClientSession(r, w) as s:
                    init = await s.initialize()
                    assert "create_table" in (init.instructions or "")
                    names = {t.name for t in (await s.list_tools()).tools}
                    assert {"create_table", "update_table"} <= names

                    created = await s.call_tool(
                        "create_page", {"title": "Ideas", "content": "# Ideas\n\n## Ranked\n\nTop picks.\n\n## Later\n\nMaybe.\n"}
                    )
                    pid = _extract_uuid(_extract_text(created))

                    res = await s.call_tool(
                        "create_table",
                        {
                            "page_id": pid,
                            "columns": ["#", "Name", "Total"],
                            "rows": [["1", "**Watchkeep**", "18"], ["2", "Voxdrop", "18"]],
                            "align": ["right", "left", "right"],
                            "under_heading": "Ranked",
                            "intro": "Scored out of 20.",
                        },
                    )
                    assert not res.isError, _extract_text(res)
                    assert "table 1 on the page" in _extract_text(res)

                    page = _extract_text(await s.call_tool("read_page", {"page_id": pid}))
                    expected = (
                        "Top picks.\n\nScored out of 20.\n\n"
                        "| #   | Name          | Total |\n"
                        "| --: | :------------ | ----: |\n"
                        "| 1   | **Watchkeep** | 18    |\n"
                        "| 2   | Voxdrop       | 18    |\n\n## Later"
                    )
                    assert expected in page, page

                    upd = await s.call_tool(
                        "update_table",
                        {
                            "page_id": pid,
                            "append_rows": [["3", "Plugway", "17"]],
                            "set_cells": [{"row": 2, "column": "Name", "text": "Voxdrop (voice)"}, {"row": 0, "column": 3, "text": "Score"}],
                        },
                    )
                    assert not upd.isError, _extract_text(upd)
                    page = _extract_text(await s.call_tool("read_page", {"page_id": pid}))
                    found = tables.find_tables(page.split("## Content", 1)[-1].lstrip("\n"))
                    assert len(found) == 1
                    t = found[0].table
                    assert t.header == ["#", "Name", "Score"]
                    assert t.align == ["right", "left", "right"]
                    assert t.rows[1] == ["2", "Voxdrop (voice)", "18"] and t.rows[2] == ["3", "Plugway", "17"]

                    # Widths: set by an agent, kept by later edits, dropped when the columns change.
                    wide = await s.call_tool("update_table", {"page_id": pid, "column_widths": [60, 300, None]})
                    assert not wide.isError and "<!-- widths: 60 300 - -->" in _extract_text(wide), _extract_text(wide)
                    kept = await s.call_tool("update_table", {"page_id": pid, "append_rows": [["4", "Seekbay", "16"]]})
                    assert "| 4   | Seekbay" in _extract_text(kept) and "<!-- widths: 60 300 - -->" in _extract_text(kept)
                    reset = await s.call_tool("update_table", {"page_id": pid, "column_widths": []})
                    assert not reset.isError and "widths" not in _extract_text(reset)

                    bad = await s.call_tool("update_table", {"page_id": pid, "table_number": 2, "rows": []})
                    assert bad.isError and "there is no table 2" in _extract_text(bad)
                    too_wide = await s.call_tool("create_table", {"page_id": pid, "columns": ["a"], "rows": [["1", "2"]]})
                    assert too_wide.isError

                    gone = await s.call_tool("update_table", {"page_id": pid, "delete": True})
                    assert not gone.isError
                    page = _extract_text(await s.call_tool("read_page", {"page_id": pid}))
                    assert "| #" not in page and "Scored out of 20.\n\n## Later" in page


# The same text as in the macOS and Android tests (WidthsAndPDFTests).
SIZED = "| a   | b   |\n| --- | --- |\n| 1   | 2   |\n<!-- widths: 120 - -->"


def test_column_widths_round_trip() -> None:
    t = tables.parse(SIZED)
    assert t is not None and t.widths == [120, None] and t.rows == [["1", "2"]]
    assert t.serialize() == SIZED
    assert tables.parse_widths("<!-- widths: -->") is None
    assert tables.parse_widths("<!-- widths: 12px -->") is None
    assert tables.Table(header=["a", "b"], widths=[9, 99999]).widths == [40, 2000]
    assert tables.Table(header=["a"], widths=[90, 80]).widths == [90]


def test_widths_belong_to_the_table_and_are_not_indexed() -> None:
    from app.services.chunker import parse_markdown

    page = f"Before\n\n{SIZED}\n\nAfter\n"
    found = tables.find_tables(page)
    assert len(found) == 1 and tables.replace_table(page, found[0], found[0].table) == page
    text = "\n".join("\n".join(getattr(b, "lines", ())) for b in parse_markdown(page))
    assert "| 1   | 2   |" in text and "widths" not in text and "After" in text
