from __future__ import annotations

import base64
import io
import shutil
import uuid
from collections.abc import Callable
from pathlib import Path

import httpx
import pytest
from httpx import ASGITransport, AsyncClient
from mcp import ClientSession
from mcp.client.streamable_http import streamable_http_client
from PIL import Image, ImageDraw, ImageFont
from sqlalchemy.ext.asyncio import AsyncEngine, AsyncSession, async_sessionmaker

from app.config import Settings
from app.main import create_app
from app.services.files import sniff_mime, tidy_text

HAS_TESSERACT = shutil.which("tesseract") is not None
needs_ocr = pytest.mark.skipif(not HAS_TESSERACT, reason="tesseract is not installed")


async def _register(client: AsyncClient, username: str) -> dict[str, str]:
    resp = await client.post(
        "/api/v1/auth/register",
        json={"username": username, "password": "password123", "device_name": "Mac"},
    )
    assert resp.status_code == 201
    return {"Authorization": f"Bearer {resp.json()['access_token']}"}


def _text_png(lines: list[str]) -> bytes:
    img = Image.new("RGB", (1400, 120 + 90 * len(lines)), "white")
    draw = ImageDraw.Draw(img)
    font = ImageFont.load_default(size=56)
    for i, line in enumerate(lines):
        draw.text((60, 60 + 90 * i), line, fill="black", font=font)
    buf = io.BytesIO()
    img.save(buf, "PNG")
    return buf.getvalue()


def _text_pdf(text: str) -> bytes:
    """A one-page PDF with a real text layer (Helvetica)."""
    stream = f"BT /F1 24 Tf 72 700 Td ({text}) Tj ET".encode()
    objs = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R "
        b"/Resources << /Font << /F1 5 0 R >> >> >>",
        b"<< /Length " + str(len(stream)).encode() + b" >>\nstream\n" + stream + b"\nendstream",
        b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    ]
    out = bytearray(b"%PDF-1.4\n")
    offsets = []
    for i, body in enumerate(objs, start=1):
        offsets.append(len(out))
        out += f"{i} 0 obj\n".encode() + body + b"\nendobj\n"
    xref = len(out)
    out += f"xref\n0 {len(objs) + 1}\n0000000000 65535 f \n".encode()
    for off in offsets:
        out += f"{off:010d} 00000 n \n".encode()
    out += f"trailer\n<< /Size {len(objs) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()
    return bytes(out)


def _scanned_pdf(lines: list[str]) -> bytes:
    """A PDF with only a picture of text (no text layer), like a scan."""
    img = Image.open(io.BytesIO(_text_png(lines)))
    buf = io.BytesIO()
    img.save(buf, "PDF", resolution=150)
    return buf.getvalue()


def test_sniff_and_tidy() -> None:
    assert sniff_mime(b"%PDF-1.7 ...") == "application/pdf"
    assert sniff_mime(_text_png(["x"])) == "image/png"
    assert sniff_mime(b"hello world") is None
    assert tidy_text("  # Title\r\n• one\n• two\n\n\n\n```x\n") == "Title\n- one\n- two\n\n​```x\n"
    assert tidy_text("   \n\n") == ""


async def test_upload_download_and_isolation(
    make_client: Callable[..., AsyncClient], tmp_path: Path
) -> None:
    client = make_client(files_dir=str(tmp_path))
    h_a = await _register(client, "alice")
    h_b = await _register(client, "bob")
    png = _text_png(["Hello"])

    resp = await client.post(
        "/api/v1/files", headers=h_a, files={"file": ("../My [photo].png", png, "text/plain")}
    )
    assert resp.status_code == 201, resp.text
    f = resp.json()["file"]
    assert f["mime_type"] == "image/png"
    assert f["size"] == len(png)
    assert f["filename"] == "My (photo).png"
    assert f["url"] == f"nsfile://{f['id']}"
    assert f["markdown"] == f"![My (photo)](nsfile://{f['id']})"

    got = await client.get(f"/api/v1/files/{f['id']}", headers=h_a)
    assert got.status_code == 200
    assert got.content == png
    assert got.headers["content-type"] == "image/png"
    assert "immutable" in got.headers["cache-control"]

    assert (await client.get(f"/api/v1/files/{f['id']}", headers=h_b)).status_code == 404
    assert (await client.get(f"/api/v1/files/{f['id']}")).status_code == 401
    assert (await client.get(f"/api/v1/files/{uuid.uuid4()}", headers=h_a)).status_code == 404

    pdf = _text_pdf("Hi")
    resp = await client.post("/api/v1/files", headers=h_a, files={"file": ("doc.pdf", pdf)})
    assert resp.status_code == 201
    assert resp.json()["file"]["markdown"].startswith("[📄 doc.pdf](nsfile://")

    bad = await client.post("/api/v1/files", headers=h_a, files={"file": ("a.exe", b"MZ\x90\x00hi")})
    assert bad.status_code == 400
    assert bad.json()["error"]["code"] == "invalid_request"
    empty = await client.post("/api/v1/files", headers=h_a, files={"file": ("a.png", b"")})
    assert empty.status_code == 400


async def test_upload_size_limit(make_client: Callable[..., AsyncClient], tmp_path: Path) -> None:
    client = make_client(files_dir=str(tmp_path), max_upload_bytes=2048)
    h = await _register(client, "alice")
    big = b"%PDF-1.4\n" + b"0" * 4096
    resp = await client.post("/api/v1/files", headers=h, files={"file": ("big.pdf", big)})
    assert resp.status_code == 413
    resp = await client.post("/api/v1/import/text", headers=h, files={"file": ("big.pdf", big)})
    assert resp.status_code == 413


