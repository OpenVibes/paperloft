package com.openvibes.notessync.data.local

import androidx.room.ColumnInfo
import androidx.room.Entity
import androidx.room.PrimaryKey

@Entity(tableName = "workspaces")
data class WorkspaceEntity(
    @PrimaryKey
    @ColumnInfo(name = "id")
    val id: String,
    @ColumnInfo(name = "name")
    val name: String,
    @ColumnInfo(name = "icon")
    val icon: String? = null,
    @ColumnInfo(name = "sort_order")
    val sortOrder: Double,
    @ColumnInfo(name = "created_at")
    val createdAt: String,
    @ColumnInfo(name = "updated_at")
    val updatedAt: String,
    @ColumnInfo(name = "purged")
    val purged: Boolean = false,
    @ColumnInfo(name = "rev")
    val rev: Int = 0,
    @ColumnInfo(name = "seq")
    val seq: Int = 0,
    @ColumnInfo(name = "base_rev")
    val baseRev: Int = 0,
    @ColumnInfo(name = "dirty")
    val dirty: Boolean = false,
    @ColumnInfo(name = "local_version")
    val localVersion: Int = 0,
    @ColumnInfo(name = "sync_error")
    val syncError: String? = null,
)
