package com.openvibes.notessync.data.repository

import androidx.room.withTransaction
import com.openvibes.notessync.data.local.NotesDatabase
import com.openvibes.notessync.data.local.PageEntity
import com.openvibes.notessync.data.local.WorkspaceEntity
import com.openvibes.notessync.util.TimeUtil
import kotlinx.coroutines.flow.Flow

/** What [WorkspaceRepository.delete] did, which is what taking it back needs. */
class DeletedWorkspace(
    val workspace: WorkspaceEntity,
    /** The parent of each page that was in it. */
    val parents: Map<String, String?>,
    /** The pages it moved to the Trash. The others in there were there before. */
    val trashed: Set<String>,
    val at: String,
)

/** Workspaces and collections: both are rows of one table, and collections are only ever made by the server. */
class WorkspaceRepository(
    private val database: NotesDatabase,
    private val onEdit: () -> Unit,
) {
    private val pages = database.pageDao()
    private val dao = database.workspaceDao()

    /** Both kinds, in the order of the drawer. */
    fun observeActive(): Flow<List<WorkspaceEntity>> = dao.observeActive()

    suspend fun get(id: String): WorkspaceEntity? = dao.getById(id)

    suspend fun create(name: String, icon: String? = null): WorkspaceEntity {
        val now = TimeUtil.nowUtcMs()
        val created = database.withTransaction {
            WorkspaceEntity(
                id = TimeUtil.newUuid(),
                name = name.trim().take(MAX_NAME_CHARS).ifEmpty { "Untitled" },
                icon = icon?.takeIf { it.isNotBlank() },
                sortOrder = (dao.getAllActive().maxOfOrNull { it.sortOrder } ?: 0.0) + 1024.0,
                createdAt = now,
                updatedAt = now,
                dirty = true,
                localVersion = 1,
                known = WorkspaceEntity.KNOWS_ALL,
            ).also { dao.upsert(it) }
        }
        onEdit()
        return created
    }

    suspend fun rename(id: String, name: String) {
        val clean = name.trim().take(MAX_NAME_CHARS)
        if (clean.isNotEmpty()) change(id) { it.copy(name = clean) }
    }

    suspend fun setIcon(id: String, icon: String?) = change(id) { it.copy(icon = icon?.takeIf(String::isNotBlank)) }

    suspend fun setColor(id: String, color: String?) =
        change(id) { it.copy(color = color, known = it.known or WorkspaceEntity.KNOWS_COLOR) }

    suspend fun setCover(id: String, cover: String?) =
        change(id) { it.copy(cover = cover, known = it.known or WorkspaceEntity.KNOWS_COVER) }

    private suspend fun change(id: String, edit: (WorkspaceEntity) -> WorkspaceEntity) {
        val changed = database.withTransaction {
            val now = dao.getById(id)?.takeUnless { it.purged } ?: return@withTransaction false
            val new = edit(now)
            if (new == now) return@withTransaction false
            dao.upsert(new.edited())
            true
        }
        if (changed) onEdit()
    }

    private fun WorkspaceEntity.edited() =
        copy(updatedAt = maxOf(TimeUtil.nowUtcMs(), updatedAt), dirty = true, localVersion = localVersion + 1, syncError = null)

    /** A page that only changes its place wasn't edited, so it keeps its `updated_at`. */
    private fun PageEntity.moved() = copy(dirty = true, localVersion = localVersion + 1, syncError = null)

    /** Deletes a workspace or collection, never a page: its pages go to Personal, or with [trash] into the Trash. */
    suspend fun delete(id: String, trash: Boolean = false): DeletedWorkspace? {
        val deleted = database.withTransaction {
            val old = dao.getById(id)?.takeUnless { it.purged } ?: return@withTransaction null
            val now = TimeUtil.nowUtcMs()
            val inside = pages.getInWorkspace(id)
            // At the top, as the drawer sees it: without a parent, or with one this phone doesn't have.
            val top = if (!trash) emptySet() else inside.filter { p ->
                p.deletedAt == null && (p.parentId == null || pages.getById(p.parentId)?.purged != false)
            }.map { it.id }.toSet()
            for (p in inside) {
                pages.upsert(p.moved().copy(workspaceId = null, deletedAt = if (p.id in top) now else p.deletedAt))
            }
            if (old.rev == 0) dao.deleteById(id) else dao.upsert(old.copy(purged = true).edited())
            DeletedWorkspace(old, inside.associate { it.id to it.parentId }, top, now)
        }
        if (deleted != null) onEdit()
        return deleted
    }

    /**
     * Takes [delete] back and returns the id the workspace has now. The server never brings a deleted id back, so
     * once it knows, this makes a new one, or uses the collection the app has made since. Pages that went
     * somewhere else meanwhile stay there.
     */
    suspend fun bringBack(deleted: DeletedWorkspace): String {
        val old = deleted.workspace
        val home = database.withTransaction {
            val here = dao.getById(old.id)
            val home = when {
                here != null -> old.id.also { if (here.purged) dao.upsert(here.copy(purged = false).edited()) }
                else -> dao.getAllActive().firstOrNull { old.appName != null && it.isCollectionOf(old.appName) }?.id
                    ?: (if (old.rev > 0) TimeUtil.newUuid() else old.id).also {
                        dao.upsert(old.copy(id = it, rev = 0, seq = 0, baseRev = 0).edited())
                    }
            }
            val live = dao.getAllActive().map { it.id }.toSet()
            for ((id, parent) in deleted.parents) {
                val p = pages.getById(id) ?: continue
                if (p.purged || p.parentId != parent || (p.workspaceId != null && p.workspaceId in live)) continue
                val restore = id in deleted.trashed && p.deletedAt == deleted.at
                pages.upsert(p.moved().copy(workspaceId = home, deletedAt = if (restore) null else p.deletedAt))
            }
            home
        }
        onEdit()
        return home
    }

    companion object {
        const val MAX_NAME_CHARS = 120
    }
}
