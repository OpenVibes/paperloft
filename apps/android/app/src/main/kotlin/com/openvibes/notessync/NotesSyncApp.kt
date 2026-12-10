package com.openvibes.notessync

import com.openvibes.notessync.data.files.FileCache

import android.app.Application
import coil.ImageLoader
import coil.ImageLoaderFactory
import com.openvibes.notessync.data.files.NoteFileFetcher
import com.openvibes.notessync.data.local.NotesDatabase
import com.openvibes.notessync.data.local.SessionStore
import com.openvibes.notessync.data.remote.ApiClient
import com.openvibes.notessync.data.repository.PageRepository
import com.openvibes.notessync.data.sync.RoomPageSyncStore
import com.openvibes.notessync.data.sync.SyncCoordinator
import com.openvibes.notessync.data.sync.SyncEngine

class AppContainer(application: Application) {
    val database: NotesDatabase by lazy { NotesDatabase.getInstance(application) }
    val sessionStore: SessionStore by lazy { SessionStore(application) }
    val apiClient: ApiClient by lazy { ApiClient(sessionStore) }
    val fileCache: FileCache by lazy { FileCache(application, apiClient) }
    val syncEngine: SyncEngine by lazy {
        SyncEngine(
            pageStore = RoomPageSyncStore(database),
            remoteApi = apiClient,
            metadataStore = sessionStore,
        )
    }
    val syncCoordinator: SyncCoordinator by lazy {
        SyncCoordinator(application, syncEngine)
    }
    val pageRepository: PageRepository by lazy {
        PageRepository(database, syncCoordinator)
    }
}

class NotesSyncApp : Application(), ImageLoaderFactory {
    lateinit var container: AppContainer
        private set

    override fun onCreate() {
        super.onCreate()
        container = AppContainer(this)
        container.syncCoordinator.start()
    }

    /** Coil also loads `nsfile://` images (uploaded files) through the app's file cache. */
    override fun newImageLoader(): ImageLoader =
        ImageLoader.Builder(this)
            .components { add(NoteFileFetcher.Factory { container.fileCache }) }
            .build()
}
