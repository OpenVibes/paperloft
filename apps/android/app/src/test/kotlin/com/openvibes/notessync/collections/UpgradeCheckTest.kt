package com.openvibes.notessync.collections

import android.app.Application
import android.database.sqlite.SQLiteDatabase
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.intPreferencesKey
import androidx.datastore.preferences.core.longPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStoreFile
import com.openvibes.notessync.data.local.NotesDatabase
import com.openvibes.notessync.data.local.SessionStore
import com.openvibes.notessync.data.local.TextEncryptor
import com.openvibes.notessync.data.remote.PageDto
import com.openvibes.notessync.data.remote.WorkspaceDto
import com.openvibes.notessync.data.sync.RoomPageSyncStore
import com.openvibes.notessync.data.sync.SyncEngine
import com.openvibes.notessync.data.sync.SyncRemoteApi
import com.openvibes.notessync.data.sync.SyncResult
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File

/**
 * Opening a database of an older version must change no note, push nothing by itself, and send what was waiting
 * exactly once. It runs on a made-up database of version 3, and on request on a COPY of another one. It prints
 * counts and yes or no, never a title or a text:
 *
 *     ./gradlew :app:testDebugUnitTest --tests '*UpgradeCheckTest*' -i -Dpaperloft.db=/tmp/copy.db
 *
 * With `-Dpaperloft.live=http://127.0.0.1:8805` and the file `<copy>.login` (name and password on two lines) it
 * syncs with that throwaway server instead of a stand-in. [UpgradeMakeTest] makes such a file with older code.
 */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class, sdk = [35])
class UpgradeCheckTest {
    private val fields = "id, parent_id, workspace_id, title, icon, content, cover, sort_order, is_favorite, created_at, updated_at, deleted_at, purged"
    private val state = "id, rev, base_rev, dirty, local_version, sync_error"
    private val spaceFields = "id, name, icon, sort_order, purged, dirty, rev, base_rev"
    private var allRight = true

    private fun say(what: String, ok: Boolean) { println("$what: ${if (ok) "yes" else "NO"}"); if (!ok) allRight = false }

    @Test fun `a made-up database of version 3`() {
        val file = File(testContext.cacheDir, "v3.db")
        makeVersion3(file)
        check(file, null)
    }

    @Test fun `a copy`() {
        val file = File(System.getProperty("paperloft.db").also { assumeTrue("paperloft.db not set", it != null) }!!)
        val live = System.getProperty("paperloft.live")?.let { url ->
            val (name, password) = File(file.path + ".login").readLines()
            runBlocking { signedIn(url, name, password, register = false) }
        }
        check(file, live)
    }

    private fun check(file: File, live: SyncRemoteApi?) = runBlocking {
        val was = SQLiteDatabase.openDatabase(file.path, null, SQLiteDatabase.OPEN_READONLY).use { it.version }
        val before = rows(file, fields, "pages")
        val stateBefore = rows(file, state, "pages")
        val spacesBefore = rows(file, spaceFields, "workspaces")

        // 1. Opening it. Room compares every table with what the new version expects.
        val db = openDatabase(file)
        val waiting = db.pageDao().getDirtyPages().map { it.id }.sorted()
        val waitingSpaces = db.workspaceDao().getDirty().map { it.id }.sorted()
        println("schema $was -> 4, ${before.size} pages, ${spacesBefore.size} workspaces, ${waiting.size} pages and ${waitingSpaces.size} workspaces waiting to be sent")
        say("Opening it changed no page", rows(file, fields, "pages") == before)
        say("Opening it marked nothing as changed", rows(file, state, "pages") == stateBefore)
        say("Opening it changed no workspace", rows(file, spaceFields, "workspaces") == spacesBefore)

        // 2. The first sync, from the beginning.
        val watch = Watch(live ?: standIn(db))
        val engine = SyncEngine(RoomPageSyncStore(db), watch, MemoryMeta(0))
        say("The first sync went through (${if (live == null) "stand-in" else "real"} server)", engine.syncNow() is SyncResult.Success)
        val merged = watch.results.count { it == "merged" }
        println("sent ${watch.pages.size} pages and ${watch.spaces.size} workspaces, $merged merged, ${watch.results.count { it == "conflict" }} conflict copies; received ${watch.pulled} pages")
        say("Exactly what was waiting was sent, once", watch.pages.sorted() == waiting && watch.spaces.sorted() == waitingSpaces)
        val after = rows(file, fields, "pages")
        val quiet = before.filterKeys { it !in waiting }
        val same = quiet.count { (id, row) -> after[id] == row }
        println("$same of ${quiet.size} pages with nothing waiting are the same in title, text, place, order, cover and times")
        say("All of them", same == quiet.size)
        val texts = after.values.map { it[5] }.toSet()
        say("Every text that was waiting is still there", waiting.all { id ->
            // A merge may join it with what another device wrote, line by line.
            val mine = before.getValue(id)[5]
            mine in texts || (merged > 0 && mine.drop(1).lines().all { it in after[id]?.get(5).orEmpty() })
        })
        say("No page is missing", before.all { (id, row) -> id in after || row[12] == "=1" })
        say("Nothing is left to send", db.pageDao().countDirty() + db.workspaceDao().countDirty() == 0)

        // 3. And then nothing more.
        val sent = watch.requests.size
        engine.syncNow()
        say("The next sync sends nothing", watch.requests.size == sent)
        say("and changes nothing", rows(file, fields, "pages") == after)
        val (collections, own) = db.workspaceDao().getAllActive().partition { it.isCollection }
        println("${own.size} workspaces and ${collections.size} collections now")
        println("Everything the same: ${if (allRight) "yes" else "NO"}")
        db.close()
        assertTrue(allRight)
    }

