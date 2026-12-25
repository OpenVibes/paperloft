from __future__ import annotations

from collections.abc import Callable

from httpx import AsyncClient
from sqlalchemy import select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.models import User, WebSession

W = {"X-Paperloft": "1"}
PW = "a-good-password"


async def _owner(c: AsyncClient, username: str = "owner") -> dict:
    r = await c.post(
        "/api/v1/web/register",
        json={"username": username, "password": PW, "display_name": "Olive", "device_name": "Browser"},
    )
    assert r.status_code == 201, r.text
    return r.json()["user"]


async def _app_login(c: AsyncClient, username: str = "owner", password: str = PW) -> dict:
    r = await c.post(
        "/api/v1/auth/login",
        json={"username": username, "password": password, "device_name": "Mac"},
    )
    assert r.status_code == 200, r.text
    return r.json()


def _bearer(body: dict) -> dict:
    return {"Authorization": f"Bearer {body['access_token']}"}


async def test_browser_sign_in_uses_an_httponly_cookie(
    make_client: Callable[..., AsyncClient], db_session: AsyncSession
) -> None:
    async with make_client(allow_registration=False) as c:
        assert (await c.get("/api/v1/auth/status")).json()["registration"] == "first"
        user = await _owner(c)
        assert user["is_owner"] is True and user["display_name"] == "Olive"
        status = (await c.get("/api/v1/auth/status")).json()
        assert status["registration"] == "invite" and status["password_min"] == 8

        me = await c.get("/api/v1/web/me")
        cookie = me.headers["set-cookie"].lower()
        assert "httponly" in cookie and "samesite=strict" in cookie and "nss_" in cookie
        raw = c.cookies["paperloft_session"]
        assert raw not in (await db_session.scalars(select(WebSession.token_hash))).all()

        # Reads work with the cookie alone, writes need the header too.
        assert (await c.get("/api/v1/sync/pull?since=0")).status_code == 200
        r = await c.post("/api/v1/tokens", json={"name": "x"})
        assert r.status_code == 403
        assert (await c.post("/api/v1/tokens", json={"name": "x"}, headers=W)).status_code == 201

        assert (await c.post("/api/v1/web/logout")).status_code == 204
        c.cookies.set("paperloft_session", raw)
        assert (await c.get("/api/v1/web/me")).status_code == 401


async def test_another_app_on_the_same_host_gets_no_credentialed_access(client: AsyncClient) -> None:
    await _owner(client)
    r = await client.options(
        "/api/v1/tokens",
        headers={
            "Origin": "http://testserver:9999",
            "Access-Control-Request-Method": "POST",
            "Access-Control-Request-Headers": "x-paperloft",
        },
    )
    assert "access-control-allow-credentials" not in r.headers


async def test_invite_link_works_once(make_client: Callable[..., AsyncClient]) -> None:
    async with make_client(allow_registration=False) as c, make_client(allow_registration=False) as g:
        await _owner(c)
        r = await c.post("/api/v1/invites", json={"note": "Sam"}, headers=W)
        assert r.status_code == 201
        code = r.json()["code"]
        listed = (await c.get("/api/v1/invites")).json()["links"]
        assert [x["note"] for x in listed] == ["Sam"] and listed[0]["code"] is None

        body = {"username": "sam", "password": PW}
        assert (await g.post("/api/v1/web/register", json=body)).status_code == 403
        assert (await g.post("/api/v1/auth/links/check", json={"code": code, "kind": "invite"})).status_code == 200
        assert (await g.post("/api/v1/auth/links/check", json={"code": code, "kind": "reset"})).status_code == 403
        r = await g.post("/api/v1/web/register", json={**body, "invite": code})
        assert r.status_code == 201 and r.json()["user"]["is_owner"] is False
        r = await g.post("/api/v1/web/register", json={"username": "two", "password": PW, "invite": code})
        assert r.status_code == 403 and r.json()["error"]["code"] == "link_invalid"

        # Accounts are separate, and a member cannot manage people.
        assert (await g.get("/api/v1/people")).status_code == 403
        assert (await g.post("/api/v1/invites", json={}, headers=W)).status_code == 403
        assert {p["username"] for p in (await c.get("/api/v1/people")).json()["people"]} == {"owner", "sam"}


async def test_a_taken_username_does_not_burn_the_invite(make_client: Callable[..., AsyncClient]) -> None:
    async with make_client(allow_registration=False) as c, make_client(allow_registration=False) as g:
        await _owner(c)
        code = (await c.post("/api/v1/invites", json={}, headers=W)).json()["code"]
        r = await g.post("/api/v1/web/register", json={"username": "owner", "password": PW, "invite": code})
        assert r.status_code == 409
        r = await g.post("/api/v1/web/register", json={"username": "sam", "password": PW, "invite": code})
        assert r.status_code == 201


