package com.openvibes.notessync.collections

import android.app.Application
import com.openvibes.notessync.data.local.PageEntity
import com.openvibes.notessync.data.local.WorkspaceEntity
import com.openvibes.notessync.data.remote.CreateTokenRequest
import com.openvibes.notessync.data.remote.PageDto
import com.openvibes.notessync.data.remote.ServerAge
import com.openvibes.notessync.data.remote.WorkspaceDto
import com.openvibes.notessync.data.repository.PageTreeHelper
import com.openvibes.notessync.data.repository.SpaceLook
import com.openvibes.notessync.data.repository.SpaceLooks
import com.openvibes.notessync.data.repository.WorkspaceRepository
import com.openvibes.notessync.data.sync.RoomPageSyncStore
import com.openvibes.notessync.data.sync.SyncEngine
import com.openvibes.notessync.data.sync.toSyncChangeDto
import com.openvibes.notessync.data.sync.toSyncWorkspaceChangeDto
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class, sdk = [35])
class CollectionsSyncTest {
    private val db = openDatabase()
    private val server = FakeServer()
    private val watch = Watch(server)
    private val meta = MemoryMeta()
    private val engine = SyncEngine(RoomPageSyncStore(db), watch, meta)
    private val spaces = WorkspaceRepository(db) {}
    private val json = Json { encodeDefaults = true; explicitNulls = true }

    @After fun close() = db.close()

    private val t0 = "2026-12-01T10:00:00.000Z"

    private fun workspace(id: String, kind: String? = "app", app: String? = "Hookmill", color: String? = "blue") =
        WorkspaceDto(id, "Name of $id", "🧵", 1.0, t0, t0, false, 1, 0, kind, app, color, "preset:tiles")

    private fun page(id: String, space: String? = "c", parent: String? = null, content: String = "Text of $id\n", rev: Int = 1) =
        PageDto(id, parent, space, "Page $id", null, "preset:dunes", content, 7.0, false, t0, t0, null, false, rev, 0)

    private suspend fun space(id: String) = db.workspaceDao().getById(id)
    private suspend fun row(id: String): PageEntity = db.pageDao().getById(id)!!
    private suspend fun pagesOf(id: String) = db.pageDao().getInWorkspace(id).map { it.id }.toSet()

    @Test fun `a collection comes from the server, with its look, and the phone sends nothing`() = runBlocking {
        server.seed(workspace("c")); server.seed(page("p"))
        engine.syncNow()
        val c = space("c")!!
        assertTrue(c.isCollection && c.isCollectionOf(" hookmill "))
        assertEquals(listOf("blue", "preset:tiles", 3), listOf(c.color, c.cover, c.known))
        assertTrue(watch.requests.isEmpty())
    }

    /** The first sync after the update pulls everything again. */
    @Test fun `pulling everything once more marks nothing, overwrites no unsent edit, and pushes only that`() = runBlocking {
        val quiet = (1..20).map { page("q$it") }
        (quiet + page("edited") + page("both")).forEach(server::seed)
        server.seed(workspace("c"))
        engine.syncNow()
        // What a phone with version 3 of the database has: nothing about kinds and looks.
        db.workspaceDao().upsert(space("c")!!.copy(kind = "own", appName = null, color = null, cover = null, known = 0))
        val before = quiet.associate { it.id to row(it.id) }
        db.pageDao().upsert(row("edited").copy(content = "Mine\n", dirty = true, localVersion = 5))
        db.pageDao().upsert(row("both").copy(content = "Mine too\n", dirty = true, localVersion = 5))
        server.seed(page("both", content = "Theirs\n", rev = 2))
        meta.cursor = 0

        engine.syncNow()
        assertEquals(listOf("both", "edited"), watch.pages.sorted())
        assertEquals(emptyList<String>(), watch.spaces)
        for ((id, was) in before) assertEquals(was.copy(seq = 0), row(id).copy(seq = 0))
        assertEquals("Mine\n", row("edited").content)
        assertEquals("Theirs\n", row("both").content)
        assertEquals(1, db.pageDao().getAllNonPurged().count { it.content == "Mine too\n" && it.title == "Page both (conflict copy)" })
        assertTrue("it knows the collection now", space("c")!!.isCollection)
        engine.syncNow()
        assertEquals("nothing goes out a second time", 2, watch.pages.size)
    }

    @Test fun `an edit made before the phone knows the look leaves it out, so the server keeps it`() = runBlocking {
        server.seed(workspace("c"))
        engine.syncNow()
        db.workspaceDao().upsert(space("c")!!.copy(kind = "own", appName = null, color = null, cover = null, known = 0))
        spaces.rename("c", "Posts")
        val sent = json.encodeToString(space("c")!!.toSyncWorkspaceChangeDto())
        for (key in listOf("kind", "app_name", "color", "cover")) assertFalse(key, "\"$key\"" in sent)
        engine.syncNow()
        assertEquals("Posts" to "blue", server.workspaces["c"]!!.let { it.name to it.color })
        assertEquals("blue" to "Hookmill", space("c")!!.let { it.color to it.appName })

        spaces.setColor("c", null)
        assertTrue("clearing is said out loud", "\"color\":null" in json.encodeToString(space("c")!!.toSyncWorkspaceChangeDto()))
        engine.syncNow()
        assertNull(server.workspaces["c"]!!.color)
        assertEquals("preset:tiles", server.workspaces["c"]!!.cover)
    }

