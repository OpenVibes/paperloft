"""Collections (CONTRACT §2.2): workspaces an app writes into, and the keys that know their app."""
from __future__ import annotations

import asyncio
import uuid
from collections.abc import AsyncIterator, Callable
from contextlib import asynccontextmanager
from datetime import datetime, timedelta, timezone

import httpx
import pytest_asyncio
from httpx import ASGITransport, AsyncClient
from mcp import ClientSession
from mcp.client.streamable_http import streamable_http_client
from sqlalchemy import select, text
from sqlalchemy.ext.asyncio import AsyncEngine, AsyncSession, async_sessionmaker

from app.config import Settings
from app.main import create_app
from app.models import Page, PageRevision, Workspace
from app.schemas import SyncWorkspaceChangeIn, now_utc_ms
from app.services import pages as pages_service
from app.services.files import ImportResult
from tests.test_sync import _page_change, _register, _ts
from tests.test_workspaces import _extract_text, _extract_uuid, _ws_change


OLD_WORKSPACE_KEYS = {
    "id", "name", "icon", "sort_order", "created_at", "updated_at", "purged", "rev", "seq",
}


class Loft:
    """A running server with one person, their app session, and keys that agents use over MCP."""

    def __init__(self, app, http: AsyncClient) -> None:
        self.app = app
        self.http = http
        self.device = str(uuid.uuid4())
        self.headers: dict[str, str] = {}

    async def key(self, name: str = "Agent", app_name: str | None = None) -> str:
        body = {"name": name} | ({"app_name": app_name} if app_name is not None else {})
        r = await self.http.post("/api/v1/tokens", json=body, headers=self.headers)
        assert r.status_code == 201, r.text
        return r.json()["token"]

    @asynccontextmanager
    async def agent(self, key: str) -> AsyncIterator[ClientSession]:
        async with httpx.AsyncClient(
            transport=ASGITransport(app=self.app),
            base_url="http://testserver",
            headers={"Authorization": f"Bearer {key}"},
        ) as h:
            async with streamable_http_client("http://testserver/mcp", http_client=h) as (r, w, _):
                async with ClientSession(r, w) as s:
                    await s.initialize()
                    yield s

    async def call(self, key: str, tool: str, **args) -> str:
        async with self.agent(key) as s:
            res = await s.call_tool(tool, arguments=args)
        out = _extract_text(res)
        return f"ERROR {out}" if res.isError else out

    async def push(self, *changes: dict, workspaces: list[dict] | None = None, headers=None) -> dict:
        r = await self.http.post(
            "/api/v1/sync/push",
            json={"device_id": self.device, "changes": list(changes), "workspaces": workspaces or []},
            headers=headers or self.headers,
        )
        assert r.status_code == 200, r.text
        return r.json()

    async def pull(self, since: int = 0) -> dict:
        r = await self.http.get(f"/api/v1/sync/pull?since={since}", headers=self.headers)
        return r.json()

    async def spaces(self) -> dict[str, dict]:
        r = await self.http.get("/api/v1/workspaces", headers=self.headers)
        return {w["name"]: w for w in r.json()["workspaces"]}

    async def page(self, page_id: str) -> dict:
        r = await self.http.get(f"/api/v1/pages/{page_id}", headers=self.headers)
        return r.json()["page"]


@pytest_asyncio.fixture
async def loft(
    db_engine: AsyncEngine,
    session_factory: async_sessionmaker[AsyncSession],
    make_settings: Callable[..., Settings],
) -> AsyncIterator[Loft]:
    app = create_app(make_settings())
    app.state.db_engine = db_engine
    app.state.session_factory = session_factory
    started, stop = asyncio.Event(), asyncio.Event()

    async def run() -> None:  # one task opens and closes the app: the MCP session manager needs that
        async with app.router.lifespan_context(app):
            started.set()
            await stop.wait()

    running = asyncio.create_task(run())
    await started.wait()
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://testserver") as c:
        it = Loft(app, c)
        token, _ = await _register(c, "olive")
        it.headers = {"Authorization": f"Bearer {token}"}
        yield it
    stop.set()
    await running


# --- where a new page goes ---------------------------------------------------------------------


