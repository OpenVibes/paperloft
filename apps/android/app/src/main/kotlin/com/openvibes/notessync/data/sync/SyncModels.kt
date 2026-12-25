package com.openvibes.notessync.data.sync

import com.openvibes.notessync.data.local.PageEntity
import com.openvibes.notessync.data.local.WorkspaceEntity
import com.openvibes.notessync.data.remote.PageDto
import com.openvibes.notessync.data.remote.SyncChangeDto
import com.openvibes.notessync.data.remote.SyncWorkspaceChangeDto
import com.openvibes.notessync.data.remote.WorkspaceDto

sealed class SyncStatus {
    abstract val pendingCount: Int
    abstract val conflictCount: Int

    data class Synced(
        val lastSyncAt: String?,
        override val pendingCount: Int = 0,
        override val conflictCount: Int = 0,
    ) : SyncStatus()

    data class Syncing(
        override val pendingCount: Int = 0,
        override val conflictCount: Int = 0,
    ) : SyncStatus()

    data class Offline(
        override val pendingCount: Int = 0,
        override val conflictCount: Int = 0,
    ) : SyncStatus()

    data class Error(
        val message: String,
        override val pendingCount: Int = 0,
        override val conflictCount: Int = 0,
    ) : SyncStatus()
}

sealed class SyncResult {
    data class Success(val pendingCount: Int, val conflictCount: Int) : SyncResult()
    data object Offline : SyncResult()
    data class Error(val message: String) : SyncResult()
}

fun WorkspaceEntity.toSyncWorkspaceChangeDto(): SyncWorkspaceChangeDto = SyncWorkspaceChangeDto(
    id = id,
    baseRev = baseRev,
    name = name,
    icon = icon,
    sortOrder = sortOrder,
    createdAt = createdAt,
    updatedAt = updatedAt,
    purged = purged,
)

fun WorkspaceDto.toEntity(
    baseRev: Int,
    dirty: Boolean,
    localVersion: Int,
    syncError: String?,
): WorkspaceEntity = WorkspaceEntity(
    id = id,
    name = name,
    icon = icon,
    sortOrder = sortOrder,
    createdAt = createdAt,
    updatedAt = updatedAt,
    purged = purged,
    rev = rev,
    seq = seq,
    baseRev = baseRev,
    dirty = dirty,
    localVersion = localVersion,
    syncError = syncError,
)

fun PageEntity.toSyncChangeDto(): SyncChangeDto = SyncChangeDto(
    id = id,
    baseRev = baseRev,
    parentId = parentId,
    workspaceId = workspaceId,
    title = title,
    icon = icon,
    cover = cover,
    content = content,
    sortOrder = sortOrder,
    isFavorite = isFavorite,
    createdAt = createdAt,
    updatedAt = updatedAt,
    deletedAt = deletedAt,
    purged = purged,
)

fun PageDto.toEntity(
    baseRev: Int,
    dirty: Boolean,
    localVersion: Int,
    syncError: String?,
): PageEntity = PageEntity(
    id = id,
    parentId = parentId,
    workspaceId = workspaceId,
    title = title,
    icon = icon,
    cover = cover,
    content = content,
    sortOrder = sortOrder,
    isFavorite = isFavorite,
    createdAt = createdAt,
    updatedAt = updatedAt,
    deletedAt = deletedAt,
    purged = purged,
    rev = rev,
    seq = seq,
    baseRev = baseRev,
    dirty = dirty,
    localVersion = localVersion,
    syncError = syncError,
)
