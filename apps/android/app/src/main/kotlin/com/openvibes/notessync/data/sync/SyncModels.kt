package com.openvibes.notessync.data.sync

import com.openvibes.notessync.data.local.PageEntity
import com.openvibes.notessync.data.local.WorkspaceEntity
import com.openvibes.notessync.data.remote.PageDto
import com.openvibes.notessync.data.remote.SyncChangeDto
import com.openvibes.notessync.data.remote.SyncWorkspaceChangeDto
import com.openvibes.notessync.data.remote.WorkspaceDto
import kotlinx.serialization.json.JsonPrimitive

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
    // The server takes these two only when it makes the workspace.
    kind = kind.takeIf { baseRev == 0 },
    appName = appName.takeIf { baseRev == 0 },
    color = JsonPrimitive(color).takeIf { known and WorkspaceEntity.KNOWS_COLOR != 0 },
    cover = JsonPrimitive(cover).takeIf { known and WorkspaceEntity.KNOWS_COVER != 0 },
)

/** [was] is what the phone has: an older server says nothing of kind and look, and that must not clear them. */
fun WorkspaceDto.toEntity(
    baseRev: Int,
    dirty: Boolean,
    localVersion: Int,
    syncError: String?,
    was: WorkspaceEntity? = null,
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
    kind = kind ?: was?.kind ?: WorkspaceEntity.OWN,
    appName = if (kind != null) appName else was?.appName,
    color = if (kind != null) color else was?.color,
    cover = if (kind != null) cover else was?.cover,
    known = if (kind != null) WorkspaceEntity.KNOWS_ALL else was?.known ?: 0,
)

/** Takes over what this phone doesn't know yet, and leaves its own unsent edit alone. */
fun WorkspaceEntity.learningFrom(dto: WorkspaceDto): WorkspaceEntity = if (dto.kind == null) this else copy(
    kind = dto.kind,
    appName = dto.appName,
    color = if (known and WorkspaceEntity.KNOWS_COLOR != 0) color else dto.color,
    cover = if (known and WorkspaceEntity.KNOWS_COVER != 0) cover else dto.cover,
    known = WorkspaceEntity.KNOWS_ALL,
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
