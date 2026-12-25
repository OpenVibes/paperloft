from __future__ import annotations

import re
import uuid
from collections.abc import Callable
from datetime import datetime, timedelta, timezone

import httpx
from httpx import ASGITransport, AsyncClient
from mcp import ClientSession
from mcp.client.streamable_http import streamable_http_client
from sqlalchemy import update
from sqlalchemy.ext.asyncio import AsyncEngine, AsyncSession, async_sessionmaker

from app.config import Settings
from app.main import create_app
from app.models import IndexQueue
from tests.test_indexer_search_ai import FakeOllamaServer
from tests.test_sync import _page_change, _register, _ts


def _extract_text(result: object) -> str:
    content = getattr(result, "content", [])
    return "\n".join(getattr(part, "text", "") for part in content)


def _extract_uuid(text_val: str) -> str:
    m = re.search(
        r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}",
        text_val,
    )
    assert m is not None, f"Expected UUID in: {text_val!r}"
    return m.group(0)


def _ws_change(
    ws_id: str,
    *,
    base_rev: int = 0,
    name: str = "Work",
    icon: str | None = "💼",
    sort_order: float = 1024.0,
    created_at: str | None = None,
    updated_at: str | None = None,
    purged: bool = False,
) -> dict:
    now = _ts(datetime.now(timezone.utc))
    return {
        "id": ws_id,
        "base_rev": base_rev,
        "name": name,
        "icon": icon,
        "sort_order": sort_order,
        "created_at": created_at or now,
        "updated_at": updated_at or now,
        "purged": purged,
    }


async def test_workspace_sync_lifecycle_and_backward_compat(client: AsyncClient) -> None:
    token, _ = await _register(client, "ws_user")
    headers = {"Authorization": f"Bearer {token}"}
    dev = str(uuid.uuid4())
    ws1 = str(uuid.uuid4())
    ws2 = str(uuid.uuid4())
    p_root = str(uuid.uuid4())
    p_child = str(uuid.uuid4())
    p_open = str(uuid.uuid4())

    # Create workspace and page inside it in the same push (workspaces applied first)
    ch_root = _page_change(p_root, title="Roadmap")
    ch_root["workspace_id"] = ws1
    ch_child = _page_change(p_child, parent_id=p_root, title="Q1")
    ch_child["workspace_id"] = None  # sub-page inherits root's workspace
    ch_open = _page_change(p_open, title="Scratch")
    ch_open["workspace_id"] = None

    resp = await client.post(
        "/api/v1/sync/push",
        json={
            "device_id": dev,
            "workspaces": [
                _ws_change(ws1, name="Product", icon="🚀", sort_order=1024.0),
                _ws_change(ws2, name="Personal", icon="🏠", sort_order=2048.0),
            ],
            "changes": [ch_root, ch_child, ch_open],
        },
        headers=headers,
    )
    assert resp.status_code == 200, resp.text
    body = resp.json()
    assert len(body["workspace_results"]) == 2
    assert all(r["status"] == "applied" for r in body["workspace_results"])
    assert all(r["status"] == "applied" for r in body["results"])
    by_id = {r["id"]: r["page"] for r in body["results"]}
    assert by_id[p_root]["workspace_id"] == ws1
    assert by_id[p_child]["workspace_id"] == ws1
    assert by_id[p_open]["workspace_id"] is None

    # Old client omits workspace_id -> preserves server's workspace_id
    old_edit = _page_change(p_root, base_rev=1, title="Roadmap v2")
    assert "workspace_id" not in old_edit
    resp2 = await client.post(
        "/api/v1/sync/push",
        json={"device_id": dev, "changes": [old_edit]},
        headers=headers,
    )
    assert resp2.json()["results"][0]["page"]["workspace_id"] == ws1

    # REST listing & filtering
    ws_list = (await client.get("/api/v1/workspaces", headers=headers)).json()["workspaces"]
    assert [w["name"] for w in ws_list] == ["Product", "Personal"]
    assert ws_list[0]["page_count"] == 2  # root + child
    assert ws_list[1]["page_count"] == 0

    ws1_pages = (await client.get(f"/api/v1/pages?workspace_id={ws1}", headers=headers)).json()["pages"]
    assert [p["title"] for p in ws1_pages] == ["Roadmap v2"]
    open_pages = (await client.get("/api/v1/pages?workspace_id=open", headers=headers)).json()["pages"]
    assert [p["title"] for p in open_pages] == ["Scratch"]

    # Deleting a workspace moves its pages safely back to Open (never deletes/trashes)
    del_resp = await client.post(
        "/api/v1/sync/push",
        json={
            "device_id": dev,
            "workspaces": [_ws_change(ws1, base_rev=1, name="", icon=None, purged=True)],
        },
        headers=headers,
    )
    assert del_resp.status_code == 200
    assert del_resp.json()["workspace_results"][0]["workspace"]["purged"] is True

    after_open = (await client.get("/api/v1/pages?workspace_id=open", headers=headers)).json()["pages"]
    assert {p["id"] for p in after_open} == {p_root, p_open}
    assert all(p["workspace_id"] is None for p in after_open)

    # Offline push referencing purged workspace coerces to None instead of rejecting
    p_late = str(uuid.uuid4())
    ch_late = _page_change(p_late, title="Offline Note")
    ch_late["workspace_id"] = ws1
    late_resp = await client.post(
        "/api/v1/sync/push",
        json={"device_id": dev, "changes": [ch_late]},
        headers=headers,
    )
    assert late_resp.json()["results"][0]["status"] == "applied"
    assert late_resp.json()["results"][0]["page"]["workspace_id"] is None

    # Pull pagination with mixed pages & workspaces
    pulled_all = []
    pulled_ws = []
    since = 0
    for _ in range(20):
        pr = (await client.get(f"/api/v1/sync/pull?since={since}&limit=2", headers=headers)).json()
        pulled_all.extend(pr["pages"])
        pulled_ws.extend(pr["workspaces"])
        since = pr["cursor"]
        if not pr["has_more"]:
            break
    assert {w["id"] for w in pulled_ws} == {ws1, ws2}
    assert {p["id"] for p in pulled_all} == {p_root, p_child, p_open, p_late}


