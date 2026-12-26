package com.openvibes.notessync.data.sync

import androidx.room.withTransaction
import com.openvibes.notessync.data.local.NotesDatabase
import com.openvibes.notessync.data.local.PageEntity
import com.openvibes.notessync.data.local.WorkspaceEntity

class RoomPageSyncStore(
    private val database: NotesDatabase,
) : PageSyncStore {
    private val dao = database.pageDao()
    private val wsDao = database.workspaceDao()

    override suspend fun <T> runInTransaction(block: suspend () -> T): T =
        database.withTransaction(block)

    override suspend fun getDirtyPages(): List<PageEntity> = dao.getDirtyPages()

    override suspend fun getById(id: String): PageEntity? = dao.getById(id)

    override suspend fun upsert(page: PageEntity) = dao.upsert(page)

    override suspend fun deleteById(id: String) = dao.deleteById(id)

    override suspend fun countDirty(): Int = dao.countDirty() + wsDao.countDirty()

    override suspend fun countConflicts(): Int = dao.countConflicts()

    override suspend fun getDirtyWorkspaces(): List<WorkspaceEntity> = wsDao.getDirty()

    override suspend fun getWorkspaceById(id: String): WorkspaceEntity? = wsDao.getById(id)

    override suspend fun upsertWorkspace(workspace: WorkspaceEntity) = wsDao.upsert(workspace)

    override suspend fun deleteWorkspaceById(id: String) = wsDao.deleteById(id)

    override suspend fun clearWorkspaceFromPages(workspaceId: String) = wsDao.clearWorkspaceFromPages(workspaceId)

    override suspend fun movePagesToWorkspace(from: String, to: String) = wsDao.movePages(from, to)
}
