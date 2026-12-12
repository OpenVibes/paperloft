from __future__ import annotations

import uuid
from datetime import datetime, timezone

from httpx import AsyncClient

from tests.test_sync import _page_change, _register, _ts


async def _push(client: AsyncClient, headers: dict, device: str, *changes: dict) -> list[dict]:
    resp = await client.post(
        "/api/v1/sync/push",
        json={"device_id": device, "changes": list(changes)},
        headers=headers,
    )
    assert resp.status_code == 200, resp.text
    return resp.json()["results"]


async def test_cover_round_trip_and_old_clients_keep_it(client: AsyncClient) -> None:
    token, _ = await _register(client, "covers")
    headers = {"Authorization": f"Bearer {token}"}
    dev = str(uuid.uuid4())
    page_id = str(uuid.uuid4())

    ch = _page_change(page_id, title="Trip")
    ch["cover"] = "nsfile://3f1b6a52-0a43-4a4b-9a43-1d1e2f3a4b5c#y=30"
    [res] = await _push(client, headers, dev, ch)
    assert res["status"] == "applied"
    assert res["page"]["cover"] == ch["cover"]

    pulled = (await client.get("/api/v1/sync/pull?since=0", headers=headers)).json()
    assert pulled["pages"][0]["cover"] == ch["cover"]

    # An app from before covers sends no `cover` key: the cover stays.
    old = _page_change(page_id, base_rev=1, title="Trip to Goa")
    assert "cover" not in old
    [res] = await _push(client, headers, dev, old)
    assert res["status"] == "applied"
    assert res["page"]["title"] == "Trip to Goa"
    assert res["page"]["cover"] == ch["cover"]

    # An explicit null (or "") removes it.
    clear = _page_change(page_id, base_rev=2, title="Trip to Goa")
    clear["cover"] = ""
    [res] = await _push(client, headers, dev, clear)
    assert res["page"]["cover"] is None

    listed = (await client.get("/api/v1/pages", headers=headers)).json()["pages"]
    assert listed[0]["cover"] is None


async def test_cover_validation(client: AsyncClient) -> None:
    token, _ = await _register(client, "covers2")
    headers = {"Authorization": f"Bearer {token}"}
    dev = str(uuid.uuid4())
    for bad in ("javascript:alert(1)", "file:///etc/passwd", "preset:a b", "preset:", "nsfile://#y=60", "nsfile://not-a-uuid", "https://", "https://x/" + "a" * 3000):
        ch = _page_change(str(uuid.uuid4()))
        ch["cover"] = bad
        [res] = await _push(client, headers, dev, ch)
        assert res["status"] == "rejected"
        assert res["error"].startswith("invalid_request")
    ok = _page_change(str(uuid.uuid4()))
    ok["cover"] = "preset:a-future-preset"
    [res] = await _push(client, headers, dev, ok)
    assert res["status"] == "applied"


async def test_cover_merges_like_other_fields(client: AsyncClient) -> None:
    token, _ = await _register(client, "covers3")
    headers = {"Authorization": f"Bearer {token}"}
    mac, phone = str(uuid.uuid4()), str(uuid.uuid4())
    page_id = str(uuid.uuid4())
    t0 = _ts(datetime(2026, 12, 1, 10, 0, tzinfo=timezone.utc))
    t1 = _ts(datetime(2026, 12, 1, 10, 5, tzinfo=timezone.utc))
    t2 = _ts(datetime(2026, 12, 1, 10, 6, tzinfo=timezone.utc))

    base = _page_change(page_id, title="Plan", content="a\n", created_at=t0, updated_at=t0)
    base["cover"] = None
    await _push(client, headers, mac, base)

    # Mac adds a cover (rev 2); the phone, still at rev 1, edits the title and content.
    on_mac = _page_change(page_id, base_rev=1, title="Plan", content="a\n", created_at=t0, updated_at=t1)
    on_mac["cover"] = "preset:sea"
    [res] = await _push(client, headers, mac, on_mac)
    assert res["page"]["rev"] == 2

    on_phone = _page_change(page_id, base_rev=1, title="Plan B", content="a\nb\n", created_at=t0, updated_at=t2)
    on_phone["cover"] = None
    [res] = await _push(client, headers, phone, on_phone)
    assert res["status"] == "merged"
    assert res["page"]["title"] == "Plan B"
    assert res["page"]["content"] == "a\nb\n"
    assert res["page"]["cover"] == "preset:sea"