async def test_devices_can_be_signed_out_at_once(client: AsyncClient) -> None:
    await _owner(client)
    mac = await _app_login(client)
    assert (await client.get("/api/v1/me", headers=_bearer(mac))).status_code == 200
    devices = (await client.get("/api/v1/me/devices")).json()["devices"]
    assert [(d["kind"], d["current"]) for d in devices] == [("web", True), ("app", False)]

    r = await client.delete(f"/api/v1/me/devices/{devices[1]['id']}", headers=W)
    assert r.status_code == 204
    # The access token dies with the device, not an hour later.
    assert (await client.get("/api/v1/me", headers=_bearer(mac))).status_code == 401
    r = await client.post("/api/v1/auth/refresh", json={"refresh_token": mac["refresh_token"]})
    assert r.status_code == 401
    assert (await client.delete(f"/api/v1/me/devices/{devices[1]['id']}", headers=W)).status_code == 404


async def test_a_refreshed_device_stays_one_device(client: AsyncClient) -> None:
    await _owner(client)
    mac = await _app_login(client)
    r = await client.post("/api/v1/auth/refresh", json={"refresh_token": mac["refresh_token"]})
    assert (await client.get("/api/v1/me", headers=_bearer(r.json()))).status_code == 200
    assert (await client.get("/api/v1/me", headers=_bearer(mac))).status_code == 200
    devices = (await client.get("/api/v1/me/devices")).json()["devices"]
    assert len([d for d in devices if d["kind"] == "app"]) == 1


async def test_changing_the_password_signs_the_others_out(client: AsyncClient) -> None:
    await _owner(client)
    mac = await _app_login(client)
    token = (await client.post("/api/v1/tokens", json={"name": "AI"}, headers=W)).json()["token"]
    bad = await client.post(
        "/api/v1/me/password",
        json={"current_password": "nope", "new_password": "another-password"},
        headers=W,
    )
    assert bad.status_code == 403 and bad.json()["error"]["code"] == "wrong_password"
    r = await client.post(
        "/api/v1/me/password",
        json={"current_password": PW, "new_password": "another-password"},
        headers=W,
    )
    assert r.status_code == 204
    assert (await client.get("/api/v1/web/me")).status_code == 200
    assert (await client.get("/api/v1/me", headers=_bearer(mac))).status_code == 401
    await _app_login(client, password="another-password")
    # AI tokens keep working until revoked, unless "sign out everywhere" includes them.
    ai = {"Authorization": f"Bearer {token}"}
    assert (await client.get("/api/v1/me", headers=ai)).status_code == 200
    assert (await client.get("/api/v1/me/devices", headers=ai)).status_code == 403
    r = await client.delete("/api/v1/me/devices?include_tokens=true", headers=W)
    assert r.status_code == 204
    assert (await client.get("/api/v1/me", headers=ai)).status_code == 401


async def test_owner_turns_an_account_off_and_resets_a_password(
    make_client: Callable[..., AsyncClient],
) -> None:
    async with make_client() as c, make_client() as g:
        owner = await _owner(c)
        sam = (await g.post("/api/v1/web/register", json={"username": "sam", "password": PW})).json()["user"]
        assert (
            await c.patch(f"/api/v1/people/{owner['id']}", json={"disabled": True}, headers=W)
        ).status_code == 400

        assert (
            await c.patch(f"/api/v1/people/{sam['id']}", json={"disabled": True}, headers=W)
        ).status_code == 204
        assert (await g.get("/api/v1/web/me")).status_code == 401
        r = await g.post("/api/v1/web/login", json={"username": "sam", "password": PW})
        assert r.status_code == 403 and r.json()["error"]["code"] == "account_disabled"
        await c.patch(f"/api/v1/people/{sam['id']}", json={"disabled": False}, headers=W)

        code = (await c.post(f"/api/v1/people/{sam['id']}/reset-link", headers=W)).json()["code"]
        check = await g.post("/api/v1/auth/links/check", json={"code": code, "kind": "reset"})
        assert check.json()["username"] == "sam"
        r = await g.post("/api/v1/web/reset", json={"code": code, "password": "brand-new-password"})
        assert r.status_code == 200 and (await g.get("/api/v1/web/me")).status_code == 200
        r = await g.post("/api/v1/web/reset", json={"code": code, "password": "brand-new-password"})
        assert r.status_code == 403
        r = await g.post("/api/v1/web/login", json={"username": "sam", "password": PW})
        assert r.status_code == 401


async def test_expired_session_is_refused(client: AsyncClient, db_session: AsyncSession) -> None:
    await _owner(client)
    created = User.created_at
    await db_session.execute(update(WebSession).values(expires_at=select(created).scalar_subquery()))
    await db_session.commit()
    assert (await client.get("/api/v1/web/me")).status_code == 401


async def test_web_pages_are_served(client: AsyncClient) -> None:
    front = await client.get("/")
    assert front.status_code == 200 and "/app/" in front.text
    app = await client.get("/app/")
    assert app.status_code == 200 and "Paperloft" in app.text
    assert "default-src 'self'" in app.headers["content-security-policy"]
    assert (await client.get("/app/../config.py")).status_code == 404
    assert (await client.get("/app/nope.js")).status_code == 404