    @Test fun `an unsent change of a workspace still learns what it is`() = runBlocking {
        server.seed(workspace("c"))
        engine.syncNow()
        db.workspaceDao().upsert(space("c")!!.copy(kind = "own", appName = null, color = "red", cover = null, known = WorkspaceEntity.KNOWS_COLOR))
        // Changed while the push is on the way: it stays dirty, and the pull must not touch the colour.
        server.duringPush = { db.workspaceDao().upsert(space("c")!!.copy(name = "Mine", dirty = true, localVersion = 99)) }
        db.workspaceDao().upsert(space("c")!!.copy(dirty = true, localVersion = 98))
        engine.syncNow()
        val c = space("c")!!
        assertEquals(listOf("Mine", "red", "preset:tiles", "Hookmill", true), listOf(c.name, c.color, c.cover, c.appName, c.dirty))
    }

    @Test fun `a page the server refused survives being pulled again`() = runBlocking {
        server.seed(page("p", space = null))
        engine.syncNow()
        db.pageDao().upsert(row("p").copy(content = "Only here\n", dirty = false, syncError = "too_large"))
        meta.cursor = 0
        engine.syncNow()
        assertEquals("Only here\n", row("p").content)
        server.seed(page("p", space = null, content = "Newer\n", rev = 2))
        engine.syncNow()
        assertEquals("Newer\n", row("p").content)
    }

    @Test fun `a page moved out before its collection is deleted stays where it went`() = runBlocking {
        server.seed(workspace("c")); server.seed(workspace("w", kind = "own", app = null)); server.seed(page("p"))
        engine.syncNow()
        db.pageDao().upsert(row("p").copy(workspaceId = "w", updatedAt = "2026-12-02T10:00:00.000Z", dirty = true, localVersion = 3))
        spaces.delete("c")
        engine.syncNow()
        assertEquals("w", server.pages["p"]!!.workspaceId)
        assertEquals("w", row("p").workspaceId)
        assertNull(space("c"))
        assertTrue("deleted workspaces go last", watch.requests.last().workspaces.single().purged)
    }

    @Test fun `deleting and undoing gives everything back, with either answer, before and after a sync`() = runBlocking {
        server.seed(workspace("c"))
        val old = page("old").copy(deletedAt = t0)
        listOf(page("a"), page("b"), page("below", parent = "a"), old).forEach(server::seed)
        engine.syncNow()
        var home = "c"
        for (trash in listOf(false, true)) for (synced in listOf(false, true)) {
            val label = "trash $trash, synced $synced"
            val gone = spaces.delete(home, trash)!!
            assertEquals(label, trash, row("a").deletedAt != null)
            assertNull("$label: a sub-page goes with its page", row("below").deletedAt)
            assertEquals("$label: what was in the Trash stays as it was", t0, row("old").deletedAt)
            assertEquals("$label: moving isn't editing", t0, row("a").updatedAt)
            if (synced) {
                engine.syncNow()
                assertTrue(label, server.workspaces[home]!!.purged && server.pages["a"]!!.workspaceId == null)
            }
            val now = spaces.bringBack(gone)
            if (synced) assertNotEquals("$label: a deleted id never comes back", home, now) else assertEquals(label, home, now)
            home = now
            engine.syncNow()
            val c = space(home)!!
            assertEquals(label, listOf("Name of c", "🧵", "app", "Hookmill", "blue", "preset:tiles"), listOf(c.name, c.icon, c.kind, c.appName, c.color, c.cover))
            assertEquals(label, setOf("a", "b", "below", "old"), pagesOf(home))
            for (id in listOf("a", "b", "below")) {
                val p = row(id)
                assertEquals("$label $id", listOf("Page $id", "Text of $id\n", 7.0, null, "preset:dunes", if (id == "below") "a" else null), listOf(p.title, p.content, p.sortOrder, p.deletedAt, p.cover, p.parentId))
                assertEquals("$label $id on the server", home, server.pages[id]!!.workspaceId)
            }
            assertEquals(label, 0, db.pageDao().countDirty() + db.workspaceDao().countDirty())
        }
    }

    @Test fun `undone while the deletion is on its way`() = runBlocking {
        server.seed(workspace("c")); server.seed(page("a"))
        engine.syncNow()
        val gone = spaces.delete("c")!!
        server.duringPush = { r -> if (r.workspaces.any { it.purged }) { server.duringPush = {}; spaces.bringBack(gone) } }
        engine.syncNow(); engine.syncNow()
        val c = spaces.observeActive().first().single()
        assertNotEquals("c", c.id)
        assertEquals(setOf("a"), pagesOf(c.id))
        assertEquals(c.id, server.pages["a"]!!.workspaceId)
        assertEquals("app", server.workspaces[c.id]!!.kind)
    }