async def test_import_text_pdf_layer(make_client: Callable[..., AsyncClient], tmp_path: Path) -> None:
    client = make_client(files_dir=str(tmp_path))
    h = await _register(client, "alice")
    resp = await client.post(
        "/api/v1/import/text", headers=h, files={"file": ("a.pdf", _text_pdf("Quarterly budget review"))}
    )
    assert resp.status_code == 200, resp.text
    body = resp.json()
    assert body["method"] == "text_layer"
    assert body["pages"] == 1 and body["ocr_pages"] == 0
    assert "Quarterly budget review" in body["text"]
    assert body["chars"] == len(body["text"])

    # neither / both inputs
    assert (await client.post("/api/v1/import/text", headers=h)).status_code == 422
    junk = await client.post("/api/v1/import/text", headers=h, files={"file": ("a.txt", b"plain text")})
    assert junk.status_code == 400


@needs_ocr
async def test_import_text_ocr_image_scan_and_file_id(
    make_client: Callable[..., AsyncClient], tmp_path: Path
) -> None:
    client = make_client(files_dir=str(tmp_path))
    h = await _register(client, "alice")
    lines = ["Meeting notes", "Ship the server release"]

    resp = await client.post("/api/v1/import/text", headers=h, files={"file": ("n.png", _text_png(lines))})
    assert resp.status_code == 200, resp.text
    body = resp.json()
    assert body["method"] == "ocr"
    assert "Meeting notes" in body["text"]
    assert "server release" in body["text"]

    resp = await client.post("/api/v1/import/text", headers=h, files={"file": ("s.pdf", _scanned_pdf(lines))})
    assert resp.status_code == 200, resp.text
    assert resp.json()["method"] == "ocr"
    assert "Meeting notes" in resp.json()["text"]

    up = await client.post("/api/v1/files", headers=h, files={"file": ("n.png", _text_png(lines))})
    fid = up.json()["file"]["id"]
    resp = await client.post("/api/v1/import/text", headers=h, data={"file_id": fid})
    assert resp.status_code == 200
    assert "Meeting notes" in resp.json()["text"]
    h_b = await _register(client, "bob")
    assert (await client.post("/api/v1/import/text", headers=h_b, data={"file_id": fid})).status_code == 404


async def test_mcp_upload_and_import(
    db_engine: AsyncEngine,
    session_factory: async_sessionmaker[AsyncSession],
    make_settings: Callable[..., Settings],
    tmp_path: Path,
) -> None:
    cfg = make_settings(files_dir=str(tmp_path))
    app = create_app(cfg)
    app.state.db_engine = db_engine
    app.state.session_factory = session_factory
    app.state.disable_background_worker = True
    app.state.semantic_checked = True

    async with app.router.lifespan_context(app):
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://testserver") as rest:
            h = await _register(rest, "alice")
            tok = (await rest.post("/api/v1/tokens", json={"name": "agent"}, headers=h)).json()["token"]

        async with httpx.AsyncClient(
            transport=ASGITransport(app=app),
            base_url="http://testserver",
            headers={"Authorization": f"Bearer {tok}"},
        ) as mcp_http:
            async with streamable_http_client("http://testserver/mcp", http_client=mcp_http) as (r, w, _):
                async with ClientSession(r, w) as s:
                    await s.initialize()
                    created = await s.call_tool("create_page", arguments={"title": "Inbox"})
                    page_id = created.content[0].text.split("id: `")[1].split("`")[0]

                    pdf_b64 = base64.b64encode(_text_pdf("Invoice total 42")).decode()
                    up = await s.call_tool(
                        "upload_file",
                        arguments={"filename": "invoice.pdf", "content_base64": pdf_b64, "page_id": page_id},
                    )
                    assert not up.isError, up.content
                    text = up.content[0].text
                    fid = text.split("file_id: `")[1].split("`")[0]
                    assert "[📄 invoice.pdf](nsfile://" in text

                    imp = await s.call_tool("import_text", arguments={"file_id": f"nsfile://{fid}"})
                    assert not imp.isError
                    assert "Invoice total 42" in imp.content[0].text

                    imp2 = await s.call_tool(
                        "import_text", arguments={"content_base64": pdf_b64, "page_id": page_id}
                    )
                    assert not imp2.isError

                    page = await s.call_tool("read_page", arguments={"page_id": page_id})
                    body = page.content[0].text
                    assert f"[📄 invoice.pdf](nsfile://{fid})" in body
                    assert "Invoice total 42" in body

                    none = await s.call_tool("get_note_taste", arguments={})
                    assert "has not written" in none.content[0].text
                    saved = await s.call_tool("update_note_taste", arguments={"taste": "Terse bullets."})
                    assert not saved.isError
                    got = await s.call_tool("get_note_taste", arguments={})
                    assert "Terse bullets." in got.content[0].text

                    # A normal paper is larger than the MCP library's own 4 MB limit.
                    big = base64.b64encode(_text_pdf("Big") + b"\n%" + b"0" * (6 * 1024 * 1024)).decode()
                    up_big = await s.call_tool("upload_file", arguments={"filename": "big.pdf", "content_base64": big})
                    assert not up_big.isError and "[📄 big.pdf](nsfile://" in up_big.content[0].text

                    bad = await s.call_tool("import_text", arguments={})
                    assert bad.isError
                    bad64 = await s.call_tool(
                        "upload_file", arguments={"filename": "x.png", "content_base64": "@@@"}
                    )
                    assert bad64.isError