async def test_workspace_merge_and_isolation(client: AsyncClient) -> None:
    tok_a, _ = await _register(client, "ws_alice")
    tok_b, _ = await _register(client, "ws_bob")
    dev = str(uuid.uuid4())
    ws_id = str(uuid.uuid4())
    t1 = datetime(2026, 12, 1, 10, 0, tzinfo=timezone.utc)
    t2 = t1 + timedelta(minutes=5)
    t3 = t1 + timedelta(minutes=10)

    await client.post(
        "/api/v1/sync/push",
        json={"device_id": dev, "workspaces": [_ws_change(ws_id, name="Initial", created_at=_ts(t1), updated_at=_ts(t1))]},
        headers={"Authorization": f"Bearer {tok_a}"},
    )
    await client.post(
        "/api/v1/sync/push",
        json={"device_id": dev, "workspaces": [_ws_change(ws_id, base_rev=1, name="Server New", created_at=_ts(t1), updated_at=_ts(t2))]},
        headers={"Authorization": f"Bearer {tok_a}"},
    )
    # Older edit loses LWW
    old_res = (
        await client.post(
            "/api/v1/sync/push",
            json={"device_id": dev, "workspaces": [_ws_change(ws_id, base_rev=1, name="Stale", created_at=_ts(t1), updated_at=_ts(t1 + timedelta(minutes=1)))]},
            headers={"Authorization": f"Bearer {tok_a}"},
        )
    ).json()["workspace_results"][0]
    assert old_res["status"] == "merged"
    assert old_res["workspace"]["name"] == "Server New"

    # Newer edit wins LWW
    new_res = (
        await client.post(
            "/api/v1/sync/push",
            json={"device_id": dev, "workspaces": [_ws_change(ws_id, base_rev=1, name="Winner", created_at=_ts(t1), updated_at=_ts(t3))]},
            headers={"Authorization": f"Bearer {tok_a}"},
        )
    ).json()["workspace_results"][0]
    assert new_res["workspace"]["name"] == "Winner"

    # Bob cannot touch Alice's workspace or assign his page into it
    bob_ws = (
        await client.post(
            "/api/v1/sync/push",
            json={"device_id": dev, "workspaces": [_ws_change(ws_id, base_rev=0, name="Hijack")]},
            headers={"Authorization": f"Bearer {tok_b}"},
        )
    ).json()["workspace_results"][0]
    assert bob_ws["status"] == "rejected"
    assert bob_ws["error"] == "not_found"

    bob_p = _page_change(str(uuid.uuid4()), title="Bob note")
    bob_p["workspace_id"] = ws_id
    bob_page_res = (
        await client.post(
            "/api/v1/sync/push",
            json={"device_id": dev, "changes": [bob_p]},
            headers={"Authorization": f"Bearer {tok_b}"},
        )
    ).json()["results"][0]
    assert bob_page_res["page"]["workspace_id"] is None