    @Test fun `undo uses the collection the app made meanwhile, and leaves pages that went elsewhere`() = runBlocking {
        server.seed(workspace("c")); server.seed(workspace("w", kind = "own", app = null))
        server.seed(page("a")); server.seed(page("b"))
        engine.syncNow()
        val gone = spaces.delete("c")!!
        engine.syncNow()
        server.seed(workspace("c2")); server.seed(page("new", space = "c2"))
        engine.syncNow()
        db.pageDao().upsert(row("b").copy(workspaceId = "w"))
        assertEquals("c2", spaces.bringBack(gone))
        assertEquals(setOf("a", "new"), pagesOf("c2"))
        assertEquals("w", row("b").workspaceId)
    }

    @Test fun `with a server from before 0_9_0 everything is an ordinary workspace and nothing breaks`() = runBlocking {
        server.isOld = true
        server.seed(workspace("c", kind = "own", app = null)); server.seed(page("p"))
        engine.syncNow()
        assertFalse(space("c")!!.isCollection)
        assertEquals(0, space("c")!!.known)
        spaces.rename("c", "Renamed")
        val made = spaces.create("New", "📁")
        engine.syncNow()
        assertEquals("Renamed", server.workspaces["c"]!!.name)
        assertEquals("New", space(made.id)!!.name)
        assertEquals(0, db.workspaceDao().countDirty())

        // Its server gets the update: the next full pull tells what it is.
        server.isOld = false
        server.seed(workspace("c").copy(rev = 5))
        engine.syncNow()
        assertTrue(space("c")!!.isCollection)
        // And an old answer afterwards takes nothing away again.
        server.isOld = true
        server.seed(workspace("c").copy(rev = 6))
        engine.syncNow()
        assertEquals("blue", space("c")!!.color)

        assertTrue(ServerAge.knowsCollections("0.9.0") && ServerAge.knowsCollections("0.10.2") && ServerAge.knowsCollections("1.0.0"))
        assertFalse(ServerAge.knowsCollections("0.8.0") || ServerAge.knowsCollections("0.8.14"))
    }

    @Test fun `only a new workspace says what it is`() {
        val w = WorkspaceEntity("w", "W", null, 1.0, t0, t0, kind = "app", appName = "Hookmill", known = 3)
        assertTrue("\"app_name\":\"Hookmill\"" in json.encodeToString(w.toSyncWorkspaceChangeDto()))
        assertFalse("app_name" in json.encodeToString(w.copy(baseRev = 1).toSyncWorkspaceChangeDto()))
        assertTrue("a key without an app says so", "\"app_name\":null" in json.encodeToString(CreateTokenRequest("k")))
    }

    @Test fun `lines, orders and looks`() {
        assertEquals("Two inks\nTeal over orange.", PageTreeHelper.firstLines("# Two inks\n\n| a | b |\n|---|---|\n![x](y)\n- [ ] **Teal** over orange.\nThird\n"))
        fun p(title: String, order: Double, made: String, edited: String) = PageEntity(title, null, title, null, "", order, false, made, edited, null, false, 1, 1, 1, false, 1, null)
        val all = listOf(p("paper 10", 1.0, "a", "c"), p("Paper 9", 2.0, "b", "b"), p("", 3.0, "c", "a"))
        fun order(s: SpaceLook.Sort) = SpaceLook(sort = s).sorted(all).map { it.sortOrder.toInt() }
        assertEquals(listOf(1, 2, 3), order(SpaceLook.Sort.INDEX))
        assertEquals(listOf(1, 2, 3), order(SpaceLook.Sort.EDITED))
        assertEquals(listOf(3, 2, 1), order(SpaceLook.Sort.CREATED))
        assertEquals(listOf(2, 1, 3), order(SpaceLook.Sort.TITLE))
        val looks = SpaceLooks(testContext)
        looks.set("c", SpaceLook(SpaceLook.Mode.LIST, SpaceLook.Sort.TITLE))
        assertEquals(SpaceLook(SpaceLook.Mode.LIST, SpaceLook.Sort.TITLE), looks.of("c"))
        assertEquals(SpaceLook(), looks.of("other"))
    }

    @Test fun `the short rows of the lists are never what gets written`() = runBlocking {
        val long = "word ".repeat(400) + "\n"
        server.seed(workspace("c")); server.seed(page("a", content = long))
        engine.syncNow()
        assertEquals(600, db.pageDao().observeAllNonPurged().first().single().content.length)
        val gone = spaces.delete("c", trash = true)!!
        spaces.bringBack(gone)
        assertEquals(long, row("a").content)
        assertEquals(long, row("a").toSyncChangeDto().content)
        assertEquals(listOf("a"), db.pageDao().idsContaining("%word word%"))
    }
}