async def test_a_key_without_an_app_writes_into_personal_as_before(loft: Loft) -> None:
    key = await loft.key()
    out = await loft.call(key, "create_page", title="Plain")
    assert out.startswith("Created page **Plain**.") and "collection" not in out and "workspace_id" not in out
    page = await loft.page(_extract_uuid(out))
    assert page["workspace_id"] is None and page["sort_order"] == 1024.0
    assert await loft.spaces() == {}
    # `workspace_id` still wants a workspace that exists.
    assert "not found" in await loft.call(key, "create_page", title="x", workspace_id="Nope")
    assert await loft.spaces() == {}


async def test_a_key_for_an_app_writes_into_its_collection(loft: Loft) -> None:
    key = await loft.key("Drafts", "  Hookmill ")
    assert await loft.spaces() == {}  # nothing appears before the app writes
    out = await loft.call(key, "create_page", title="First")
    space = (await loft.spaces())["Hookmill"]
    assert (space["kind"], space["app_name"], space["page_count"]) == ("app", "Hookmill", 1)
    assert "collection: Hookmill" in out
    first = _extract_uuid(out)
    assert (await loft.page(first))["workspace_id"] == space["id"]
    second = await loft.page(_extract_uuid(await loft.call(key, "create_page", title="Second")))
    assert second["workspace_id"] == space["id"] and second["sort_order"] == 2048.0
    assert len(await loft.spaces()) == 1

    # Another key for the same app, written differently, shares it.
    other = await loft.key("Phone", "HOOKMILL")
    third = await loft.page(_extract_uuid(await loft.call(other, "create_page", title="Third")))
    assert third["workspace_id"] == space["id"] and len(await loft.spaces()) == 1


async def test_the_order_of_the_rules(loft: Loft) -> None:
    key = await loft.key("Drafts", "Hookmill")
    ws = str(uuid.uuid4())
    parent = str(uuid.uuid4())
    await loft.push(
        {**_page_change(parent, title="Parent"), "workspace_id": ws},
        workspaces=[_ws_change(ws, name="Research")],
    )

    async def where(**args) -> str | None:
        out = await loft.call(key, "create_page", title="x", **args)
        assert not out.startswith("ERROR"), out
        return (await loft.page(_extract_uuid(out)))["workspace_id"]

    # A parent beats everything, and no collection is made for a sub-page.
    assert await where(parent_id=parent) == ws
    assert await where(parent_id=parent, collection="Elsewhere") == ws
    assert set(await loft.spaces()) == {"Research"}
    # Then what the call names.
    assert await where(workspace_id="research") == ws
    assert await where(workspace_id=ws) == ws
    assert await where(workspace_id="personal") is None
    assert await where(collection="RESEARCH") == ws
    assert await where(collection=ws) == ws
    assert await where(collection="personal") is None
    assert set(await loft.spaces()) == {"Research"}
    # Then the app's collection.
    home = await where()
    spaces = await loft.spaces()
    assert home == spaces["Hookmill"]["id"]
    assert await where(collection="") == home
    assert await where(collection="hookmill") == home

    # A name nobody uses makes a normal workspace, unless it is the key's own app.
    made = await where(collection="Reading")
    assert (await loft.spaces())["Reading"]["kind"] == "own"
    assert made == (await loft.spaces())["Reading"]["id"]

    both = await loft.call(key, "create_page", title="x", collection="Reading", workspace_id="Research")
    assert both.startswith("ERROR") and "not both" in both
    gone = await loft.call(key, "create_page", title="x", collection=str(uuid.uuid4()))
    assert gone.startswith("ERROR") and "not found" in gone
    long = await loft.call(key, "create_page", title="x", collection="x" * 200)
    assert long.startswith("ERROR") and "120" in long


async def test_own_app_named_first_makes_a_collection(loft: Loft) -> None:
    key = await loft.key("Papers", "Refgrove")
    await loft.call(key, "create_page", title="x", collection="refgrove")
    assert {(w["name"], w["kind"], w["app_name"]) for w in (await loft.spaces()).values()} == {
        ("Refgrove", "app", "Refgrove")
    }


async def test_own_workspace_with_the_apps_name_stays_the_owners(loft: Loft) -> None:
    ws = str(uuid.uuid4())
    await loft.push(workspaces=[_ws_change(ws, name="Hookmill")])
    key = await loft.key("Drafts", "Hookmill")
    page = await loft.page(_extract_uuid(await loft.call(key, "create_page", title="x")))
    assert page["workspace_id"] not in (None, ws)
    mine = {w["id"]: w for w in (await loft.pull())["workspaces"]}[ws]
    assert (mine["kind"], mine["app_name"], mine["rev"]) == ("own", None, 1)


