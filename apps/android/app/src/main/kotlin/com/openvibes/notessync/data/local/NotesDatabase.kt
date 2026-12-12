package com.openvibes.notessync.data.local

import android.content.Context
import androidx.room.Database
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.migration.Migration
import androidx.sqlite.db.SupportSQLiteDatabase

@Database(
    entities = [PageEntity::class, PageFtsEntity::class],
    version = 2,
    exportSchema = true,
)
abstract class NotesDatabase : RoomDatabase() {
    abstract fun pageDao(): PageDao

    companion object {
        /** 0.3.0: page covers. (SessionStore pulls everything again once, see its cursor schema.) */
        val MIGRATION_1_2 = object : Migration(1, 2) {
            override fun migrate(db: SupportSQLiteDatabase) {
                db.execSQL("ALTER TABLE pages ADD COLUMN cover TEXT")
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
                ).addMigrations(MIGRATION_1_2).build().also { instance = it }
            }
        }
    }
}
