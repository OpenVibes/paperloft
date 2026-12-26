package com.openvibes.notessync.collections

import android.app.Application
import androidx.room.Room
import com.openvibes.notessync.data.local.NotesDatabase
import com.openvibes.notessync.data.local.PageEntity
import com.openvibes.notessync.data.local.WorkspaceEntity
import com.openvibes.notessync.data.remote.ApiClient
import com.openvibes.notessync.data.remote.AuthResponse
import com.openvibes.notessync.data.remote.AuthSessionAccessor
import com.openvibes.notessync.data.sync.RoomPageSyncStore
import com.openvibes.notessync.data.sync.SyncEngine
import com.openvibes.notessync.data.sync.SyncMetadataStore
import com.openvibes.notessync.util.TimeUtil
import kotlinx.coroutines.runBlocking
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.io.File

/**
 * Makes a database for [UpgradeCheckTest] with the code of an OLDER version: copy this one file, and the
 * Robolectric lines of `app/build.gradle.kts` and `gradle/libs.versions.toml`, into a checkout of that version
 * (it only uses what 0.8.0 has) and run it there against a throwaway server, with `-Dpaperloft.make=/tmp/old.db
 * -Dpaperloft.live=http://127.0.0.1:8805`.
 */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class, sdk = [35])
class UpgradeMakeTest {
    private class Session(private val url: String) : AuthSessionAccessor {
        var auth: AuthResponse? = null
        override suspend fun getBaseUrl() = url
        override suspend fun getAccessToken() = auth?.accessToken
        override suspend fun getRefreshToken() = auth?.refreshToken
        override suspend fun onTokensRefreshed(response: AuthResponse) { auth = response }
        override suspend fun onSessionExpired() {}
    }

    private class Meta : SyncMetadataStore {
        private val id = TimeUtil.newUuid()
        private var at = 0L
        override suspend fun hasCredentials() = true
        override suspend fun getDeviceId() = id
        override suspend fun getCursor() = at
        override suspend fun setCursor(cursor: Long) { at = cursor }
        override suspend fun setLastSyncAt(isoTimestamp: String) {}
    }

    @Test fun make() = runBlocking {
        val path = System.getProperty("paperloft.make")
        val url = System.getProperty("paperloft.live")
        assumeTrue("paperloft.make and paperloft.live not set", path != null && url != null)
        val file = File(path!!)
        for (end in listOf("", "-wal", "-shm", ".login")) File(path + end).delete()
        val name = "upgrade_" + TimeUtil.newUuid().take(8)
        val password = TimeUtil.newUuid()
        File("$path.login").writeText("$name\n$password")
        val here = Session(url!!).also { it.auth = ApiClient(it).register(url, name, password, "Old phone") }
        val there = Session(url).also { it.auth = ApiClient(it).login(url, name, password, "Other") }
        fun open(f: File?) = (if (f == null) Room.inMemoryDatabaseBuilder(RuntimeEnvironment.getApplication(), NotesDatabase::class.java)
        else Room.databaseBuilder(RuntimeEnvironment.getApplication(), NotesDatabase::class.java, f.path)).allowMainThreadQueries().build()
        val db = open(file)
        val other = open(null)
        val me = SyncEngine(RoomPageSyncStore(db), ApiClient(here), Meta())
        val them = SyncEngine(RoomPageSyncStore(other), ApiClient(there), Meta())

        val spaces = listOf("Garden", "Studio", "Trips").mapIndexed { i, title ->
            WorkspaceEntity(TimeUtil.newUuid(), title, "🌿".takeIf { i < 2 }, 1024.0 * (i + 1), TimeUtil.nowUtcMs(), TimeUtil.nowUtcMs(), dirty = true, localVersion = 1)
                .also { db.workspaceDao().upsert(it) }.id
        }
        fun new(title: String, parent: String?, space: String?, order: Double, content: String) = PageEntity(
            TimeUtil.newUuid(), parent, title, null, content, order, false, TimeUtil.nowUtcMs(), TimeUtil.nowUtcMs(), null, false, 0, 0, 0, true, 1, null, null, space,
        )
        fun text(i: Int) = "# Page $i\n\nLine one of $i.\n\nLine two of $i.\n"
        val ids = mutableListOf<String>()
        for (i in 0 until 330) {
            val depth = i % 6 // a chain of up to six, then a new top-level page
            val p = new("Page $i", if (depth == 0) null else ids[i - 1], if (i % 24 < 18) spaces[i % 24 / 6] else null, i * 10.0, text(i)).copy(
                icon = "📄".takeIf { i % 3 == 0 }, isFavorite = i % 40 == 0,
                cover = if (i % 7 == 0) listOf("preset:dunes", "preset:loft", "https://example.com/a.png#y=20")[i / 7 % 3] else null,
                deletedAt = if (i % 37 == 11) TimeUtil.nowUtcMs() else null,
            )
            db.pageDao().upsert(p)
            ids += p.id
        }
        me.syncNow(); them.syncNow(); me.syncNow()

        suspend fun edit(d: NotesDatabase, i: Int, change: (PageEntity) -> PageEntity) {
            val p = d.pageDao().getById(ids[i])!!
            d.pageDao().upsert(change(p).copy(updatedAt = TimeUtil.nowUtcMs(), dirty = true, localVersion = p.localVersion + 1))
        }
        // Another device changes two pages, one of them in the same line as this phone does next.
        edit(other, 60) { it.copy(content = "# Page 60\n\nTheirs.\n\nLine two of 60.\n") }
        edit(other, 61) { it.copy(content = text(61) + "\nAdded there.\n") }
        them.syncNow()

        // Not sent yet when the update comes.
        edit(db, 60) { it.copy(content = "# Page 60\n\nMine.\n\nLine two of 60.\n") }
        edit(db, 61) { it.copy(content = "Written here.\n\n" + text(61)) }
        for (i in listOf(3, 100, 200)) edit(db, i) { it.copy(content = text(i) + "\nAnd a third.\n") }
        edit(db, 120) { it.copy(title = "Another title") }
        edit(db, 121) { it.copy(cover = "preset:tiles") }
        edit(db, 130) { it.copy(deletedAt = TimeUtil.nowUtcMs()) }
        edit(db, 144) { it.copy(parentId = null, workspaceId = spaces[2], sortOrder = 9999.0) }
        db.pageDao().upsert(new("New below", ids[5], db.pageDao().getById(ids[5])!!.workspaceId, 1.0, "Written offline.\n"))
        db.pageDao().upsert(new("New", null, spaces[0], 5000.0, "Written offline too.\n"))
        val studio = db.workspaceDao().getById(spaces[1])!!
        db.workspaceDao().upsert(studio.copy(name = "Studio, renamed", updatedAt = TimeUtil.nowUtcMs(), dirty = true, localVersion = studio.localVersion + 1))
        println("made ${db.pageDao().getAllNonPurged().size} pages, ${db.pageDao().countDirty()} waiting")
        db.close(); other.close()
    }
}