async def test_renaming_a_collection_keeps_its_app(loft: Loft) -> None:
    key = await loft.key("Drafts", "Hookmill")
    await loft.call(key, "create_page", title="One")
    space = (await loft.spaces())["Hookmill"]
    assert "Updated workspace" in await loft.call(
        key, "update_workspace", workspace_id="Hookmill", name="Posts", icon="📮", color="blue", cover="preset:tiles"
    )
    renamed = (await loft.spaces())["Posts"]
    assert (renamed["id"], renamed["app_name"], renamed["color"], renamed["cover"]) == (
        space["id"], "Hookmill", "blue", "preset:tiles",
    )
    for args in ({}, {"collection": "Hookmill"}, {"collection": "Posts"}):
        page = await loft.page(_extract_uuid(await loft.call(key, "create_page", title="x", **args)))
        assert page["workspace_id"] == space["id"]
    # Another key finds it by either name too.
    plain = await loft.key()
    page = await loft.page(_extract_uuid(await loft.call(plain, "create_page", title="x", collection="Hookmill")))
    assert page["workspace_id"] == space["id"] and len(await loft.spaces()) == 1


async def test_two_agents_at_the_same_moment_make_one_collection(loft: Loft) -> None:
    keys = [await loft.key("a", "Hookmill"), await loft.key("b", "hookmill")]
    plain = await loft.key()
    jobs = [loft.call(keys[i % 2], "create_page", title=f"P{i}") for i in range(8)]
    jobs += [loft.call(plain, "create_page", title=f"R{i}", collection="Research") for i in range(6)]
    results = await asyncio.gather(*jobs)
    assert not [r for r in results if r.startswith("ERROR")]
    counts = sorted((w["kind"], w["page_count"]) for w in (await loft.spaces()).values())
    assert counts == [("app", 8), ("own", 6)]


async def test_deleted_collection_comes_back_only_when_the_app_writes(loft: Loft) -> None:
    key = await loft.key("Drafts", "Hookmill")
    kept = _extract_uuid(await loft.call(key, "create_page", title="Kept"))
    old = (await loft.spaces())["Hookmill"]
    await loft.push(workspaces=[_ws_change(old["id"], base_rev=old["rev"], name="", purged=True)])
    assert await loft.spaces() == {}
    assert (await loft.page(kept))["workspace_id"] is None
    # Reading and editing don't bring it back.
    await loft.call(key, "append_to_page", page_id=kept, content="more")
    await loft.call(key, "list_pages")
    assert await loft.spaces() == {}
    fresh = await loft.page(_extract_uuid(await loft.call(key, "create_page", title="New")))
    back = (await loft.spaces())["Hookmill"]
    assert back["id"] != old["id"] and fresh["workspace_id"] == back["id"] and back["page_count"] == 1
    assert (await loft.page(kept))["workspace_id"] is None


async def test_a_collection_being_deleted_never_catches_a_page(
    loft: Loft, session_factory: async_sessionmaker[AsyncSession]
) -> None:
    key = await loft.key("Drafts", "Hookmill")
    await loft.call(key, "create_page", title="One")
    async with session_factory() as s:
        async with s.begin():
            ws = await s.scalar(select(Workspace))
            assert ws is not None
            dying = ws.id
            res = await pages_service.apply_workspace_change(
                s,
                user_id=ws.user_id,
                change=SyncWorkspaceChangeIn(
                    id=ws.id, base_rev=ws.rev, name="", sort_order=0, created_at=ws.created_at,
                    updated_at=now_utc_ms(), purged=True,
                ),
            )
            assert res.status == "applied"
            writing = asyncio.create_task(loft.call(key, "create_page", title="Two"))
            await asyncio.sleep(0.4)
            assert not writing.done()
    page = await loft.page(_extract_uuid(await writing))
    live = (await loft.spaces())["Hookmill"]
    assert page["workspace_id"] == live["id"] != str(dying)


