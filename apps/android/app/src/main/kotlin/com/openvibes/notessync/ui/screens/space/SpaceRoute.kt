package com.openvibes.notessync.ui.screens.space

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.openvibes.notessync.AppContainer
import com.openvibes.notessync.data.files.PreparedFile
import com.openvibes.notessync.data.local.PageEntity
import com.openvibes.notessync.data.local.WorkspaceEntity
import com.openvibes.notessync.ui.components.NoteActions
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/** [SpaceScreen] with the app's data behind it. */
@Composable
fun SpaceRoute(
    id: String,
    container: AppContainer,
    workspaces: List<WorkspaceEntity>,
    pages: List<PageEntity>,
    serverIsOld: Boolean,
    drawerOpen: Boolean,
    actions: NoteActions,
    say: (String) -> Unit,
    onGone: () -> Unit,
    onNavigateBack: () -> Unit,
) {
    val space = workspaces.find { it.id == id }
    if (space == null) {
        // Deleted on another device. An empty list is only the moment before the first one arrives.
        LaunchedEffect(workspaces) { if (container.workspaceRepository.get(id)?.purged != false) onGone() }
        return
    }
    val scope = rememberCoroutineScope()
    val resolver = LocalContext.current.contentResolver
    val madeBy by container.makers.known.collectAsStateWithLifecycle()
    var look by remember(id) { mutableStateOf(container.spaceLooks.of(id)) }
    SpaceScreen(
        space = space,
        pages = pages,
        workspaces = workspaces,
        look = look,
        onLook = { look = it; container.spaceLooks.set(id, it) },
        madeBy = madeBy,
        serverIsOld = serverIsOld,
        drawerOpen = drawerOpen,
        actions = actions,
        findText = container.pageRepository::idsContaining,
        onNeedMakers = { container.makers.learn(id, it) },
        onUploadCover = { uri ->
            say("Uploading cover…")
            scope.launch {
                try {
                    val file = PreparedFile.load(resolver, uri)
                    val up = container.apiClient.uploadFile(file.bytes, file.filename, file.mimeType)
                    container.fileCache.store(up.id, file.bytes)
                    actions.setWorkspaceCover(id, "nsfile://${up.id}")
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    say("Could not upload the cover: ${e.message ?: "unknown error"}")
                }
            }
        },
        onNavigateBack = onNavigateBack,
    )
}