    /** The cursor of a version that knew nothing of collections counts as 0, once. */
    @Test fun `everything is pulled once more`() = runBlocking {
        val job = Job()
        val old = PreferenceDataStoreFactory.create(scope = CoroutineScope(Dispatchers.IO + job)) { testContext.preferencesDataStoreFile("notessync_session") }
        old.edit {
            it[longPreferencesKey("sync_cursor")] = 9000
            it[intPreferencesKey("sync_cursor_schema")] = 3
            it[stringPreferencesKey("device_id")] = "d"
        }
        job.cancelAndJoin()
        val session = SessionStore(testContext, object : TextEncryptor {
            override fun encrypt(plainText: String) = plainText
            override fun decrypt(encoded: String) = encoded
        })
        assertEquals(0L, session.getCursor())
        session.setCursor(9001)
        assertEquals(9001L, session.getCursor())
        assertEquals("d", session.getDeviceId())
    }

    /** The tables exactly as 0.8.0 made them, from the schema Room exported then. */
    private fun makeVersion3(file: File) {
        file.delete()
        val schema = Json.parseToJsonElement(File("schemas/${NotesDatabase::class.java.name}/3.json").readText()).jsonObject["database"]!!.jsonObject
        SQLiteDatabase.openOrCreateDatabase(file, null).use { db ->
            for (e in schema["entities"]!!.jsonArray.map { it.jsonObject }) {
                val name = e["tableName"]!!.jsonPrimitive.content
                val sql = listOf(e["createSql"]!!) + e["indices"]?.jsonArray.orEmpty().map { it.jsonObject["createSql"]!! }
                sql.forEach { db.execSQL(it.jsonPrimitive.content.replace("\${TABLE_NAME}", name)) }
                e["contentSyncTriggers"]?.jsonArray?.forEach { db.execSQL(it.jsonPrimitive.content) }
            }
            schema["setupQueries"]!!.jsonArray.forEach { db.execSQL(it.jsonPrimitive.content) }
            db.version = 3
            for (i in 0..2) db.execSQL(
                "INSERT INTO workspaces (id,name,icon,sort_order,created_at,updated_at,purged,rev,seq,base_rev,dirty,local_version) VALUES (?,?,?,?,?,?,0,1,?,1,?,1)",
                arrayOf<Any?>("w$i", "Workspace $i", "🌿".takeIf { i == 0 }, i, time(i), time(i), i + 1, if (i == 2) 1 else 0),
            )
            for (i in 0 until 340) {
                val new = i >= 336
                val rev = if (new) 0 else 1 + i % 4
                db.execSQL(
                    "INSERT INTO pages (id,parent_id,workspace_id,title,icon,content,cover,sort_order,is_favorite,created_at,updated_at,deleted_at,purged,rev,seq,base_rev,dirty,local_version,sync_error) " +
                        "VALUES (?,?,?,?,?,?,?,?,?,?,?,?,0,?,?,?,?,?,?)",
                    arrayOf<Any?>(
                        "p$i", if (i % 5 == 0 || new) null else "p${i - i % 5}", if (i / 5 % 4 == 3) null else "w${i / 5 % 4}", "Page $i", "📄".takeIf { i % 3 == 0 },
                        "Text $i\n\n- [ ] one\n", if (i % 7 == 0) "preset:dunes" else if (i % 11 == 0) "https://example.com/a.png#y=30" else null, i * 1.5, if (i % 50 == 0) 1 else 0,
                        time(i), time(i + 1), if (i % 29 == 3) time(900) else null, rev, if (new) 0 else 10 + i, rev, if (new || i % 40 == 7) 1 else 0, i % 6,
                        if (i == 50) "too_large: content exceeds 1 MB" else null,
                    ),
                )
            }
        }
    }

    private fun time(minutes: Int) = "2026-12-%02dT%02d:%02d:00.000Z".format(1 + minutes / 1440, minutes / 60 % 24, minutes % 60)

    /** A server that has what this phone last heard from it, and an older text of the pages that wait. */
    private suspend fun standIn(db: NotesDatabase): FakeServer {
        val server = FakeServer()
        for (w in (db.workspaceDao().getAllActive() + db.workspaceDao().getDirty()).distinctBy { it.id }.filter { it.baseRev > 0 }) {
            server.seed(WorkspaceDto(w.id, if (w.dirty) "Before" else w.name, w.icon, w.sortOrder, w.createdAt, w.updatedAt, false, w.baseRev, 0, "own"))
        }
        for (p in (db.pageDao().getAllNonPurged() + db.pageDao().getDirtyPages()).distinctBy { it.id }.filter { it.baseRev > 0 }) {
            val content = if (p.dirty) "Before\n" else if (p.syncError != null) "What the server kept\n" else p.content
            server.seed(PageDto(p.id, p.parentId, p.workspaceId, p.title, p.icon, p.cover, content, p.sortOrder, p.isFavorite, p.createdAt, p.updatedAt, p.deletedAt, false, p.baseRev, 0))
        }
        return server
    }
}