async def test_a_script_with_an_apps_key(loft: Loft) -> None:
    script = {"Authorization": f"Bearer {await loft.key('Script', 'Hookmill')}"}
    named, silent = str(uuid.uuid4()), str(uuid.uuid4())
    body = await loft.push(
        {**_page_change(named, title="Says Personal"), "workspace_id": None},
        _page_change(silent, title="Says nothing"),
        headers=script,
    )
    spaces = await loft.spaces()
    assert [r["page"]["workspace_id"] for r in body["results"]] == [None, spaces["Hookmill"]["id"]]
    # The same push again changes nothing.
    again = await loft.push(_page_change(silent, title="Says nothing", updated_at=body["results"][1]["page"]["updated_at"], created_at=body["results"][1]["page"]["created_at"]), headers=script)
    assert again["results"][0]["page"]["rev"] == 1
    # The person's own apps, and a key without an app, are not affected.
    mine = str(uuid.uuid4())
    plain = {"Authorization": f"Bearer {await loft.key()}"}
    assert (await loft.push(_page_change(mine, title="Mine")))["results"][0]["page"]["workspace_id"] is None
    assert (await loft.push(_page_change(str(uuid.uuid4()), title="x"), headers=plain))["results"][0]["page"]["workspace_id"] is None
    # A rejected page leaves no empty collection behind.
    other = {"Authorization": f"Bearer {await loft.key('Other', 'Refgrove')}"}
    bad = await loft.push({**_page_change(str(uuid.uuid4()), title="x"), "cover": "bad"}, headers=other)
    assert bad["results"][0]["status"] == "rejected" and "Refgrove" not in await loft.spaces()


async def test_import_text_can_keep_a_page(loft: Loft, monkeypatch) -> None:
    async def fake(cfg, data, mime):
        return ImportResult(text="Two eggs.\n", method="ocr", pages=1, ocr_pages=1)

    monkeypatch.setattr("app.services.files.extract_text", fake)
    app_key, plain = await loft.key("Scans", "Printify"), await loft.key()
    raw = "aGVsbG8="
    # As before: text comes back and nothing is stored, whatever the key.
    out = await loft.call(app_key, "import_text", content_base64=raw)
    assert "Two eggs." in out and "Created page" not in out and await loft.spaces() == {}
    out = await loft.call(app_key, "import_text", content_base64=raw, title="Recipe")
    page = await loft.page(_extract_uuid(out))
    assert (page["title"], page["content"]) == ("Recipe", "Two eggs.\n")
    assert page["workspace_id"] == (await loft.spaces())["Printify"]["id"]
    out = await loft.call(plain, "import_text", content_base64=raw, collection="Kitchen")
    page = await loft.page(_extract_uuid(out))
    assert page["title"] == "Imported text" and page["workspace_id"] == (await loft.spaces())["Kitchen"]["id"]
    both = await loft.call(plain, "import_text", content_base64=raw, collection="Kitchen", page_id=page["id"])
    assert both.startswith("ERROR") and "not both" in both


# --- sync ----------------------------------------------------------------------------------------


async def test_an_older_apps_push_keeps_what_it_does_not_know(loft: Loft) -> None:
    key = await loft.key("Drafts", "Hookmill")
    page_id = _extract_uuid(await loft.call(key, "create_page", title="One"))
    await loft.call(key, "update_workspace", workspace_id="Hookmill", color="green", cover="preset:sea")
    space = (await loft.spaces())["Hookmill"]
    later = _ts(datetime.now(timezone.utc) + timedelta(seconds=5))
    # 0.8.0 renames it, with exactly the fields it has.
    old = _ws_change(space["id"], base_rev=space["rev"], name="Posts", icon="📮", updated_at=later)
    assert not {"kind", "app_name", "color", "cover"} & set(old)
    r = (await loft.push(workspaces=[old]))["workspace_results"][0]
    assert r["status"] == "applied"
    keep = {k: r["workspace"][k] for k in ("name", "kind", "app_name", "color", "cover")}
    assert keep == {"name": "Posts", "kind": "app", "app_name": "Hookmill", "color": "green", "cover": "preset:sea"}
    # Also when it is behind and the server has to merge.
    behind = _ws_change(space["id"], base_rev=1, name="Drafts", updated_at=_ts(datetime.now(timezone.utc) + timedelta(seconds=9)))
    r = (await loft.push(workspaces=[behind]))["workspace_results"][0]
    assert r["status"] == "merged" and r["workspace"]["name"] == "Drafts"
    assert (r["workspace"]["kind"], r["workspace"]["color"], r["workspace"]["cover"]) == ("app", "green", "preset:sea")
    # The same push again is no change at all.
    same = _ws_change(space["id"], base_rev=r["workspace"]["rev"], name="Drafts", icon=r["workspace"]["icon"], created_at=r["workspace"]["created_at"], updated_at=r["workspace"]["updated_at"])
    first = (await loft.push(workspaces=[same]))["workspace_results"][0]["workspace"]
    second = (await loft.push(workspaces=[{**same, "base_rev": first["rev"]}]))["workspace_results"][0]["workspace"]
    assert first["rev"] == second["rev"]
    # An old app editing the page (it does know workspace_id since 0.5.0; one before that does not).
    got = await loft.page(page_id)
    edit = _page_change(page_id, base_rev=got["rev"], title="One!", sort_order=got["sort_order"])
    assert (await loft.push(edit))["results"][0]["page"]["workspace_id"] == space["id"]
    # Everything an old app reads is still there.
    assert OLD_WORKSPACE_KEYS < set((await loft.pull())["workspaces"][0])


