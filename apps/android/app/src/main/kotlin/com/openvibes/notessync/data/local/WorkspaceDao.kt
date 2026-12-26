package com.openvibes.notessync.data.local

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import kotlinx.coroutines.flow.Flow

@Dao
interface WorkspaceDao {

    @Query("SELECT * FROM workspaces WHERE purged = 0 ORDER BY sort_order ASC, created_at ASC, id ASC")
    fun observeActive(): Flow<List<WorkspaceEntity>>

    @Query("SELECT * FROM workspaces WHERE purged = 0 ORDER BY sort_order ASC, created_at ASC, id ASC")
    suspend fun getAllActive(): List<WorkspaceEntity>

    @Query("SELECT * FROM workspaces WHERE id = :id")
    suspend fun getById(id: String): WorkspaceEntity?

    @Query("SELECT * FROM workspaces WHERE dirty = 1 ORDER BY sort_order ASC, created_at ASC, id ASC")
    suspend fun getDirty(): List<WorkspaceEntity>

    @Query("SELECT COUNT(*) FROM workspaces WHERE dirty = 1")
    suspend fun countDirty(): Int

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsert(workspace: WorkspaceEntity)

    @Query("DELETE FROM workspaces WHERE id = :id")
    suspend fun deleteById(id: String)

    @Query("DELETE FROM workspaces")
    suspend fun deleteAll()

    @Query("UPDATE pages SET workspace_id = NULL WHERE workspace_id = :workspaceId")
    suspend fun clearWorkspaceFromPages(workspaceId: String)

    @Query("UPDATE pages SET workspace_id = :to, dirty = 1, local_version = local_version + 1 WHERE workspace_id = :from")
    suspend fun movePages(from: String, to: String)
}
