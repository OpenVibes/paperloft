"""Uploaded files (images and PDFs) and text import from them (PDF text layer, then OCR).

Files are stored on disk at ``<files_dir>/<user_id>/<file_id>``, with a row in ``files`` holding
the name, type, size and hash. Pages refer to them in Markdown as ``nsfile://<file_id>``:
``![name](nsfile://<id>)`` for an image, ``[📄 name](nsfile://<id>)`` for a PDF.

Text import: a PDF page with a text layer is read directly; a page without one (a scan) and every
image go through Tesseract. The work runs in a thread so the event loop stays free.
"""
from __future__ import annotations

import asyncio
import hashlib
import io
import os
import re
import subprocess
import tempfile
import unicodedata
import uuid
from dataclasses import dataclass
from pathlib import Path

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.config import Settings
from app.errors import AppError
from app.models import StoredFile
from app.schemas import now_utc_ms

IMAGE_TYPES = {
    "image/png": ".png",
    "image/jpeg": ".jpg",
    "image/gif": ".gif",
    "image/webp": ".webp",
    "image/tiff": ".tiff",
    "image/bmp": ".bmp",
}
PDF_TYPE = "application/pdf"


def sniff_mime(data: bytes) -> str | None:
    """Detect the file type from its first bytes (the client's claimed type is not trusted)."""
    if data.startswith(b"%PDF-"):
        return PDF_TYPE
    if data.startswith(b"\x89PNG\r\n\x1a\n"):
        return "image/png"
    if data.startswith(b"\xff\xd8\xff"):
        return "image/jpeg"
    if data[:6] in (b"GIF87a", b"GIF89a"):
        return "image/gif"
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "image/webp"
    if data[:4] in (b"II*\x00", b"MM\x00*"):
        return "image/tiff"
    if data[:2] == b"BM":
        return "image/bmp"
    return None


def clean_filename(name: str | None, mime: str) -> str:
    base = os.path.basename((name or "").replace("\\", "/")).strip()
    base = "".join(ch for ch in base if unicodedata.category(ch)[0] != "C")
    base = base.replace("[", "(").replace("]", ")")[:200]
    if not base:
        base = "image" + IMAGE_TYPES.get(mime, "") if mime != PDF_TYPE else "document.pdf"
    return base


def file_url(file_id: uuid.UUID) -> str:
    return f"nsfile://{file_id}"


def markdown_for(f: StoredFile) -> str:
    """The Markdown line a client inserts to show this file in a page."""
    if f.mime_type == PDF_TYPE:
        return f"[📄 {f.filename}]({file_url(f.id)})"
    alt = re.sub(r"\.[A-Za-z0-9]{2,5}$", "", f.filename) or "image"
    return f"![{alt}]({file_url(f.id)})"


def _path_for(settings: Settings, user_id: uuid.UUID, file_id: uuid.UUID) -> Path:
    return Path(settings.files_dir) / str(user_id) / str(file_id)


async def save_upload(
    session: AsyncSession,
    *,
    settings: Settings,
    user_id: uuid.UUID,
    data: bytes,
    filename: str | None,
) -> StoredFile:
    if not data:
        raise AppError(400, "invalid_request", "The file is empty.")
    if len(data) > settings.max_upload_bytes:
        mb = settings.max_upload_bytes // (1024 * 1024)
        raise AppError(413, "payload_too_large", f"Files can be at most {mb} MB.")
    mime = sniff_mime(data)
    if mime is None:
        raise AppError(
            400,
            "invalid_request",
            "Only images (PNG, JPEG, GIF, WebP, TIFF, BMP) and PDF files can be uploaded.",
        )

    row = StoredFile(
        id=uuid.uuid4(),
        user_id=user_id,
        filename=clean_filename(filename, mime),
        mime_type=mime,
        size=len(data),
        sha256=hashlib.sha256(data).hexdigest(),
        created_at=now_utc_ms(),
    )
    path = _path_for(settings, user_id, row.id)

    def _write() -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp = path.with_suffix(".part")
        tmp.write_bytes(data)
        os.replace(tmp, path)

    await asyncio.to_thread(_write)
    session.add(row)
    await session.flush()
    return row


async def get_file(
    session: AsyncSession, *, user_id: uuid.UUID, file_id: uuid.UUID
) -> StoredFile:
    row = await session.scalar(
        select(StoredFile).where(StoredFile.id == file_id, StoredFile.user_id == user_id)
    )
    if row is None:
        raise AppError(404, "not_found", "File not found.")
    return row


async def read_bytes(settings: Settings, row: StoredFile) -> bytes:
    path = _path_for(settings, row.user_id, row.id)
    try:
        return await asyncio.to_thread(path.read_bytes)
    except FileNotFoundError as exc:
        raise AppError(404, "not_found", "The file's data is missing on the server.") from exc


# ---------------------------------------------------------------------------- text import


@dataclass
class ImportResult:
    text: str
    method: str  # "text_layer" | "ocr" | "mixed"
    pages: int
    ocr_pages: int


_ocr_semaphores: dict[int, asyncio.Semaphore] = {}


def _semaphore(n: int) -> asyncio.Semaphore:
    sem = _ocr_semaphores.get(n)
    if sem is None:
        sem = asyncio.Semaphore(n)
        _ocr_semaphores[n] = sem
    return sem