async def test_no_push_turns_one_kind_into_the_other(loft: Loft) -> None:
    key = await loft.key("Drafts", "Hookmill")
    await loft.call(key, "create_page", title="One")
    mine = str(uuid.uuid4())
    await loft.push(workspaces=[_ws_change(mine, name="Mine")])
    app_space = (await loft.spaces())["Hookmill"]
    r = await loft.push(
        workspaces=[
            {**_ws_change(app_space["id"], base_rev=app_space["rev"], name="H"), "kind": "own", "app_name": None},
            {**_ws_change(mine, base_rev=1, name="Mine 2"), "kind": "app", "app_name": "Refgrove"},
        ]
    )
    a, b = (x["workspace"] for x in r["workspace_results"])
    assert (a["name"], a["kind"], a["app_name"]) == ("H", "app", "Hookmill")
    assert (b["name"], b["kind"], b["app_name"]) == ("Mine 2", "own", None)
    # Nulls and unknown words are not a reason to fail either.
    r = await loft.push(workspaces=[{**_ws_change(mine, base_rev=2, name="Mine 3"), "kind": None, "color": None}])
    assert r["workspace_results"][0]["workspace"]["kind"] == "own"


async def test_a_client_may_bring_a_deleted_collection_back(loft: Loft) -> None:
    """Undo in the web app: the old id is gone for good, so it makes a new one of the same app."""
    first, second, page = (str(uuid.uuid4()) for _ in range(3))
    new = lambda i, **k: {**_ws_change(i, name="Hookmill"), "kind": "app", "app_name": "Hookmill", "color": "red", **k}  # noqa: E731
    r = await loft.push(workspaces=[new(first)])
    assert (r["workspace_results"][0]["workspace"]["kind"], r["workspace_results"][0]["workspace"]["color"]) == ("app", "red")
    # If the app has a collection by then, this one stays as a normal workspace and keeps its pages.
    r = await loft.push({**_page_change(page), "workspace_id": second}, workspaces=[new(second, app_name=" hookmill ")])
    ws = r["workspace_results"][0]
    assert (ws["status"], ws["workspace"]["kind"], ws["workspace"]["app_name"]) == ("applied", "own", None)
    assert r["results"][0]["page"]["workspace_id"] == second


async def test_bad_workspace_fields_are_rejected_one_by_one(loft: Loft) -> None:
    def change(**k):
        return {**_ws_change(str(uuid.uuid4()), name="x"), **k}

    r = await loft.push(
        workspaces=[
            change(color="teal"), change(cover="nonsense"), change(kind="app"),
            change(kind="app", app_name="x" * 101), change(color="", cover=""), change(color="blue", cover="preset:sea#y=20"),
        ]
    )
    assert [x["status"] for x in r["workspace_results"]] == ["rejected"] * 4 + ["applied"] * 2
    assert r["workspace_results"][4]["workspace"]["color"] is None


