package com.openvibes.notessync.data.repository

import androidx.room.withTransaction
import com.openvibes.notessync.data.local.FtsQuerySanitizer
import com.openvibes.notessync.data.local.NotesDatabase
import com.openvibes.notessync.data.local.PageEntity
import com.openvibes.notessync.data.local.WorkspaceEntity
import com.openvibes.notessync.data.sync.SyncCoordinator
import com.openvibes.notessync.util.ConflictTitleHelper
import com.openvibes.notessync.util.TimeUtil
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map

class PageRepository(
    private val database: NotesDatabase,
    private val syncCoordinator: SyncCoordinator,
) {
    private val dao = database.pageDao()
    private val wsDao = database.workspaceDao()

    fun observeActiveWorkspaces(): Flow<List<WorkspaceEntity>> = wsDao.observeActive()

    suspend fun createWorkspace(name: String, icon: String? = null): WorkspaceEntity {
        val cleanName = name.trim().take(120).ifEmpty { "Untitled" }
        val now = TimeUtil.nowUtcMs()
        val created = database.withTransaction {
            val existing = wsDao.getAllActive()
            val sortOrder = if (existing.isEmpty()) 1024.0 else existing.maxOf { it.sortOrder } + 1024.0
            val entity = WorkspaceEntity(
                id = TimeUtil.newUuid(),
                name = cleanName,
                icon = icon?.takeIf { it.isNotBlank() },
                sortOrder = sortOrder,
                createdAt = now,
                updatedAt = now,
                purged = false,
                rev = 0,
                seq = 0,
                baseRev = 0,
                dirty = true,
                localVersion = 1,
                syncError = null,
            )
            wsDao.upsert(entity)
            entity
        }
        syncCoordinator.scheduleDebouncedEditSync()
        return created
    }

    suspend fun renameWorkspace(workspaceId: String, newName: String) {
        val clean = newName.trim().take(120)
        if (clean.isEmpty()) return
        val now = TimeUtil.nowUtcMs()
        database.withTransaction {
            val current = wsDao.getById(workspaceId) ?: return@withTransaction
            if (current.name == clean) return@withTransaction
            wsDao.upsert(
                current.copy(
                    name = clean,
                    updatedAt = now,
                    dirty = true,
                    localVersion = current.localVersion + 1,
                    syncError = null,
                )
            )
        }
        syncCoordinator.scheduleDebouncedEditSync()
    }

    suspend fun setWorkspaceIcon(workspaceId: String, icon: String?) {
        val clean = icon?.takeIf { it.isNotBlank() }
        val now = TimeUtil.nowUtcMs()
        database.withTransaction {
            val current = wsDao.getById(workspaceId) ?: return@withTransaction
            if (current.icon == clean) return@withTransaction
            wsDao.upsert(
                current.copy(
                    icon = clean,
                    updatedAt = now,
                    dirty = true,
                    localVersion = current.localVersion + 1,
                    syncError = null,
                )
            )
        }
        syncCoordinator.scheduleDebouncedEditSync()
    }

    /** Returns what [bringBackWorkspace] needs to undo it. */
    suspend fun deleteWorkspace(workspaceId: String): DeletedWorkspace? {
        val now = TimeUtil.nowUtcMs()
        var deleted: DeletedWorkspace? = null
        database.withTransaction {
            val current = wsDao.getById(workspaceId) ?: return@withTransaction
            val pagesInWs = dao.getAllNonPurged().filter { it.workspaceId == workspaceId }
            deleted = DeletedWorkspace(current, pagesInWs.map { it.id })
            for (p in pagesInWs) {
                dao.upsert(
                    p.copy(
                        workspaceId = null,
                        updatedAt = now,
                        dirty = true,
                        localVersion = p.localVersion + 1,
                        syncError = null,
                    )
                )
            }
            if (current.rev == 0) {
                wsDao.deleteById(workspaceId)
            } else {
                wsDao.upsert(
                    current.copy(
                        name = "",
                        icon = null,
                        purged = true,
                        updatedAt = now,
                        dirty = true,
                        localVersion = current.localVersion + 1,
                        syncError = null,
                    )
                )
            }
        }
        syncCoordinator.scheduleDebouncedEditSync()
        return deleted
    }

    class DeletedWorkspace(val workspace: WorkspaceEntity, val pageIds: List<String>)

    /** The server never reuses a deleted workspace's id, so it comes back as a new one with the same pages. */
    suspend fun bringBackWorkspace(deleted: DeletedWorkspace) {
        val now = TimeUtil.nowUtcMs()
        database.withTransaction {
            val old = deleted.workspace
            val again = old.copy(id = TimeUtil.newUuid(), updatedAt = now, purged = false, rev = 0, seq = 0,
                baseRev = 0, dirty = true, localVersion = 1, syncError = null)
            wsDao.upsert(again)
            for (id in deleted.pageIds) {
                val page = dao.getById(id) ?: continue
                if (page.purged || page.workspaceId != null) continue
                dao.upsert(page.copy(workspaceId = again.id, updatedAt = now, dirty = true,
                    localVersion = page.localVersion + 1, syncError = null))
            }
        }
        syncCoordinator.scheduleDebouncedEditSync()
    }

    fun observeAllNonPurged(): Flow<List<PageEntity>> = dao.observeAllNonPurged()

    fun observeActivePages(): Flow<List<PageEntity>> =
        dao.observeAllNonPurged().map { PageTreeHelper.activePages(it) }

    fun observeTrashedPages(): Flow<List<PageEntity>> =
        dao.observeAllNonPurged().map { PageTreeHelper.trashedPages(it) }

    fun observePage(id: String): Flow<PageEntity?> = dao.observeById(id)

    suspend fun getPage(id: String): PageEntity? = dao.getById(id)

    suspend fun getAllActivePages(): List<PageEntity> =
        PageTreeHelper.activePages(dao.getAllNonPurged())

    suspend fun createPage(
        parentId: String? = null,
        workspaceId: String? = null,
        title: String = "",
        icon: String? = null,
        content: String = "",
    ): PageEntity {
        val now = TimeUtil.nowUtcMs()
        val created = database.withTransaction {
            val allActive = PageTreeHelper.activePages(dao.getAllNonPurged())
            val liveWsIds = wsDao.getAllActive().map { it.id }.toSet()
            val byId = allActive.associateBy { it.id }
            val effWorkspaceId = if (parentId != null) {
                PageTreeHelper.effectiveWorkspaceId(parentId, byId, liveWsIds)
            } else {
                workspaceId?.takeIf { it in liveWsIds }
            }
            val siblings = if (parentId != null) {
                allActive.filter { it.parentId == parentId }
            } else {
                allActive.filter { it.parentId == null && it.workspaceId == effWorkspaceId }
            }
            val sortOrder = PageTreeHelper.nextAppendSortOrder(siblings)
            val entity = PageEntity(
                id = TimeUtil.newUuid(),
                parentId = parentId,
                workspaceId = effWorkspaceId,
                title = title.take(MAX_TITLE_CHARS),
                icon = icon,
                content = content,
                sortOrder = sortOrder,
                isFavorite = false,
                createdAt = now,
                updatedAt = now,
                deletedAt = null,
                purged = false,
                rev = 0,
                seq = 0,
                baseRev = 0,
                dirty = true,
                localVersion = 1,
                syncError = null,
            )
            dao.upsert(entity)
            entity
        }
        syncCoordinator.scheduleDebouncedEditSync()
        return created
    }

    suspend fun updateTitleAndContent(
        pageId: String,
        title: String,
        content: String,
    ): Int? {
        val trimmedTitle = title.take(MAX_TITLE_CHARS)
        val now = TimeUtil.nowUtcMs()
        var changed = false
        var version: Int? = null
        database.withTransaction {
            val current = dao.getById(pageId) ?: return@withTransaction
            version = current.localVersion
            if (current.title == trimmedTitle && current.content == content) return@withTransaction
            version = current.localVersion + 1
            dao.upsert(
                current.copy(
                    title = trimmedTitle,
                    content = content,
                    updatedAt = now,
                    dirty = true,
                    localVersion = current.localVersion + 1,
                    syncError = null,
                )
            )
            changed = true
        }
        if (changed) {
            syncCoordinator.scheduleDebouncedEditSync()
        }
        return version
    }

    suspend fun renamePage(pageId: String, newTitle: String) {
        val trimmedTitle = newTitle.take(MAX_TITLE_CHARS)
        val now = TimeUtil.nowUtcMs()
        database.withTransaction {
            val current = dao.getById(pageId) ?: return@withTransaction
            dao.upsert(
                current.copy(
                    title = trimmedTitle,
                    updatedAt = now,
                    dirty = true,
                    localVersion = current.localVersion + 1,
                    syncError = null,
                )
            )
        }
        syncCoordinator.scheduleDebouncedEditSync()
    }

    suspend fun resolveConflictSuffix(pageId: String) {
        val current = dao.getById(pageId) ?: return
        val resolved = ConflictTitleHelper.stripConflictSuffix(current.title)
        if (resolved != current.title) {
            renamePage(pageId, resolved)
        }
    }

    suspend fun setIcon(pageId: String, icon: String?) {
        val now = TimeUtil.nowUtcMs()
        database.withTransaction {
            val current = dao.getById(pageId) ?: return@withTransaction
            if (current.icon == icon) return@withTransaction
            dao.upsert(
                current.copy(
                    icon = icon,
                    updatedAt = now,
                    dirty = true,
                    localVersion = current.localVersion + 1,
                    syncError = null,
                )
            )
        }
        syncCoordinator.scheduleDebouncedEditSync()
    }

    suspend fun setCover(pageId: String, cover: String?) {
        val now = TimeUtil.nowUtcMs()
        database.withTransaction {
            val current = dao.getById(pageId) ?: return@withTransaction
            if (current.cover == cover) return@withTransaction
            dao.upsert(
                current.copy(
                    cover = cover,
                    updatedAt = now,
                    dirty = true,
                    localVersion = current.localVersion + 1,
                    syncError = null,
                )
            )
        }
        syncCoordinator.scheduleDebouncedEditSync()
    }

    suspend fun toggleFavorite(pageId: String) {
        val now = TimeUtil.nowUtcMs()
        database.withTransaction {
            val current = dao.getById(pageId) ?: return@withTransaction
            dao.upsert(
                current.copy(
                    isFavorite = !current.isFavorite,
                    updatedAt = now,
                    dirty = true,
                    localVersion = current.localVersion + 1,
                    syncError = null,
                )
            )
        }
        syncCoordinator.scheduleDebouncedEditSync()
    }

    suspend fun movePage(
        pageId: String,
        newParentId: String?,
        newWorkspaceId: String? = null,
        changeWorkspace: Boolean = false,
    ): Boolean {
        val now = TimeUtil.nowUtcMs()
        var moved = false
        database.withTransaction {
            val all = dao.getAllNonPurged()
            val current = all.find { it.id == pageId } ?: return@withTransaction
            val liveWsIds = wsDao.getAllActive().map { it.id }.toSet()
            val byId = all.associateBy { it.id }

            val subtreeIds = PageTreeHelper.collectSubtreeIds(all, pageId)
            if (newParentId != null && newParentId in subtreeIds) {
                return@withTransaction
            }

            val resolvedWorkspaceId = when {
                newParentId != null -> PageTreeHelper.effectiveWorkspaceId(newParentId, byId, liveWsIds)
                changeWorkspace -> newWorkspaceId?.takeIf { it in liveWsIds }
                else -> current.workspaceId?.takeIf { it in liveWsIds }
            }

            if (current.parentId == newParentId && current.workspaceId == resolvedWorkspaceId) return@withTransaction

            val active = PageTreeHelper.activePages(all)
            val targetSiblings = if (newParentId != null) {
                active.filter { it.parentId == newParentId && it.id != pageId }
            } else {
                active.filter { it.parentId == null && it.workspaceId == resolvedWorkspaceId && it.id != pageId }
            }
            val sortOrder = PageTreeHelper.nextAppendSortOrder(targetSiblings)

            dao.upsert(
                current.copy(
                    parentId = newParentId,
                    workspaceId = resolvedWorkspaceId,
                    sortOrder = sortOrder,
                    updatedAt = now,
                    dirty = true,
                    localVersion = current.localVersion + 1,
                    syncError = null,
                )
            )
            moved = true
        }
        if (moved) {
            syncCoordinator.scheduleDebouncedEditSync()
        }
        return moved
    }

    /** Puts a page back exactly where [old] says it was (undo of a move). */
    suspend fun putBack(old: PageEntity) {
        val now = TimeUtil.nowUtcMs()
        database.withTransaction {
            val current = dao.getById(old.id) ?: return@withTransaction
            val live = wsDao.getAllActive().map { it.id }.toSet()
            dao.upsert(
                current.copy(
                    parentId = old.parentId?.takeIf { dao.getById(it)?.purged == false },
                    workspaceId = old.workspaceId?.takeIf { it in live },
                    sortOrder = old.sortOrder,
                    updatedAt = now,
                    dirty = true,
                    localVersion = current.localVersion + 1,
                    syncError = null,
                )
            )
        }
        syncCoordinator.scheduleDebouncedEditSync()
    }

    suspend fun moveToTrash(pageId: String) {
        val now = TimeUtil.nowUtcMs()
        database.withTransaction {
            val current = dao.getById(pageId) ?: return@withTransaction
            if (current.deletedAt != null) return@withTransaction
            dao.upsert(
                current.copy(
                    deletedAt = now,
                    updatedAt = now,
                    dirty = true,
                    localVersion = current.localVersion + 1,
                    syncError = null,
                )
            )
        }
        syncCoordinator.scheduleDebouncedEditSync()
    }

    suspend fun restoreFromTrash(pageId: String) {
        val now = TimeUtil.nowUtcMs()
        database.withTransaction {
            val current = dao.getById(pageId) ?: return@withTransaction
            if (current.deletedAt == null) return@withTransaction
            dao.upsert(
                current.copy(
                    deletedAt = null,
                    updatedAt = now,
                    dirty = true,
                    localVersion = current.localVersion + 1,
                    syncError = null,
                )
            )
        }
        syncCoordinator.scheduleDebouncedEditSync()
    }

    suspend fun purgePage(pageId: String) {
        val now = TimeUtil.nowUtcMs()
        var needsSync = false
        database.withTransaction {
            val all = dao.getAllNonPurged()
            val root = all.find { it.id == pageId } ?: return@withTransaction
            val subtreeIds = PageTreeHelper.collectSubtreeIds(all, pageId)
            val byId = all.associateBy { it.id }

            if (root.rev == 0) {
                // Never synced: delete root and unsynced descendants locally;
                // if any descendant somehow had rev > 0, purge it via sync.
                val unsyncedIds = subtreeIds.filter { (byId[it]?.rev ?: 0) == 0 }
                if (unsyncedIds.isNotEmpty()) {
                    dao.deleteByIds(unsyncedIds)
                }
                val syncedDescendants = subtreeIds.mapNotNull { byId[it] }.filter { it.rev > 0 }
                for (desc in syncedDescendants) {
                    dao.upsert(
                        desc.copy(
                            title = "",
                            content = "",
                            icon = null,
                            cover = null,
                            deletedAt = desc.deletedAt ?: now,
                            updatedAt = now,
                            purged = true,
                            dirty = true,
                            localVersion = desc.localVersion + 1,
                            syncError = null,
                        )
                    )
                    needsSync = true
                }
            } else {
                // Pushing purged=true on root deletes root + descendants on server.
                // Delete rev==0 descendants locally now, hide synced descendants locally, and push root.
                val unsyncedIds = subtreeIds.filter { it != pageId && (byId[it]?.rev ?: 0) == 0 }
                if (unsyncedIds.isNotEmpty()) {
                    dao.deleteByIds(unsyncedIds)
                }
                for (descId in subtreeIds) {
                    if (descId == pageId) continue
                    val desc = byId[descId] ?: continue
                    if (desc.rev > 0) {
                        dao.upsert(
                            desc.copy(
                                purged = true,
                                dirty = false,
                                title = "",
                                content = "",
                                icon = null,
                                cover = null,
                            )
                        )
                    }
                }
                dao.upsert(
                    root.copy(
                        title = "",
                        content = "",
                        icon = null,
                        cover = null,
                        deletedAt = root.deletedAt ?: now,
                        updatedAt = now,
                        purged = true,
                        dirty = true,
                        localVersion = root.localVersion + 1,
                        syncError = null,
                    )
                )
                needsSync = true
            }
        }
        if (needsSync) {
            syncCoordinator.triggerSyncNow()
        } else {
            syncCoordinator.scheduleDebouncedEditSync()
        }
    }

    suspend fun emptyTrash() {
        val trashed = PageTreeHelper.trashedPages(dao.getAllNonPurged())
        for (page in trashed) {
            purgePage(page.id)
        }
    }

    suspend fun clearAllLocalPages() {
        dao.deleteAll()
        wsDao.deleteAll()
    }

    suspend fun searchLocal(query: String, includeTrash: Boolean = false): List<PageEntity> {
        val trimmed = query.trim()
        if (trimmed.isEmpty()) return emptyList()

        val ftsQuery = FtsQuerySanitizer.toFtsMatchQuery(trimmed)
        val rawMatches = if (ftsQuery != null) {
            dao.searchFts(ftsQuery)
        } else {
            dao.searchLikeFallback("%$trimmed%")
        }

        if (includeTrash) return rawMatches
        val allNonPurged = dao.getAllNonPurged()
        val hiddenIds = PageTreeHelper.hiddenTrashedSubtreeIds(allNonPurged)
        return rawMatches.filter { it.id !in hiddenIds }
    }

    companion object {
        const val MAX_TITLE_CHARS = 500
    }
}
