package com.openvibes.notessync.data.remote

import kotlinx.serialization.EncodeDefault
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive

@Serializable
data class ApiErrorEnvelope(
    val error: ApiErrorBody,
)

@Serializable
data class ApiErrorBody(
    val code: String,
    val message: String,
)

@Serializable
data class HealthResponse(
    val status: String,
    val version: String,
    val db: Boolean = false,
    val ollama: Boolean = false,
)

@Serializable
data class RegisterRequest(
    val username: String,
    val password: String,
    @SerialName("device_name") val deviceName: String,
)

@Serializable
data class LoginRequest(
    val username: String,
    val password: String,
    @SerialName("device_name") val deviceName: String,
)

@Serializable
data class RefreshRequest(
    @SerialName("refresh_token") val refreshToken: String,
)

@Serializable
data class LogoutRequest(
    @SerialName("refresh_token") val refreshToken: String,
)

@Serializable
data class UserDto(
    val id: String,
    val username: String,
    @SerialName("created_at") val createdAt: String,
)

@Serializable
data class AuthResponse(
    val user: UserDto,
    @SerialName("access_token") val accessToken: String,
    @SerialName("refresh_token") val refreshToken: String,
    @SerialName("expires_in") val expiresIn: Int,
)

@Serializable
data class MeResponse(
    val user: UserDto,
)

@Serializable
data class CreateTokenRequest(
    val name: String,
    /** The app the key is for: its new pages go into that app's collection (0.9.0). */
    @SerialName("app_name") val appName: String? = null,
)

@Serializable
data class CreateTokenResponse(
    val id: String,
    val name: String,
    val token: String,
    @SerialName("created_at") val createdAt: String,
)

@Serializable
data class ApiTokenDto(
    val id: String,
    val name: String,
    @SerialName("app_name") val appName: String? = null,
    @SerialName("created_at") val createdAt: String,
    @SerialName("last_used_at") val lastUsedAt: String? = null,
)

@Serializable
data class TokenListResponse(
    val tokens: List<ApiTokenDto>,
)

@Serializable
data class WorkspaceDto(
    val id: String,
    val name: String,
    val icon: String? = null,
    @SerialName("sort_order") val sortOrder: Double,
    @SerialName("created_at") val createdAt: String,
    @SerialName("updated_at") val updatedAt: String,
    val purged: Boolean = false,
    val rev: Int,
    val seq: Int,
    /** Null from a server older than 0.9.0, which knows none of these four. */
    val kind: String? = null,
    @SerialName("app_name") val appName: String? = null,
    val color: String? = null,
    val cover: String? = null,
)

/** The last four are left out of the JSON unless they are set. To clear a colour or cover, send [JsonNull]. */
@OptIn(ExperimentalSerializationApi::class)
@Serializable
data class SyncWorkspaceChangeDto(
    val id: String,
    @SerialName("base_rev") val baseRev: Int,
    val name: String,
    val icon: String? = null,
    @SerialName("sort_order") val sortOrder: Double,
    @SerialName("created_at") val createdAt: String,
    @SerialName("updated_at") val updatedAt: String,
    val purged: Boolean = false,
    @EncodeDefault(EncodeDefault.Mode.NEVER) val kind: String? = null,
    @EncodeDefault(EncodeDefault.Mode.NEVER) @SerialName("app_name") val appName: String? = null,
    @EncodeDefault(EncodeDefault.Mode.NEVER) val color: JsonPrimitive? = null,
    @EncodeDefault(EncodeDefault.Mode.NEVER) val cover: JsonPrimitive? = null,
)

@Serializable
data class SyncWorkspaceResultDto(
    val id: String,
    val status: String,
    val workspace: WorkspaceDto? = null,
    val error: String? = null,
)

@Serializable
data class PageDto(
    val id: String,
    @SerialName("parent_id") val parentId: String? = null,
    @SerialName("workspace_id") val workspaceId: String? = null,
    val title: String,
    val icon: String? = null,
    val cover: String? = null,
    val content: String,
    @SerialName("sort_order") val sortOrder: Double,
    @SerialName("is_favorite") val isFavorite: Boolean,
    @SerialName("created_at") val createdAt: String,
    @SerialName("updated_at") val updatedAt: String,
    @SerialName("deleted_at") val deletedAt: String? = null,
    val purged: Boolean = false,
    val rev: Int,
    val seq: Int,
)

