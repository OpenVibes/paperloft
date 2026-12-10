from __future__ import annotations

import uuid

from fastapi import APIRouter, Depends, File, Form, UploadFile
from fastapi.responses import Response
from sqlalchemy.ext.asyncio import AsyncSession

from app.config import Settings
from app.db import get_session
from app.deps import get_app_settings, get_current_user
from app.errors import AppError
from app.models import StoredFile, User
from app.schemas import FileOut, FileUploadResponse, TextImportResponse
from app.services import files as files_service

router = APIRouter(prefix="/api/v1", tags=["files"])


def file_out(row: StoredFile) -> FileOut:
    return FileOut(
        id=row.id,
        filename=row.filename,
        mime_type=row.mime_type,
        size=row.size,
        created_at=row.created_at,
        url=files_service.file_url(row.id),
        markdown=files_service.markdown_for(row),
    )


async def _read_upload(upload: UploadFile, settings: Settings) -> bytes:
    data = await upload.read(settings.max_upload_bytes + 1)
    if len(data) > settings.max_upload_bytes:
        mb = settings.max_upload_bytes // (1024 * 1024)
        raise AppError(413, "payload_too_large", f"Files can be at most {mb} MB.")
    return data


@router.post("/files", response_model=FileUploadResponse, status_code=201)
async def upload_file(
    file: UploadFile = File(...),
    current_user: User = Depends(get_current_user),
    settings: Settings = Depends(get_app_settings),
    session: AsyncSession = Depends(get_session),
) -> FileUploadResponse:
    data = await _read_upload(file, settings)
    row = await files_service.save_upload(
        session,
        settings=settings,
        user_id=current_user.id,
        data=data,
        filename=file.filename,
    )
    await session.commit()
    return FileUploadResponse(file=file_out(row))


@router.get("/files/{file_id}")
async def download_file(
    file_id: uuid.UUID,
    current_user: User = Depends(get_current_user),
    settings: Settings = Depends(get_app_settings),
    session: AsyncSession = Depends(get_session),
) -> Response:
    row = await files_service.get_file(session, user_id=current_user.id, file_id=file_id)
    data = await files_service.read_bytes(settings, row)
    ascii_name = row.filename.encode("ascii", "replace").decode().replace('"', "'")
    return Response(
        content=data,
        media_type=row.mime_type,
        headers={
            # Files never change once uploaded, so clients may cache them for good.
            "Cache-Control": "private, max-age=31536000, immutable",
            "ETag": f'"{row.sha256}"',
            "Content-Disposition": f'inline; filename="{ascii_name}"',
            "X-Content-Type-Options": "nosniff",
        },
    )


@router.post("/import/text", response_model=TextImportResponse)
async def import_text(
    file: UploadFile | None = File(default=None),
    file_id: str | None = Form(default=None),
    current_user: User = Depends(get_current_user),
    settings: Settings = Depends(get_app_settings),
    session: AsyncSession = Depends(get_session),
) -> TextImportResponse:
    """Extract the text of an image or PDF (sent as `file`, or an uploaded one by `file_id`).
    Nothing is stored: the client inserts the returned Markdown where it wants."""
    if (file is None) == (file_id is None or file_id == ""):
        raise AppError(422, "invalid_request", "Send exactly one of `file` or `file_id`.")
    if file is not None:
        data = await _read_upload(file, settings)
        mime = None
    else:
        try:
            fid = uuid.UUID(file_id or "")
        except ValueError as exc:
            raise AppError(422, "invalid_request", "file_id must be a valid UUID.") from exc
        row = await files_service.get_file(session, user_id=current_user.id, file_id=fid)
        data = await files_service.read_bytes(settings, row)
        mime = row.mime_type
    result = await files_service.extract_text(settings, data, mime)
    return TextImportResponse(
        text=result.text,
        method=result.method,
        pages=result.pages,
        ocr_pages=result.ocr_pages,
        chars=len(result.text),
    )