async def test_mcp_workspace_tools_and_move_flows(
    db_engine: AsyncEngine,
    session_factory: async_sessionmaker[AsyncSession],
    db_session: AsyncSession,
    make_settings: Callable[..., Settings],
) -> None:
    cfg = make_settings(index_debounce_seconds=0.0, index_poll_interval_seconds=0.05)
    fake_ollama = FakeOllamaServer()
    ollama_client = fake_ollama.make_client(cfg)
    app = create_app(cfg)
    app.state.db_engine = db_engine
    app.state.session_factory = session_factory
    app.state.ollama_client = ollama_client

    try:
        async with app.router.lifespan_context(app):
            transport = ASGITransport(app=app)
            async with AsyncClient(transport=transport, base_url="http://testserver") as rest:
                reg = await rest.post(
                    "/api/v1/auth/register",
                    json={"username": "mcpws", "password": "password123", "device_name": "Mac"},
                )
                jwt_tok = reg.json()["access_token"]
                nsk = (
                    await rest.post(
                        "/api/v1/tokens",
                        json={"name": "Agent"},
                        headers={"Authorization": f"Bearer {jwt_tok}"},
                    )
                ).json()["token"]

            async with httpx.AsyncClient(
                transport=ASGITransport(app=app),
                base_url="http://testserver",
                headers={"Authorization": f"Bearer {nsk}"},
            ) as mcp_http:
                async with streamable_http_client("http://testserver/mcp", http_client=mcp_http) as (r, w, _):
                    async with ClientSession(r, w) as s:
                        await s.initialize()

                        ws_a = _extract_uuid(_extract_text(await s.call_tool("create_workspace", {"name": "Research", "icon": "🔬"})))
                        ws_b = _extract_uuid(_extract_text(await s.call_tool("create_workspace", {"name": "Life", "icon": "🌿"})))

                        # Create pages in Open and in Research
                        p_open = _extract_uuid(_extract_text(await s.call_tool("create_page", {"title": "Loose Note", "content": "unique open alpha"})))
                        p_res = _extract_uuid(_extract_text(await s.call_tool("create_page", {"title": "Lab Notes", "workspace_id": "Research", "content": "unique research beta"})))

                        listed = _extract_text(await s.call_tool("list_workspaces", {}))
                        assert "Research" in listed and "Life" in listed and "pages: 1" in listed

                        tree = _extract_text(await s.call_tool("get_page_tree", {}))
                        assert "## 🔬 Research" in tree and "## 🌿 Life" in tree and "## Personal" in tree
                        assert "Lab Notes" in tree and "Loose Note" in tree

                        # Index and verify scoped search
                        await db_session.execute(
                            update(IndexQueue).values(enqueued_at=datetime.now(timezone.utc) - timedelta(seconds=5))
                        )
                        await db_session.commit()
                        await app.state.index_worker.process_once()

                        s_ws = _extract_text(await s.call_tool("search_notes", {"query": "unique", "workspace_id": "Research"}))
                        assert "Lab Notes" in s_ws and "Loose Note" not in s_ws

                        s_open = _extract_text(await s.call_tool("search_notes", {"query": "unique", "workspace_id": "open"}))
                        assert "Loose Note" in s_open and "Lab Notes" not in s_open

                        # Move page: Open -> Research -> Life -> Open
                        mv1 = _extract_text(await s.call_tool("move_page", {"page_id": p_open, "workspace_id": ws_a}))
                        assert f"workspace_id: `{ws_a}`" in mv1

                        mv2 = _extract_text(await s.call_tool("move_page", {"page_id": p_open, "workspace_id": "Life"}))
                        assert f"workspace_id: `{ws_b}`" in mv2

                        rp = _extract_text(await s.call_tool("read_page", {"page_id": p_open}))
                        assert "Life" in rp

                        mv3 = _extract_text(await s.call_tool("move_page", {"page_id": p_open, "workspace_id": "open"}))
                        assert "workspace_id: `personal`" in mv3

                        # Update workspace name/icon
                        upd = _extract_text(await s.call_tool("update_workspace", {"workspace_id": ws_a, "name": "Science", "icon": "🧪"}))
                        assert "Science" in upd and "🧪" in upd

                        # Delete workspace -> Lab Notes moves back to Open
                        d = _extract_text(await s.call_tool("delete_workspace", {"workspace_id": ws_a}))
                        assert "moved back to Personal" in d

                        open_list = _extract_text(await s.call_tool("list_pages", {"workspace_id": "personal"}))
                        assert "Lab Notes" in open_list and "Loose Note" in open_list
    finally:
        await ollama_client.aclose()
