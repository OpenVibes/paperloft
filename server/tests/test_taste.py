from __future__ import annotations

from collections.abc import Callable

from httpx import AsyncClient

from app.services.taste import prompt_section


async def _register(client: AsyncClient, username: str) -> dict[str, str]:
    resp = await client.post(
        "/api/v1/auth/register",
        json={"username": username, "password": "password123", "device_name": "Mac"},
    )
    assert resp.status_code == 201
    return {"Authorization": f"Bearer {resp.json()['access_token']}"}


async def test_taste_roundtrip_and_isolation(client: AsyncClient) -> None:
    h_a = await _register(client, "alice")
    h_b = await _register(client, "bob")

    got = await client.get("/api/v1/me/taste", headers=h_a)
    assert got.status_code == 200
    assert got.json() == {"taste": "", "updated_at": None}

    put = await client.put(
        "/api/v1/me/taste", headers=h_a, json={"taste": "  Short bullets.\r\nNo emojis.  "}
    )
    assert put.status_code == 200
    assert put.json()["taste"] == "Short bullets.\nNo emojis.\n"
    assert put.json()["updated_at"].endswith("Z")

    assert (await client.get("/api/v1/me/taste", headers=h_a)).json()["taste"] == "Short bullets.\nNo emojis.\n"
    assert (await client.get("/api/v1/me/taste", headers=h_b)).json()["taste"] == ""
    assert (await client.get("/api/v1/me/taste")).status_code == 401

    too_long = await client.put("/api/v1/me/taste", headers=h_a, json={"taste": "x" * 20001})
    assert too_long.status_code == 422


def test_prompt_section() -> None:
    assert prompt_section("   ") == ""
    sec = prompt_section("Use headings.")
    assert "<note_taste>\nUse headings.\n</note_taste>" in sec
