package com.openvibes.notessync.collections

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import androidx.room.Room
import com.openvibes.notessync.data.local.NotesDatabase
import com.openvibes.notessync.data.remote.ApiClient
import com.openvibes.notessync.data.remote.AuthResponse
import com.openvibes.notessync.data.remote.AuthSessionAccessor
import com.openvibes.notessync.data.remote.PageDto
import com.openvibes.notessync.data.remote.SyncChangeResultDto
import com.openvibes.notessync.data.remote.SyncPullResponse
import com.openvibes.notessync.data.remote.SyncPushRequest
import com.openvibes.notessync.data.remote.SyncPushResponse
import com.openvibes.notessync.data.remote.SyncWorkspaceResultDto
import com.openvibes.notessync.data.remote.WorkspaceDto
import com.openvibes.notessync.data.sync.SyncMetadataStore
import com.openvibes.notessync.data.sync.SyncRemoteApi
import com.openvibes.notessync.util.TimeUtil
import kotlinx.serialization.json.contentOrNull
import org.robolectric.RuntimeEnvironment
import java.io.File

val testContext: Context get() = RuntimeEnvironment.getApplication()

fun openDatabase(file: File? = null): NotesDatabase =
    (if (file == null) Room.inMemoryDatabaseBuilder(testContext, NotesDatabase::class.java)
    else Room.databaseBuilder(testContext, NotesDatabase::class.java, file.absolutePath).addMigrations(*NotesDatabase.MIGRATIONS))
        .allowMainThreadQueries().build()

/** What the file has, read without the app's own code: null is "∅", so it differs from an empty text. */
fun rows(file: File, columns: String, table: String): Map<String, List<String>> =
    SQLiteDatabase.openDatabase(file.absolutePath, null, SQLiteDatabase.OPEN_READWRITE).use { db ->
        db.rawQuery("SELECT $columns FROM $table", null).use { c ->
            buildMap {
                while (c.moveToNext()) {
                    val row = (0 until c.columnCount).map { if (c.isNull(it)) "∅" else "=" + c.getString(it) }
                    put(row[0].drop(1), row)
                }
            }
        }
    }

class MemoryMeta(var cursor: Long = 0) : SyncMetadataStore {
    override suspend fun hasCredentials() = true
    override suspend fun getDeviceId() = "2d7a1b8e-0000-4000-8000-000000000001"
    override suspend fun getCursor() = cursor
    override suspend fun setCursor(cursor: Long) { this.cursor = cursor }
    override suspend fun setLastSyncAt(isoTimestamp: String) {}
}

/** A session that lives in memory, for tests against a throwaway server. */
class MemorySession(private val url: String) : AuthSessionAccessor {
    private var auth: AuthResponse? = null
    override suspend fun getBaseUrl() = url
    override suspend fun getAccessToken() = auth?.accessToken
    override suspend fun getRefreshToken() = auth?.refreshToken
    override suspend fun onTokensRefreshed(response: AuthResponse) { auth = response }
    override suspend fun onSessionExpired() { auth = null }
}

suspend fun signedIn(url: String, username: String, password: String, register: Boolean): ApiClient {
    val session = MemorySession(url)
    val api = ApiClient(session)
    session.onTokensRefreshed(
        if (register) api.register(url, username, password, "devtest") else api.login(url, username, password, "devtest")
    )
    return api
}

/** Writes down what goes to the server. */
class Watch(private val api: SyncRemoteApi) : SyncRemoteApi {
    val requests = mutableListOf<SyncPushRequest>()
    val pages get() = requests.flatMap { r -> r.changes.map { it.id } }
    val spaces get() = requests.flatMap { r -> r.workspaces.map { it.id } }
    var pulled = 0
    val results = mutableListOf<String>()

    override suspend fun push(request: SyncPushRequest): SyncPushResponse {
        requests += request
        return api.push(request).also { r -> results += r.results.map { it.status } }
    }

    override suspend fun pull(since: Long, limit: Int): SyncPullResponse = api.pull(since, limit).also { pulled += it.pages.size }
}

