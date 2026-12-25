from __future__ import annotations

import math
import re
import uuid
from datetime import datetime, timezone
from typing import Annotated, Any, Literal

from pydantic import (
    AfterValidator,
    BaseModel,
    BeforeValidator,
    ConfigDict,
    Field,
    PlainSerializer,
    field_validator,
)

USERNAME_RE = re.compile(r"^[a-z0-9_.-]{3,32}$")


def now_utc_ms() -> datetime:
    dt = datetime.now(timezone.utc)
    return dt.replace(microsecond=(dt.microsecond // 1000) * 1000)


def normalize_utc_ms(dt: datetime) -> datetime:
    if dt.tzinfo is None or dt.utcoffset() is None:
        raise ValueError("Timestamp must include a timezone offset or 'Z'.")
    utc = dt.astimezone(timezone.utc)
    return utc.replace(microsecond=(utc.microsecond // 1000) * 1000)


def _parse_timestamp(value: Any) -> datetime:
    if isinstance(value, datetime):
        return normalize_utc_ms(value)
    if isinstance(value, str):
        text = value.strip()
        if not text:
            raise ValueError("Timestamp cannot be empty.")
        # Require date + time separator ('T' or 't' or space) so pure dates aren't silently coerced.
        if "T" not in text and "t" not in text and " " not in text:
            raise ValueError("Timestamp must be an RFC 3339 date-time.")
        dt = datetime.fromisoformat(text)
        return normalize_utc_ms(dt)
    raise ValueError("Timestamp must be an RFC 3339 string.")


def _serialize_timestamp(dt: datetime) -> str:
    utc = normalize_utc_ms(dt)
    return f"{utc:%Y-%m-%dT%H:%M:%S}.{utc.microsecond // 1000:03d}Z"


UTCTimestamp = Annotated[
    datetime,
    BeforeValidator(_parse_timestamp),
    PlainSerializer(_serialize_timestamp, return_type=str, when_used="json"),
]


def _check_finite_float(value: float) -> float:
    if not math.isfinite(value):
        raise ValueError("sort_order must be a finite number.")
    return value


FiniteFloat = Annotated[float, AfterValidator(_check_finite_float)]


def normalize_username(raw: str) -> str:
    lowered = raw.lower()
    if not USERNAME_RE.fullmatch(lowered):
        raise ValueError(
            "Username must be 3-32 characters matching [a-z0-9_.-]."
        )
    return lowered


PASSWORD_MIN = 8
PASSWORD_MAX = 256


class RegisterRequest(BaseModel):
    username: str
    password: str = Field(..., min_length=PASSWORD_MIN, max_length=PASSWORD_MAX)
    display_name: str | None = Field(default=None, max_length=80)
    invite: str | None = Field(default=None, max_length=200)
    device_name: str = Field(default="Unknown device", min_length=1, max_length=128)

    @field_validator("username")
    @classmethod
    def validate_username(cls, v: str) -> str:
        return normalize_username(v)

    @field_validator("device_name")
    @classmethod
    def validate_device_name(cls, v: str) -> str:
        stripped = v.strip()
        if not stripped:
            raise ValueError("device_name cannot be empty.")
        return stripped


class LoginRequest(BaseModel):
    username: str = Field(..., min_length=1, max_length=64)
    password: str = Field(..., min_length=1, max_length=512)
    device_name: str = Field(default="Unknown device", min_length=1, max_length=128)

    @field_validator("username")
    @classmethod
    def normalize_login_username(cls, v: str) -> str:
        stripped = v.strip().lower()
        if not stripped:
            raise ValueError("username cannot be empty.")
        return stripped

    @field_validator("device_name")
    @classmethod
    def validate_device_name(cls, v: str) -> str:
        stripped = v.strip()
        if not stripped:
            raise ValueError("device_name cannot be empty.")
        return stripped


class RefreshRequest(BaseModel):
    refresh_token: str = Field(..., min_length=1, max_length=512)


class LogoutRequest(BaseModel):
    refresh_token: str = Field(..., min_length=1, max_length=512)


class UserOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    username: str
    created_at: UTCTimestamp
    display_name: str | None = None
    is_owner: bool = False


class AuthResponse(BaseModel):
    user: UserOut
    access_token: str
    refresh_token: str
    expires_in: int


class MeResponse(BaseModel):
    user: UserOut


class AuthStatusResponse(BaseModel):
    # first = no account yet (the next one owns the server), open = anyone, invite = by link only
    registration: Literal["first", "open", "invite"]
    password_min: int
    password_max: int
    version: str


class LinkCheckRequest(BaseModel):
    code: str = Field(..., min_length=1, max_length=200)
    kind: Literal["invite", "reset"]


class LinkCheckResponse(BaseModel):
    kind: str
    username: str | None = None


class ResetPasswordRequest(BaseModel):
    code: str = Field(..., min_length=1, max_length=200)
    password: str = Field(..., min_length=PASSWORD_MIN, max_length=PASSWORD_MAX)
    device_name: str = Field(default="Browser", min_length=1, max_length=128)


class ProfilePatch(BaseModel):
    display_name: str = Field(..., max_length=80)


class ChangePasswordRequest(BaseModel):
    current_password: str = Field(..., min_length=1, max_length=512)
    new_password: str = Field(..., min_length=PASSWORD_MIN, max_length=PASSWORD_MAX)


class DeviceOut(BaseModel):
    id: uuid.UUID
    kind: Literal["web", "app"]
    name: str
    created_at: UTCTimestamp
    last_used_at: UTCTimestamp
    current: bool


class DeviceListResponse(BaseModel):
    devices: list[DeviceOut]


class MemberOut(UserOut):
    disabled: bool
    page_count: int


class MemberListResponse(BaseModel):
    people: list[MemberOut]


class MemberPatch(BaseModel):
    disabled: bool


class InviteRequest(BaseModel):
    note: str = Field(default="", max_length=80)


class AccountLinkOut(BaseModel):
    id: uuid.UUID
    kind: str
    note: str
    created_at: UTCTimestamp
    expires_at: UTCTimestamp
    # Only in the answer that creates the link; the server keeps a hash.
    code: str | None = None


class AccountLinkListResponse(BaseModel):
    links: list[AccountLinkOut]


class CreateTokenRequest(BaseModel):
    name: str = Field(..., min_length=1, max_length=100)

    @field_validator("name")
    @classmethod
    def validate_name(cls, v: str) -> str:
        stripped = v.strip()
        if not stripped:
            raise ValueError("Token name cannot be empty.")
        return stripped


class CreateTokenResponse(BaseModel):
    id: uuid.UUID
    name: str
    token: str
    created_at: UTCTimestamp


class ApiTokenOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    name: str
    created_at: UTCTimestamp
    last_used_at: UTCTimestamp | None


class TokenListResponse(BaseModel):
    tokens: list[ApiTokenOut]


class WorkspaceOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    name: str
    icon: str | None = None
    sort_order: float
    created_at: UTCTimestamp
    updated_at: UTCTimestamp
    purged: bool
    rev: int
    seq: int


class WorkspaceSummaryOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    name: str
    icon: str | None = None
    sort_order: float
    created_at: UTCTimestamp
    updated_at: UTCTimestamp
    purged: bool
    rev: int
    seq: int
    page_count: int


class WorkspaceListResponse(BaseModel):
    workspaces: list[WorkspaceSummaryOut]


class PageOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    parent_id: uuid.UUID | None
    workspace_id: uuid.UUID | None = None
    title: str
    icon: str | None
    cover: str | None = None
    content: str
    sort_order: float
    is_favorite: bool
    created_at: UTCTimestamp
    updated_at: UTCTimestamp
    deleted_at: UTCTimestamp | None
    purged: bool
    rev: int
    seq: int


class PageSummaryOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    parent_id: uuid.UUID | None
    workspace_id: uuid.UUID | None = None
    title: str
    icon: str | None
    cover: str | None = None
    sort_order: float
    is_favorite: bool
    created_at: UTCTimestamp
    updated_at: UTCTimestamp
    deleted_at: UTCTimestamp | None
    purged: bool
    rev: int
    seq: int
    child_count: int


class PageListResponse(BaseModel):
    pages: list[PageSummaryOut]


class PageDetailResponse(BaseModel):
    page: PageOut


class RevisionSummaryOut(BaseModel):
    rev: int
    title: str
    icon: str | None
    source: str
    created_at: UTCTimestamp
    chars: int


class RevisionOut(RevisionSummaryOut):
    content: str


class RevisionListResponse(BaseModel):
    revisions: list[RevisionSummaryOut]


class RevisionDetailResponse(BaseModel):
    revision: RevisionOut


class SyncWorkspaceChangeIn(BaseModel):
    id: uuid.UUID
    base_rev: int = Field(..., ge=0)
    name: str
    icon: str | None = None
    sort_order: FiniteFloat
    created_at: UTCTimestamp
    updated_at: UTCTimestamp
    purged: bool = False


class SyncWorkspaceResultOut(BaseModel):
    id: uuid.UUID
    status: Literal["applied", "merged", "rejected"]
    workspace: WorkspaceOut | None = None
    error: str | None = None


class SyncChangeIn(BaseModel):
    id: uuid.UUID
    base_rev: int = Field(..., ge=0)
    parent_id: uuid.UUID | None = None
    # Optional on the wire: a change without a `workspace_id` key (apps before 0.5.0) keeps the server's value.
    workspace_id: uuid.UUID | None = None
    title: str
    icon: str | None = None
    # Optional on the wire: a change without a `cover` key (apps before 0.3.0) keeps the server's cover.
    cover: str | None = None
    content: str
    sort_order: FiniteFloat
    is_favorite: bool
    created_at: UTCTimestamp
    updated_at: UTCTimestamp
    deleted_at: UTCTimestamp | None = None
    purged: bool = False


class SyncPushRequest(BaseModel):
    device_id: uuid.UUID
    changes: list[SyncChangeIn] = Field(default_factory=list, max_length=100)
    workspaces: list[SyncWorkspaceChangeIn] = Field(default_factory=list, max_length=100)


class SyncChangeResultOut(BaseModel):
    id: uuid.UUID
    status: Literal["applied", "merged", "conflict", "rejected"]
    page: PageOut | None = None
    conflict_copy: PageOut | None = None
    error: str | None = None


class SyncPushResponse(BaseModel):
    results: list[SyncChangeResultOut]
    workspace_results: list[SyncWorkspaceResultOut] = Field(default_factory=list)
    cursor: int


class SyncPullResponse(BaseModel):
    pages: list[PageOut]
    workspaces: list[WorkspaceOut] = Field(default_factory=list)
    cursor: int
    has_more: bool


class HealthResponse(BaseModel):
    status: str
    version: str
    db: bool
    ollama: bool
    index_pending: int = 0


class SearchResultOut(BaseModel):
    page_id: uuid.UUID
    title: str
    icon: str | None
    heading_path: list[str]
    snippet: str
    score: float
    chunk_id: uuid.UUID


class SearchResponse(BaseModel):
    results: list[SearchResultOut]
    mode: Literal["hybrid", "keyword", "semantic"]


class RelatedPagesResponse(BaseModel):
    results: list[SearchResultOut]


class AskRequest(BaseModel):
    question: str = Field(..., min_length=1, max_length=4000)
    page_id: uuid.UUID | None = None
    workspace_id: str | None = None
    limit: int = Field(default=8, ge=1, le=30)

    @field_validator("question")
    @classmethod
    def validate_question(cls, v: str) -> str:
        stripped = v.strip()
        if not stripped:
            raise ValueError("question cannot be empty.")
        return stripped


class AskSourceOut(BaseModel):
    page_id: uuid.UUID
    title: str
    heading_path: list[str]
    snippet: str


class AskResponse(BaseModel):
    answer: str
    sources: list[AskSourceOut]
    model: str


TransformAction = Literal[
    "summarize",
    "improve",
    "fix_grammar",
    "shorter",
    "longer",
    "continue",
    "action_items",
    "explain",
    "translate",
    "custom",
]


class TransformRequest(BaseModel):
    action: TransformAction
    text: str = Field(..., min_length=1, max_length=200_000)
    instruction: str | None = Field(default=None, max_length=4000)
    page_id: uuid.UUID | None = None

    @field_validator("text")
    @classmethod
    def validate_text(cls, v: str) -> str:
        if not v.strip():
            raise ValueError("text cannot be empty.")
        return v


class TransformResponse(BaseModel):
    result: str
    model: str


class AiModelStatusOut(BaseModel):
    model: str
    ready: bool


class AiIndexStatusOut(BaseModel):
    pages: int
    chunks: int
    pending: int


class AiStatusResponse(BaseModel):
    embeddings: AiModelStatusOut
    llm: AiModelStatusOut
    index: AiIndexStatusOut


class FileOut(BaseModel):
    id: uuid.UUID
    filename: str
    mime_type: str
    size: int
    created_at: UTCTimestamp
    url: str
    markdown: str


class FileUploadResponse(BaseModel):
    file: FileOut


class TextImportResponse(BaseModel):
    text: str
    method: Literal["text_layer", "ocr", "mixed"]
    pages: int
    ocr_pages: int
    chars: int


MAX_TASTE_CHARS = 20000


class NoteTasteOut(BaseModel):
    taste: str
    updated_at: UTCTimestamp | None = None


class NoteTasteIn(BaseModel):
    taste: str = Field(..., max_length=MAX_TASTE_CHARS)
