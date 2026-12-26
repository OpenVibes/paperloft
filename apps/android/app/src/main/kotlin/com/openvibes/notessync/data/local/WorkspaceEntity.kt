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
    /** [OWN], or [APP] for a collection: the place for what the app [appName] writes (CONTRACT §2.3). */
    @ColumnInfo(name = "kind", defaultValue = OWN)
    val kind: String = OWN,
    @ColumnInfo(name = "app_name")
    val appName: String? = null,
    @ColumnInfo(name = "color")
    val color: String? = null,
    @ColumnInfo(name = "cover")
    val cover: String? = null,
    /**
     * Which of [KNOWS_COLOR] and [KNOWS_COVER] this phone has heard of. What it doesn't know stays out of a
     * push, or an edit made before the first full sync would clear it on the server.
     */
    @ColumnInfo(name = "known", defaultValue = "0")
    val known: Int = 0,
) {
    val isCollection: Boolean get() = kind == APP

    /** App names are compared without regard to case and outer spaces. */
    fun isCollectionOf(app: String): Boolean = isCollection && appName?.trim().equals(app.trim(), ignoreCase = true)

    /** What the app calls it. */
    val noun: String get() = if (isCollection) "collection" else "workspace"

    companion object {
        const val OWN = "own"
        const val APP = "app"
        const val KNOWS_COLOR = 1
        const val KNOWS_COVER = 2
        const val KNOWS_ALL = 3
    }
}