async def test_deleting_clears_the_looks_and_syncs_as_a_tombstone(loft: Loft) -> None:
    key = await loft.key("Drafts", "Hookmill")
    await loft.call(key, "create_page", title="One")
    await loft.call(key, "update_workspace", workspace_id="Hookmill", color="green", cover="preset:sea")
    assert "moved back to Personal" in await loft.call(key, "delete_workspace", workspace_id="Hookmill")
    gone = (await loft.pull())["workspaces"][-1]
    assert (gone["purged"], gone["name"], gone["color"], gone["cover"]) == (True, "", None, None)


# --- keys ----------------------------------------------------------------------------------------


async def test_keys_and_their_app(loft: Loft) -> None:
    r = await loft.http.post("/api/v1/tokens", json={"name": "Old way"}, headers=loft.headers)
    assert r.json()["app_name"] is None
    token = r.json()
    listed = (await loft.http.get("/api/v1/tokens", headers=loft.headers)).json()["tokens"][0]
    assert listed["app_name"] is None
    url = f"/api/v1/tokens/{token['id']}"
    r = await loft.http.patch(url, json={"app_name": "  Refgrove   Lab "}, headers=loft.headers)
    assert (r.status_code, r.json()["app_name"], r.json()["name"]) == (200, "Refgrove Lab", "Old way")
    page = await loft.page(_extract_uuid(await loft.call(token["token"], "create_page", title="x")))
    assert page["workspace_id"] == (await loft.spaces())["Refgrove Lab"]["id"]
    for blank in ("", "   ", None):
        r = await loft.http.patch(url, json={"app_name": blank}, headers=loft.headers)
        assert r.json()["app_name"] is None
    page = await loft.page(_extract_uuid(await loft.call(token["token"], "create_page", title="x")))
    assert page["workspace_id"] is None
    assert (await loft.http.patch(url, json={}, headers=loft.headers)).status_code == 422
    assert (await loft.http.patch(url, json={"app_name": "x" * 101}, headers=loft.headers)).status_code == 422
    # An agent cannot change what keys are for; nobody can touch another person's key.
    as_agent = {"Authorization": f"Bearer {token['token']}"}
    assert (await loft.http.patch(url, json={"app_name": "x"}, headers=as_agent)).status_code == 403
    other, _ = await _register(loft.http, "mallory")
    r = await loft.http.patch(url, json={"app_name": "x"}, headers={"Authorization": f"Bearer {other}"})
    assert r.status_code == 404


async def test_history_says_which_key_wrote(loft: Loft, session_factory) -> None:
    key = await loft.key("Drafts", "Hookmill")
    page_id = _extract_uuid(await loft.call(key, "create_page", title="One", content="a"))
    page = await loft.page(page_id)
    await loft.push({**_page_change(page_id, base_rev=1, title="One", content="b\n", sort_order=page["sort_order"])})
    revs = (await loft.http.get(f"/api/v1/pages/{page_id}/revisions", headers=loft.headers)).json()["revisions"]
    assert [(r["source"], r["app_name"]) for r in revs] == [("app", None), ("mcp", "Hookmill")]
    async with session_factory() as s:
        rows = (await s.scalars(select(PageRevision).order_by(PageRevision.rev))).all()
    assert [r.token_id is not None for r in rows] == [True, False]


# --- what agents see -------------------------------------------------------------------------------


async def test_mcp_lists_workspaces_then_personal_then_collections(loft: Loft) -> None:
    app_key, plain = await loft.key("Drafts", "Hookmill"), await loft.key()
    await loft.call(app_key, "create_page", title="Post")
    await loft.call(plain, "create_workspace", name="Research", icon="🔬", color="purple", cover="preset:night")
    await loft.call(plain, "create_page", title="Finding", workspace_id="Research")
    await loft.call(plain, "create_page", title="Loose")
    tree = await loft.call(plain, "get_page_tree")
    places = [tree.index(x) for x in ("## 🔬 Research", "Finding", "## Personal", "Loose", "## Hookmill", "Post")]
    assert places == sorted(places) and "collection of Hookmill" in tree
    listed = await loft.call(plain, "list_workspaces")
    assert "kind: app, collection of Hookmill" in listed and "kind: own, color: purple" in listed
    moved = await loft.call(plain, "move_page", page_id=_extract_uuid(tree[tree.index("Loose"):]), workspace_id="hookmill")
    assert not moved.startswith("ERROR") and (await loft.spaces())["Hookmill"]["page_count"] == 2
    async with loft.agent(plain) as s:
        init = await s.initialize()
        assert "Pages you write for an app go into that app's collection" in init.instructions
    bad = await loft.call(plain, "create_workspace", name="x", color="teal")
    assert bad.startswith("ERROR") and "color must be one of" in bad