async def extract_text(settings: Settings, data: bytes, mime: str | None = None) -> ImportResult:
    """Pull text out of an image or PDF. Raises AppError for unsupported or unreadable files."""
    mime = mime or sniff_mime(data)
    if mime is None:
        raise AppError(
            400,
            "invalid_request",
            "Text can be imported only from images (PNG, JPEG, GIF, WebP, TIFF, BMP) and PDF files.",
        )
    async with _semaphore(settings.ocr_concurrency):
        if mime == PDF_TYPE:
            return await asyncio.to_thread(_pdf_text, settings, data)
        text = await asyncio.to_thread(_image_text, settings, data)
        return ImportResult(text=text, method="ocr", pages=1, ocr_pages=1)


def _tesseract(settings: Settings, image) -> str:  # image: PIL.Image.Image
    with tempfile.TemporaryDirectory() as tmp:
        src = os.path.join(tmp, "in.png")
        image.save(src)
        try:
            proc = subprocess.run(
                ["tesseract", src, "stdout", "-l", settings.ocr_languages, "--psm", "3"],
                capture_output=True,
                timeout=180,
            )
        except FileNotFoundError as exc:
            raise AppError(503, "ocr_unavailable", "OCR is not installed on the server (tesseract).") from exc
        except subprocess.TimeoutExpired as exc:
            raise AppError(503, "ocr_unavailable", "OCR took too long on this image.") from exc
        if proc.returncode != 0:
            msg = proc.stderr.decode("utf-8", "replace").strip().splitlines()
            raise AppError(503, "ocr_unavailable", "OCR failed: " + (msg[-1] if msg else "unknown error"))
        return proc.stdout.decode("utf-8", "replace")


def _prepare(image):
    from PIL import Image, ImageOps, ImageStat

    image = ImageOps.exif_transpose(image)
    if image.mode in ("RGBA", "LA", "P"):
        image = image.convert("RGBA")
        bg = Image.new("RGB", image.size, (255, 255, 255))
        bg.paste(image, mask=image.split()[-1])
        image = bg
    image = image.convert("L")
    # Light text on a dark background (dark-mode screenshots) reads far better inverted.
    if ImageStat.Stat(image).mean[0] < 110:
        image = ImageOps.invert(image)
    # Tesseract reads best with text around 30 px high; small screenshots and photos get upscaled.
    w, h = image.size
    if max(w, h) < 1600:
        scale = min(3.0, 1600 / max(w, h, 1))
        image = image.resize((int(w * scale), int(h * scale)), resample=3)
    return image


def _image_text(settings: Settings, data: bytes) -> str:
    from PIL import Image, UnidentifiedImageError

    try:
        image = Image.open(io.BytesIO(data))
        image.seek(0)
        image.load()
    except (UnidentifiedImageError, OSError) as exc:
        raise AppError(400, "invalid_request", "The image could not be read.") from exc
    return tidy_text(_tesseract(settings, _prepare(image)))


def _pdf_text(settings: Settings, data: bytes) -> ImportResult:
    import pypdfium2 as pdfium

    try:
        pdf = pdfium.PdfDocument(data)
    except pdfium.PdfiumError as exc:
        raise AppError(400, "invalid_request", "The PDF could not be opened (damaged or password protected).") from exc
    try:
        total = len(pdf)
        if total > settings.ocr_max_pdf_pages:
            raise AppError(
                413,
                "payload_too_large",
                f"The PDF has {total} pages; text import reads at most {settings.ocr_max_pdf_pages}.",
            )
        parts: list[str] = []
        ocr_pages = 0
        for i in range(total):
            page = pdf[i]
            textpage = page.get_textpage()
            layer = textpage.get_text_range() or ""
            textpage.close()
            if len(re.sub(r"\s", "", layer)) >= 20:
                parts.append(tidy_text(layer))
            else:
                image = page.render(scale=300 / 72, grayscale=True).to_pil()
                parts.append(tidy_text(_tesseract(settings, _prepare(image))))
                ocr_pages += 1
            page.close()
    finally:
        pdf.close()

    if ocr_pages == 0:
        method = "text_layer"
    elif ocr_pages == total:
        method = "ocr"
    else:
        method = "mixed"
    text = "\n\n".join(p for p in parts if p)
    return ImportResult(text=text, method=method, pages=total, ocr_pages=ocr_pages)


_BULLET_RE = re.compile(r"^[•●▪◦·∙‣⁃]\s*")


def tidy_text(raw: str) -> str:
    """Turn raw extracted text into note Markdown: paragraphs split by blank lines, line breaks kept,
    bullets as `- `, no stray whitespace or control characters, and nothing that would open a code
    fence or turn a line into a heading by accident."""
    raw = raw.replace("\r\n", "\n").replace("\r", "\n").replace("\f", "\n\n").replace("­", "")
    raw = "".join(ch for ch in raw if ch in "\n\t" or unicodedata.category(ch)[0] != "C")
    out: list[str] = []
    for line in raw.split("\n"):
        line = re.sub(r"[ \t ]+", " ", line).strip()
        if line:
            line = _BULLET_RE.sub("- ", line)
            if line.startswith("```") or line.startswith("~~~"):
                line = "​" + line
            elif re.match(r"^#{1,6}(\s|$)", line):
                line = line.lstrip("#").strip() or line
        out.append(line)
    text = "\n".join(out)
    text = re.sub(r"\n{3,}", "\n\n", text).strip()
    return text + "\n" if text else ""
