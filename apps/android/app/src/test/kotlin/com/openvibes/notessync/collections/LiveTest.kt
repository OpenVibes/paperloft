package com.openvibes.notessync.collections

import android.app.Application
import com.openvibes.notessync.data.local.PageEntity
import com.openvibes.notessync.data.remote.ApiClient
import com.openvibes.notessync.data.remote.AuthResponse
import com.openvibes.notessync.data.remote.UserDto
import com.openvibes.notessync.data.remote.pagesMadeBy
import com.openvibes.notessync.data.remote.setTokenApp
import com.openvibes.notessync.data.remote.tidyMove
import com.openvibes.notessync.data.remote.tidySuggestions
import com.openvibes.notessync.data.remote.tidyUndo
import com.openvibes.notessync.data.repository.WorkspaceRepository
import com.openvibes.notessync.data.sync.RoomPageSyncStore
import com.openvibes.notessync.data.sync.SyncEngine
import com.openvibes.notessync.data.sync.SyncResult
import com.openvibes.notessync.data.sync.toSyncChangeDto
import com.openvibes.notessync.util.TimeUtil
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File

/**
 * Two phones and a throwaway 0.9.0 server (`-Dpaperloft.live=http://127.0.0.1:8805`): what one does arrives on the other.
 * With `-Dpaperloft.db=<file>` the account's name and password are left in `<file>.login`, for another client to look at.
 */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class, sdk = [35])
class LiveTest {
    private class Client(val api: ApiClient) {
        val db = openDatabase()
        val engine = SyncEngine(RoomPageSyncStore(db), api, MemoryMeta())
        val spaces = WorkspaceRepository(db) {}
        suspend fun sync() = engine.syncNow().let { assertTrue(it.toString(), it is SyncResult.Success) }

        /** Everything a person sees, without the bookkeeping. */
        suspend fun seen() = db.workspaceDao().getAllActive().map { listOf(it.id, it.name, it.icon, it.kind, it.appName, it.color, it.cover) }.toSet() to
            db.pageDao().getAllNonPurged().map { listOf(it.id, it.parentId, it.workspaceId, it.title, it.content, it.sortOrder, it.cover, it.deletedAt) }.toSet()
    }

    private fun page(title: String, space: String? = null, parent: String? = null) = PageEntity(
        TimeUtil.newUuid(), parent, title, null, "Text of $title.\n", 1.0, false, TimeUtil.nowUtcMs(), TimeUtil.nowUtcMs(), null, false, 0, 0, 0, true, 1, null, "preset:dunes", space,
    )

    /** An agent writes with its key and says nothing about where the pages go; `workspace_id: null` would mean Personal. */
    private suspend fun write(url: String, key: String, pages: List<PageEntity>) {
        val session = MemorySession(url)
        session.onTokensRefreshed(AuthResponse(UserDto("", "", ""), key, "", 3600))
        val changes = pages.map { p ->
            JsonObject(Json { encodeDefaults = true }.encodeToJsonElement(p.toSyncChangeDto()).jsonObject.filterKeys { it != "workspace_id" })
        }
        ApiClient(session).send("POST", listOf("sync", "push"), body = JsonObject(
            mapOf("device_id" to JsonPrimitive(TimeUtil.newUuid()), "changes" to JsonArray(changes))
        ).toString())
    }

    @Test fun `two phones and a server`() = runBlocking {
        val url = System.getProperty("paperloft.live").also { assumeTrue("paperloft.live not set", it != null) }!!
        val name = "phones_" + TimeUtil.newUuid().take(8)
        val password = TimeUtil.newUuid()
        System.getProperty("paperloft.db")?.let { File("$it.login").writeText("$name\n$password") }
        val a = Client(signedIn(url, name, password, register = true))
        val b = Client(signedIn(url, name, password, register = false))

        // A key for an app: the server makes the collection when the app writes.
        val key = a.api.createToken("Drafts", "Hookmill")
        assertEquals("Hookmill", a.api.listTokens().tokens.single().appName)
        val posts = List(3) { page("Post $it") }
        write(url, key.token, posts + page("Below", parent = posts[0].id))
        a.sync(); b.sync()
        val c = a.db.workspaceDao().getAllActive().single()
        assertTrue(c.isCollectionOf("Hookmill") && a.seen() == b.seen())
        assertEquals(4, a.db.pageDao().getInWorkspace(c.id).size)
        assertEquals("Hookmill", b.api.pagesMadeBy(c.id)[posts[1].id]?.appName)

        a.spaces.rename(c.id, "Posts"); a.spaces.setColor(c.id, "green")
        a.sync(); b.sync()
        b.spaces.setCover(c.id, "preset:harbour"); b.spaces.setIcon(c.id, "🧵")
        b.sync(); a.sync()
        val both = a.db.workspaceDao().getById(c.id)!!
        assertEquals(listOf("Posts", "🧵", "Hookmill", "green", "preset:harbour"), listOf(both.name, both.icon, both.appName, both.color, both.cover))
        assertEquals(a.seen(), b.seen())

        // Deleted on one phone and brought back there, with the other one watching.
        fun strip(s: Pair<Set<List<Any?>>, Set<List<Any?>>>) = s.first.map { it.drop(1) }.toSet() to s.second.map { it.filterIndexed { i, _ -> i != 2 } }.toSet()
        val start = strip(a.seen())
        var home = c.id
        for (trash in listOf(false, true)) for (between in listOf(false, true)) {
            val gone = a.spaces.delete(home, trash)!!
            if (between) {
                a.sync(); b.sync()
                assertNull(b.db.workspaceDao().getAllActive().find { it.id == home })
                val post = b.db.pageDao().getById(posts[0].id)!!
                assertEquals("trash $trash", null to trash, post.workspaceId to (post.deletedAt != null))
            }
            home = a.spaces.bringBack(gone)
            a.sync(); b.sync(); a.sync()
            assertEquals("trash $trash, synced between $between", start, strip(a.seen()))
            assertEquals(a.seen(), b.seen())
            assertEquals(4, b.db.pageDao().getInWorkspace(home).size)
        }

        // Tidy up: a key gets its app later, and the pages it wrote before are offered.
        val old = a.api.createToken("Old notes")
        val stray = page("Stray")
        write(url, old.token, listOf(stray)); a.sync()
        assertNull(a.db.pageDao().getById(stray.id)!!.workspaceId)
        assertEquals("Refgrove", a.api.setTokenApp(old.id, "Refgrove").appName)
        assertTrue(a.api.tidySuggestions().any { g -> g.pages.any { it.id == stray.id } })
        val move = a.api.tidyMove(listOf(stray.id), null, "Refgrove")
        a.sync(); b.sync()
        assertEquals(move.workspace.id, b.db.pageDao().getById(stray.id)!!.workspaceId)
        assertEquals(1, a.api.tidyUndo(move).returned)
        a.sync(); b.sync()
        assertNull(b.db.pageDao().getById(stray.id)!!.workspaceId)
        assertFalse("its empty collection is gone too", b.db.workspaceDao().getAllActive().any { it.appName == "Refgrove" })
        assertNull(a.api.setTokenApp(old.id, "").appName)
        assertTrue("a workspace the server doesn't know yet is no error", a.api.pagesMadeBy(TimeUtil.newUuid()).isEmpty())

        assertEquals(a.seen(), b.seen())
        println("two phones: ${a.seen().first.size} workspaces and ${a.seen().second.size} pages, the same on both")
        a.db.close(); b.db.close()
    }
}