async def test_create_workspace_named_after_the_keys_app(loft: Loft) -> None:
    key = await loft.key("Drafts", "Hookmill")
    out = await loft.call(key, "create_workspace", name="hookmill", icon="📮")
    assert (await loft.spaces())["hookmill"]["kind"] == "app"
    page = await loft.page(_extract_uuid(await loft.call(key, "create_page", title="x")))
    assert page["workspace_id"] == _extract_uuid(out)
    again = await loft.call(key, "create_workspace", name="Hookmill")
    assert again.startswith("ERROR") and "already has its collection" in again


# --- made by, and tidying up --------------------------------------------------------------------


async def _forget_keys(session_factory, *titles: str) -> None:
    """Makes revisions look like those from before 0.9.0."""
    async with session_factory() as s:
        async with s.begin():
            await s.execute(
                text("UPDATE page_revisions SET token_id = NULL, app_name = NULL WHERE title = ANY(:t)"),
                {"t": list(titles)},
            )


async def test_made_by(loft: Loft, session_factory) -> None:
    app_key, plain = await loft.key("Drafts", "Hookmill"), await loft.key("Claude laptop")
    ids = {
        "app": _extract_uuid(await loft.call(app_key, "create_page", title="A", workspace_id="personal")),
        "key": _extract_uuid(await loft.call(plain, "create_page", title="B")),
        "old": _extract_uuid(await loft.call(plain, "create_page", title="C")),
        "me": str(uuid.uuid4()),
    }
    await loft.push(_page_change(ids["me"], title="D"))
    # An agent that edits my page did not make it.
    await loft.call(plain, "append_to_page", page_id=ids["me"], content="x")
    await _forget_keys(session_factory, "C")

    async def made_by(ws: str) -> dict:
        r = await loft.http.get(f"/api/v1/pages-made-by?workspace_id={ws}", headers=loft.headers)
        return r.json()["made_by"]

    got = await made_by("personal")
    assert got[ids["app"]] == {"source": "mcp", "app_name": "Hookmill", "key_name": "Drafts"}
    assert got[ids["key"]] == {"source": "mcp", "app_name": None, "key_name": "Claude laptop"}
    assert got[ids["old"]] == {"source": "mcp", "app_name": None, "key_name": None}
    assert got[ids["me"]] == {"source": "app", "app_name": None, "key_name": None}
    tokens = (await loft.http.get("/api/v1/tokens", headers=loft.headers)).json()["tokens"]
    for t in tokens:
        await loft.http.delete(f"/api/v1/tokens/{t['id']}", headers=loft.headers)
    got = await made_by("personal")
    assert got[ids["app"]]["app_name"] == "Hookmill" and got[ids["key"]]["key_name"] == "a revoked key"
    other, _ = await _register(loft.http, "mallory")
    r = await loft.http.get("/api/v1/pages-made-by?workspace_id=personal", headers={"Authorization": f"Bearer {other}"})
    assert r.json()["made_by"] == {}


async def _fingerprint(session_factory) -> list[tuple]:
    async with session_factory() as s:
        rows = (await s.scalars(select(Page).order_by(Page.id))).all()
        return [(p.id, p.parent_id, p.workspace_id, p.title, p.icon, p.cover, p.content, p.sort_order, p.is_favorite, p.created_at, p.updated_at, p.deleted_at, p.purged) for p in rows]


