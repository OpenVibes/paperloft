package com.openvibes.notessync.data.remote

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString

// What came with server 0.9.0 (CONTRACT §4 and §6.4): keys for an app, who made a page, tidying up Personal.

@Serializable
data class MadeBy(
    /** `app`, `mcp`, `ai` or `api`. */
    val source: String,
    @SerialName("app_name") val appName: String? = null,
    @SerialName("key_name") val keyName: String? = null,
) {
    val name: String get() = appName ?: keyName ?: if (source == "app") "You" else "An agent"
}

/** Pages in Personal that an agent wrote, as far as the history knows who. */
@Serializable
data class TidyGroup(
    /** `app`, `key` or `unknown`. */
    val basis: String,
    @SerialName("app_name") val appName: String? = null,
    @SerialName("key_name") val keyName: String? = null,
    /** Says in a sentence what is known. */
    val note: String = "",
    val pages: List<TidyPage>,
) {
    /** The app is only certain when the key said so. */
    val isCertain: Boolean get() = basis == "app" && appName != null
    val title: String get() = when {
        isCertain -> appName.orEmpty()
        basis == "key" -> "Key “${keyName.orEmpty()}”"
        else -> "Not known which app"
    }
}

@Serializable
data class TidyPage(
    val id: String,
    val title: String,
    val icon: String? = null,
    @SerialName("updated_at") val updatedAt: String,
    @SerialName("sub_pages") val subPages: Int = 0,
)

/** The answer to a move, which is also what taking it back needs. */
@Serializable
data class TidyMove(val workspace: WorkspaceDto, val created: Boolean, val moved: List<Spot>) {
    @Serializable
    data class Spot(val id: String, @SerialName("sort_order") val sortOrder: Double)
}

@Serializable
data class TidyUndo(val returned: Int, val left: Int)

@Serializable
private data class TokenAppRequest(@SerialName("app_name") val appName: String)

@Serializable
private data class MadeByResponse(@SerialName("made_by") val madeBy: Map<String, MadeBy>)

@Serializable
private data class TidyGroupsResponse(val groups: List<TidyGroup>)

@Serializable
private data class TidyMoveRequest(@SerialName("page_ids") val pageIds: List<String>, val collection: String?, @SerialName("app_name") val appName: String?)

@Serializable
private data class TidyUndoRequest(@SerialName("workspace_id") val workspaceId: String, val created: Boolean, val moved: List<TidyMove.Spot>)

/** The server is older than this address. */
val Exception.isMissingEndpoint: Boolean get() = this is ApiException.HttpError && (httpCode == 404 || httpCode == 405)

/** Which app a key is for; empty for none. */
suspend fun ApiClient.setTokenApp(tokenId: String, app: String): ApiTokenDto =
    json.decodeFromString(send("PATCH", listOf("tokens", tokenId), body = json.encodeToString(TokenAppRequest(app))))

/** By page id, for the pages at the top of a workspace. */
suspend fun ApiClient.pagesMadeBy(workspaceId: String): Map<String, MadeBy> =
    json.decodeFromString<MadeByResponse>(send("GET", listOf("pages-made-by"), mapOf("workspace_id" to workspaceId))).madeBy

suspend fun ApiClient.tidySuggestions(): List<TidyGroup> =
    json.decodeFromString<TidyGroupsResponse>(send("GET", listOf("collections", "suggestions"))).groups

/** Moves these pages out of Personal, all or none, into [collection] (an id) or the collection of [app]. */
suspend fun ApiClient.tidyMove(pageIds: List<String>, collection: String?, app: String?): TidyMove =
    json.decodeFromString(send("POST", listOf("collections", "suggestions", "move"), body = json.encodeToString(TidyMoveRequest(pageIds, collection, app))))

suspend fun ApiClient.tidyUndo(move: TidyMove): TidyUndo =
    json.decodeFromString(
        send("POST", listOf("collections", "suggestions", "undo"), body = json.encodeToString(TidyUndoRequest(move.workspace.id, move.created, move.moved)))
    )
