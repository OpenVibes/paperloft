package com.openvibes.notessync

import com.openvibes.notessync.data.files.FileCache

import android.app.Application
import coil.ImageLoader
import coil.ImageLoaderFactory
import com.openvibes.notessync.data.files.NoteFileFetcher
import com.openvibes.notessync.data.local.NotesDatabase
import com.openvibes.notessync.data.local.SessionStore
import com.openvibes.notessync.data.remote.ApiClient
import com.openvibes.notessync.data.remote.ServerAge
import com.openvibes.notessync.data.repository.Makers
import com.openvibes.notessync.data.repository.PageRepository
import com.openvibes.notessync.data.repository.SpaceLooks
import com.openvibes.notessync.data.repository.WorkspaceRepository
import com.openvibes.notessync.data.sync.RoomPageSyncStore
import com.openvibes.notessync.data.sync.SyncCoordinator
import com.openvibes.notessync.data.sync.SyncEngine

/** Open, so that tests can put their own database and session in. */
open class AppContainer(application: Application) {
    open val database: NotesDatabase by lazy { NotesDatabase.getInstance(application) }
    open val sessionStore: SessionStore by lazy { SessionStore(application) }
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
    val workspaceRepository: WorkspaceRepository by lazy {
        WorkspaceRepository(database) { syncCoordinator.scheduleDebouncedEditSync() }
    }
    val serverAge: ServerAge by lazy { ServerAge { apiClient.health() } }
    val makers: Makers by lazy { Makers(apiClient, serverAge) }
    val spaceLooks: SpaceLooks by lazy { SpaceLooks(application) }

    /** Everything that belongs to the account that signs out. */
    suspend fun forgetAccount() {
        pageRepository.clearAllLocalPages()
        sessionStore.clearSessionForLogout()
        makers.clear()
        spaceLooks.clear()
    }
}

open class NotesSyncApp : Application(), ImageLoaderFactory {
    lateinit var container: AppContainer
        private set

    override fun onCreate() {
        super.onCreate()
        container = makeContainer()
        container.syncCoordinator.start()
    }

    protected open fun makeContainer() = AppContainer(this)

    /** Coil also loads `nsfile://` images (uploaded files) through the app's file cache. */
    override fun newImageLoader(): ImageLoader =
        ImageLoader.Builder(this)
            .components { add(NoteFileFetcher.Factory { container.fileCache }) }
            .build()
}
