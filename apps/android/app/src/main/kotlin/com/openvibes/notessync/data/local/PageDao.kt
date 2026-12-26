package com.openvibes.notessync.data.local

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import kotlinx.coroutines.flow.Flow

@Dao
interface PageDao {

    /**
     * Every page for lists, the tree and breadcrumbs. `content` holds only the beginning (enough for a
     * preview line): this runs again after every keystroke and sync, and reading all the text of all pages
     * each time made typing and changing pages slow. Never write one of these rows back; use [getById].
     */
    @Query(
        "SELECT id, parent_id, title, icon, substr(content, 1, 600) AS content, sort_order, is_favorite, " +
            "created_at, updated_at, deleted_at, purged, rev, seq, base_rev, dirty, local_version, sync_error, cover, workspace_id " +
            "FROM pages WHERE purged = 0"
    )
    fun observeAllNonPurged(): Flow<List<PageEntity>>

    @Query("SELECT * FROM pages WHERE id = :id AND purged = 0")
    fun observeById(id: String): Flow<PageEntity?>

    @Query("SELECT * FROM pages WHERE id = :id")
    suspend fun getById(id: String): PageEntity?

    @Query("SELECT * FROM pages WHERE purged = 0")
    suspend fun getAllNonPurged(): List<PageEntity>

    @Query("SELECT * FROM pages WHERE workspace_id = :workspaceId AND purged = 0")
    suspend fun getInWorkspace(workspaceId: String): List<PageEntity>

    /** The pages with this in the title or the whole text; `%` and `_` in it are escaped with a backslash. */
    @Query(
        "SELECT id FROM pages WHERE purged = 0 AND deleted_at IS NULL " +
            "AND (title LIKE :pattern ESCAPE '\\' OR content LIKE :pattern ESCAPE '\\')"
    )
    suspend fun idsContaining(pattern: String): List<String>

    @Query("SELECT * FROM pages WHERE dirty = 1")
    suspend fun getDirtyPages(): List<PageEntity>

    @Query("SELECT COUNT(*) FROM pages WHERE dirty = 1")
    fun observeDirtyCount(): Flow<Int>

    @Query("SELECT COUNT(*) FROM pages WHERE dirty = 1")
    suspend fun countDirty(): Int

    @Query(
        "SELECT COUNT(*) FROM pages WHERE purged = 0 AND deleted_at IS NULL " +
            "AND (title LIKE '% (conflict copy)' OR title = '(conflict copy)')"
    )
    fun observeConflictCount(): Flow<Int>

    @Query(
        "SELECT COUNT(*) FROM pages WHERE purged = 0 AND deleted_at IS NULL " +
            "AND (title LIKE '% (conflict copy)' OR title = '(conflict copy)')"
    )
    suspend fun countConflicts(): Int

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsert(page: PageEntity)

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsertAll(pages: List<PageEntity>)

    @Query("DELETE FROM pages WHERE id = :id")
    suspend fun deleteById(id: String)

    @Query("DELETE FROM pages WHERE id IN (:ids)")
    suspend fun deleteByIds(ids: List<String>)

    @Query("DELETE FROM pages")
    suspend fun deleteAll()

    @Query(
        "SELECT pages.* FROM pages " +
            "JOIN pages_fts ON pages.rowid = pages_fts.rowid " +
            "WHERE pages_fts MATCH :ftsQuery AND pages.purged = 0 " +
            "ORDER BY pages.updated_at DESC LIMIT 40"
    )
    suspend fun searchFts(ftsQuery: String): List<PageEntity>

    @Query(
        "SELECT * FROM pages " +
            "WHERE purged = 0 AND (title LIKE :pattern OR content LIKE :pattern) " +
            "ORDER BY updated_at DESC LIMIT 40"
    )
    suspend fun searchLikeFallback(pattern: String): List<PageEntity>
}
