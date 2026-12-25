package com.openvibes.notessync.data.local

import android.content.Context
import androidx.room.Database
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.migration.Migration
import androidx.sqlite.db.SupportSQLiteDatabase

@Database(
    entities = [PageEntity::class, PageFtsEntity::class, WorkspaceEntity::class],
    version = 3,
    exportSchema = true,
)
abstract class NotesDatabase : RoomDatabase() {
    abstract fun pageDao(): PageDao
    abstract fun workspaceDao(): WorkspaceDao

    companion object {
        /** 0.3.0: page covers. (SessionStore pulls everything again once, see its cursor schema.) */
        val MIGRATION_1_2 = object : Migration(1, 2) {
            override fun migrate(db: SupportSQLiteDatabase) {
                db.execSQL("ALTER TABLE pages ADD COLUMN cover TEXT")
            }
        }

        /** 0.5.0: workspaces table and workspace_id on pages. */
        val MIGRATION_2_3 = object : Migration(2, 3) {
            override fun migrate(db: SupportSQLiteDatabase) {
                db.execSQL("ALTER TABLE pages ADD COLUMN workspace_id TEXT")
                db.execSQL("CREATE INDEX IF NOT EXISTS `index_pages_workspace_id` ON `pages` (`workspace_id`)")
                db.execSQL(
                    "CREATE TABLE IF NOT EXISTS `workspaces` (" +
                        "`id` TEXT NOT NULL, " +
                        "`name` TEXT NOT NULL, " +
                        "`icon` TEXT, " +
                        "`sort_order` REAL NOT NULL, " +
                        "`created_at` TEXT NOT NULL, " +
                        "`updated_at` TEXT NOT NULL, " +
                        "`purged` INTEGER NOT NULL, " +
                        "`rev` INTEGER NOT NULL, " +
                        "`seq` INTEGER NOT NULL, " +
                        "`base_rev` INTEGER NOT NULL, " +
                        "`dirty` INTEGER NOT NULL, " +
                        "`local_version` INTEGER NOT NULL, " +
                        "`sync_error` TEXT, " +
                        "PRIMARY KEY(`id`))"
                )
            }
        }

        @Volatile
        private var instance: NotesDatabase? = null

        fun getInstance(context: Context): NotesDatabase {
            return instance ?: synchronized(this) {
                instance ?: Room.databaseBuilder(
                    context.applicationContext,
                    NotesDatabase::class.java,
                    "notessync.db",
                ).addMigrations(MIGRATION_1_2, MIGRATION_2_3).build().also { instance = it }
            }
        }
    }
}