/**
 * As much of the server as sync needs: revisions, one sequence for everything, a conflict copy when both sides
 * changed a text, and what it does to the pages of a deleted workspace.
 */
class FakeServer : SyncRemoteApi {
    val pages = LinkedHashMap<String, PageDto>()
    val workspaces = LinkedHashMap<String, WorkspaceDto>()
    /** Answers like a server from before 0.9.0, which says nothing of kind, app, colour and cover. */
    var isOld = false
    var duringPush: suspend (SyncPushRequest) -> Unit = {}
    private var seq = 0

    fun seed(page: PageDto) { pages[page.id] = page.copy(seq = ++seq) }
    fun seed(workspace: WorkspaceDto) { workspaces[workspace.id] = workspace.copy(seq = ++seq) }

    private fun sent(w: WorkspaceDto) = if (isOld) w.copy(kind = null, appName = null, color = null, cover = null) else w.copy(kind = w.kind ?: "own")

    override suspend fun push(request: SyncPushRequest): SyncPushResponse {
        duringPush(request)
        val spaceResults = request.workspaces.map { c ->
            val old = workspaces[c.id]
            val taken = old == null && c.appName != null && workspaces.values.any { !it.purged && it.appName.equals(c.appName, true) }
            val w = WorkspaceDto(
                id = c.id, name = c.name, icon = c.icon, sortOrder = c.sortOrder, createdAt = c.createdAt, updatedAt = c.updatedAt,
                purged = c.purged || old?.purged == true, rev = (old?.rev ?: 0) + 1, seq = ++seq,
                kind = if (old != null) old.kind else if (taken) "own" else c.kind ?: "own",
                appName = if (old != null) old.appName else c.appName.takeUnless { taken },
                color = c.color?.let { it.contentOrNull } ?: if (c.color == null) old?.color else null,
                cover = c.cover?.let { it.contentOrNull } ?: if (c.cover == null) old?.cover else null,
            )
            workspaces[w.id] = w
            if (w.purged) {
                for (p in pages.values.filter { it.workspaceId == w.id }) {
                    pages[p.id] = p.copy(workspaceId = null, updatedAt = TimeUtil.nowUtcMs(), rev = p.rev + 1, seq = ++seq)
                }
            }
            SyncWorkspaceResultDto(w.id, "applied", sent(w))
        }
        val results = request.changes.map { c ->
            val old = pages[c.id]
            val mine = PageDto(
                c.id, c.parentId, c.workspaceId, c.title, c.icon, c.cover, c.content, c.sortOrder, c.isFavorite, c.createdAt, c.updatedAt,
                c.deletedAt, c.purged, (old?.rev ?: 0) + 1, ++seq,
            )
            if (old == null || old.rev == c.baseRev) {
                pages[c.id] = mine
                SyncChangeResultDto(c.id, "applied", mine)
            } else if (old.content == c.content) {
                val merged = if (old.updatedAt > c.updatedAt) mine.copy(workspaceId = old.workspaceId, deletedAt = old.deletedAt, updatedAt = old.updatedAt) else mine
                pages[c.id] = merged
                SyncChangeResultDto(c.id, "merged", merged)
            } else {
                val copy = mine.copy(id = TimeUtil.newUuid(), title = c.title + " (conflict copy)", rev = 1)
                pages[copy.id] = copy
                SyncChangeResultDto(c.id, "conflict", old, copy)
            }
        }
        return SyncPushResponse(results, seq.toLong(), spaceResults)
    }

    override suspend fun pull(since: Long, limit: Int): SyncPullResponse {
        val p = pages.values.filter { it.seq > since }.sortedBy { it.seq }
        val w = workspaces.values.filter { it.seq > since }.map(::sent)
        val some = p.take(limit)
        return if (p.size > some.size) SyncPullResponse(some, some.last().seq.toLong(), true, w.filter { it.seq <= some.last().seq })
        else SyncPullResponse(p, seq.toLong(), false, w)
    }
}