async def test_suggestions_move_only_what_is_ticked_and_can_be_undone(loft: Loft, session_factory) -> None:
    app_key, plain = await loft.key("Drafts", "Hookmill"), await loft.key("Claude laptop")

    async def make(key: str, title: str, **k) -> str:
        return _extract_uuid(await loft.call(key, "create_page", title=title, **k))

    a1 = await make(app_key, "A1", workspace_id="personal", icon="📮", cover="preset:sea", content="text")
    a2 = await make(app_key, "A2", workspace_id="personal")
    sub = await make(app_key, "A1 sub", parent_id=a1)
    k1 = await make(plain, "K1")
    old = [await make(plain, f"Old {i}") for i in range(3)]
    mine, trashed = str(uuid.uuid4()), await make(plain, "Trashed")
    await loft.push(_page_change(mine, title="Mine"))
    await loft.call(plain, "delete_page", page_id=trashed)
    await _forget_keys(session_factory, "Old 0", "Old 1", "Old 2")

    url = "/api/v1/collections/suggestions"
    groups = (await loft.http.get(url, headers=loft.headers)).json()["groups"]
    assert [(g["basis"], g["app_name"], g["key_name"]) for g in groups] == [
        ("app", "Hookmill", "Drafts"), ("key", None, "Claude laptop"), ("unknown", None, None),
    ]
    assert [[p["id"] for p in g["pages"]] for g in groups] == [[a1, a2], [k1], old]
    assert groups[0]["pages"][0]["sub_pages"] == 1 and "can't know which app" in groups[2]["note"]
    assert mine not in str(groups) and trashed not in str(groups)
    assert await loft.spaces() == {}  # asking changes nothing

    before = await _fingerprint(session_factory)
    r = await loft.http.post(f"{url}/move", json={"page_ids": [a1, old[1]], "app_name": "Hookmill"}, headers=loft.headers)
    done = r.json()
    assert r.status_code == 200 and done["created"] is True and done["workspace"]["kind"] == "app"
    home = done["workspace"]["id"]
    after = await _fingerprint(session_factory)
    changed = {str(x[0]) for x, y in zip(before, after, strict=True) if x != y}
    assert changed == {a1, old[1]}
    assert (await loft.page(a1))["workspace_id"] == home
    assert (await loft.page(a1))["updated_at"] == next(p for p in groups[0]["pages"] if p["id"] == a1)["updated_at"]
    assert (await loft.spaces())["Hookmill"]["page_count"] == 3  # the sub-page came along

    # A list that no longer fits moves nothing at all.
    for ids in ([a2, a1], [a2, sub], [a2, trashed], [a2, str(uuid.uuid4())]):
        r = await loft.http.post(f"{url}/move", json={"page_ids": ids, "collection": home}, headers=loft.headers)
        assert r.status_code == 409 and "Nothing was moved" in r.json()["error"]["message"]
    assert await _fingerprint(session_factory) == after
    for body in ({"page_ids": [a2]}, {"page_ids": [a2], "app_name": "x", "collection": "y"}, {"page_ids": [], "app_name": "x"}, {"page_ids": [a2], "collection": "personal"}):
        assert (await loft.http.post(f"{url}/move", json=body, headers=loft.headers)).status_code == 422

    r = await loft.http.post(f"{url}/undo", json={"workspace_id": home, "created": True, "moved": done["moved"]}, headers=loft.headers)
    assert r.json() == {"returned": 2, "left": 0}
    assert await _fingerprint(session_factory) == before and await loft.spaces() == {}

    # Undo leaves alone what went elsewhere since, and a collection that has other pages.
    done = (await loft.http.post(f"{url}/move", json={"page_ids": [a1, a2], "app_name": "Hookmill"}, headers=loft.headers)).json()
    home = done["workspace"]["id"]
    await make(app_key, "New one")
    await loft.call(plain, "move_page", page_id=a2, workspace_id="personal")
    r = await loft.http.post(f"{url}/undo", json={"workspace_id": home, "created": True, "moved": done["moved"]}, headers=loft.headers)
    assert r.json() == {"returned": 1, "left": 1}
    assert (await loft.spaces())["Hookmill"]["page_count"] == 1

    # For the person, not for an agent; and never across accounts.
    agent = {"Authorization": f"Bearer {plain}"}
    assert (await loft.http.get(url, headers=agent)).status_code == 403
    assert (await loft.http.post(f"{url}/move", json={"page_ids": [a2], "app_name": "x"}, headers=agent)).status_code == 403
    other, _ = await _register(loft.http, "mallory")
    them = {"Authorization": f"Bearer {other}"}
    assert (await loft.http.get(url, headers=them)).json() == {"groups": []}
    assert (await loft.http.post(f"{url}/move", json={"page_ids": [a2], "app_name": "x"}, headers=them)).status_code == 409
    assert (await loft.http.post(f"{url}/undo", json={"workspace_id": home, "created": True, "moved": [{"id": a1, "sort_order": 1}]}, headers=them)).json() == {"returned": 0, "left": 1}