@Serializable
data class SyncChangeDto(
    val id: String,
    @SerialName("base_rev") val baseRev: Int,
    @SerialName("parent_id") val parentId: String? = null,
    @SerialName("workspace_id") val workspaceId: String? = null,
    val title: String,
    val icon: String? = null,
    val cover: String? = null,
    val content: String,
    @SerialName("sort_order") val sortOrder: Double,
    @SerialName("is_favorite") val isFavorite: Boolean,
    @SerialName("created_at") val createdAt: String,
    @SerialName("updated_at") val updatedAt: String,
    @SerialName("deleted_at") val deletedAt: String? = null,
    val purged: Boolean = false,
)

@Serializable
data class SyncPushRequest(
    @SerialName("device_id") val deviceId: String,
    val changes: List<SyncChangeDto> = emptyList(),
    val workspaces: List<SyncWorkspaceChangeDto> = emptyList(),
)

@Serializable
data class SyncChangeResultDto(
    val id: String,
    val status: String, // "applied" | "merged" | "conflict" | "rejected"
    val page: PageDto? = null,
    @SerialName("conflict_copy") val conflictCopy: PageDto? = null,
    val error: String? = null,
)

@Serializable
data class SyncPushResponse(
    val results: List<SyncChangeResultDto>,
    val cursor: Long,
    @SerialName("workspace_results") val workspaceResults: List<SyncWorkspaceResultDto> = emptyList(),
)

@Serializable
data class SyncPullResponse(
    val pages: List<PageDto>,
    val cursor: Long,
    @SerialName("has_more") val hasMore: Boolean,
    val workspaces: List<WorkspaceDto> = emptyList(),
)

@Serializable
data class SearchResultDto(
    @SerialName("page_id") val pageId: String,
    val title: String,
    val icon: String? = null,
    @SerialName("heading_path") val headingPath: List<String> = emptyList(),
    val snippet: String = "",
    val score: Double = 0.0,
    @SerialName("chunk_id") val chunkId: String? = null,
)

@Serializable
data class SearchResponse(
    val results: List<SearchResultDto>,
    val mode: String,
)

@Serializable
data class AskRequest(
    val question: String,
    @SerialName("page_id") val pageId: String? = null,
    val limit: Int = 8,
)

@Serializable
data class AskSourceDto(
    @SerialName("page_id") val pageId: String,
    val title: String,
    @SerialName("heading_path") val headingPath: List<String> = emptyList(),
    val snippet: String = "",
)

@Serializable
data class AskResponse(
    val answer: String,
    val sources: List<AskSourceDto> = emptyList(),
    val model: String = "",
)

@Serializable
data class TransformRequest(
    val action: String,
    val text: String,
    val instruction: String? = null,
    @SerialName("page_id") val pageId: String? = null,
)

@Serializable
data class TransformResponse(
    val result: String,
    val model: String = "",
)

@Serializable
data class RelatedResponse(
    val results: List<SearchResultDto>,
)

@Serializable
data class AiModelStatusDto(
    val model: String = "",
    val ready: Boolean = false,
)

@Serializable
data class AiIndexStatusDto(
    val pages: Int = 0,
    val chunks: Int = 0,
    val pending: Int = 0,
)

@Serializable
data class AiStatusResponse(
    val embeddings: AiModelStatusDto = AiModelStatusDto(),
    val llm: AiModelStatusDto = AiModelStatusDto(),
    val index: AiIndexStatusDto = AiIndexStatusDto(),
)

/** An uploaded image or PDF (CONTRACT §6.6); pages link it as `nsfile://<id>`. */
@Serializable
data class UploadedFile(
    val id: String,
    val filename: String,
    @SerialName("mime_type") val mimeType: String,
    val size: Long,
    val url: String,
    val markdown: String,
)

@Serializable
data class FileUploadResponse(val file: UploadedFile)

/** Text read from an image or PDF (CONTRACT §6.6). */
@Serializable
data class TextImportResponse(
    val text: String,
    val method: String = "",
    val pages: Int = 1,
    @SerialName("ocr_pages") val ocrPages: Int = 0,
    val chars: Int = 0,
)

/** The user's note-taking taste (CONTRACT §4). */
@Serializable
data class NoteTaste(
    val taste: String,
    @SerialName("updated_at") val updatedAt: String? = null,
)

@Serializable
data class NoteTasteRequest(val taste: String)

/** An older version of a page, kept by the server (CONTRACT §6.4). `content` comes only when one version is asked for. */
@Serializable
data class PageRevision(
    val rev: Int,
    val title: String,
    val icon: String? = null,
    /** Who wrote it: `app`, `mcp`, `ai` or `api`. */
    val source: String = "app",
    @SerialName("created_at") val createdAt: String,
    val chars: Int = 0,
    val content: String? = null,
)

@Serializable
data class PageRevisionsResponse(val revisions: List<PageRevision>)

@Serializable
data class PageRevisionResponse(val revision: PageRevision)
