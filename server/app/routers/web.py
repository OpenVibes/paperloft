"""The web app at /app/ and the small front page at /. Plain files, no build step."""

from __future__ import annotations

from pathlib import Path

from fastapi import FastAPI
from fastapi.responses import FileResponse, RedirectResponse
from starlette.responses import Response
from starlette.staticfiles import StaticFiles
from starlette.types import Scope

WEB_DIR = Path(__file__).resolve().parent.parent / "web"

HEADERS = {
    # Always ask whether a file changed, so a deploy is live on the next load.
    "Cache-Control": "no-cache",
    "X-Content-Type-Options": "nosniff",
    "Referrer-Policy": "no-referrer",
    "Content-Security-Policy": (
        "default-src 'self'; img-src 'self' https: http: data: blob:; "
        "style-src 'self' 'unsafe-inline'; frame-src 'self' blob:; object-src 'none'; "
        "base-uri 'self'; form-action 'self'; frame-ancestors 'self'"
    ),
}


class WebFiles(StaticFiles):
    async def get_response(self, path: str, scope: Scope) -> Response:
        response = await super().get_response(path, scope)
        response.headers.update(HEADERS)
        return response


def mount_web(app: FastAPI) -> None:
    @app.get("/", include_in_schema=False)
    async def front_page() -> FileResponse:
        return FileResponse(WEB_DIR / "landing.html", headers=HEADERS)

    @app.get("/favicon.ico", include_in_schema=False)
    async def favicon() -> FileResponse:
        return FileResponse(WEB_DIR / "app" / "img" / "icon-64.png", headers=HEADERS)

    @app.get("/api/docs", include_in_schema=False)
    async def api_docs() -> RedirectResponse:
        return RedirectResponse("/docs")

    app.mount("/app", WebFiles(directory=WEB_DIR / "app", html=True), name="web")
