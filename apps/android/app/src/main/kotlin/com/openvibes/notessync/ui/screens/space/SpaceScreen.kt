package com.openvibes.notessync.ui.screens.space

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.EditNote
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.openvibes.notessync.data.local.PageEntity
import com.openvibes.notessync.data.local.WorkspaceEntity
import com.openvibes.notessync.data.remote.MadeBy
import com.openvibes.notessync.data.repository.Makers
import com.openvibes.notessync.data.repository.PageTreeHelper
import com.openvibes.notessync.data.repository.SpaceLook
import com.openvibes.notessync.ui.components.BarButton
import com.openvibes.notessync.ui.components.Cover
import com.openvibes.notessync.ui.components.NoteActions
import com.openvibes.notessync.ui.components.PageActionSheet
import com.openvibes.notessync.ui.components.StatusBarIcons
import com.openvibes.notessync.ui.components.WorkspaceActionSheet
import com.openvibes.notessync.ui.components.WorkspaceCoverSheet
import com.openvibes.notessync.ui.components.pagesCounted
import com.openvibes.notessync.ui.components.randomCover
import com.openvibes.notessync.ui.components.tint
import com.openvibes.notessync.util.TimeUtil
import kotlinx.coroutines.delay

private val BAR = 56.dp
internal val SPACE_COVER = 160.dp

/** A workspace or a collection as a page: its cover, icon and name, then its pages as cards or a list. */
@Composable
fun SpaceScreen(
    space: WorkspaceEntity,
    pages: List<PageEntity>,
    workspaces: List<WorkspaceEntity>,
    look: SpaceLook,
    onLook: (SpaceLook) -> Unit,
    madeBy: Map<String, MadeBy>,
    serverIsOld: Boolean,
    drawerOpen: Boolean,
    actions: NoteActions,
    /** The pages with these words anywhere in them. The lists only hold the beginning of each page. */
    findText: suspend (String) -> Set<String>,
    onNeedMakers: suspend (List<PageEntity>) -> Unit,
    onUploadCover: (Uri) -> Unit,
    onNavigateBack: () -> Unit,
) {
    var menu by remember { mutableStateOf(false) }
    var rename by remember { mutableStateOf(false) }
    var icon by remember { mutableStateOf(false) }
    var coverPicker by remember { mutableStateOf(false) }
    var pageMenu by remember { mutableStateOf<PageEntity?>(null) }
    var query by rememberSaveable { mutableStateOf("") }
    var written by remember { mutableStateOf<Set<String>>(emptySet()) }
    val pickCover = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { if (it != null) onUploadCover(it) }

    val byId = remember(pages) { pages.associateBy { it.id } }
    val live = remember(workspaces) { workspaces.map { it.id }.toSet() }
    val inside = remember(byId, live, space.id) { pages.filter { PageTreeHelper.effectiveWorkspaceId(it.id, byId, live) == space.id } }
    val children = remember(inside) { inside.groupBy { it.parentId } }
    val top = remember(inside) { inside.filter { it.parentId == null || it.parentId !in byId } }
    val words = query.trim()
    LaunchedEffect(words, pages) {
        if (words.isNotEmpty()) { delay(120); written = findText(words) } else written = emptySet()
    }
    val shown = remember(inside, top, words, written, look.sort) {
        look.sorted(
            if (words.isEmpty()) top
            else inside.filter { it.title.ifBlank { "Untitled" }.contains(words, ignoreCase = true) || it.id in written }
        )
    }
    LaunchedEffect(look.mode, top.size) { if (look.mode == SpaceLook.Mode.LIST) onNeedMakers(top) }

    fun note(page: PageEntity, list: Boolean): String {
        val path = PageTreeHelper.breadcrumbsFor(page.id, byId).joinToString(" › ") { it.title.ifBlank { "Untitled" } }
        val subs = children[page.id]?.size ?: 0
        return listOfNotNull(
            TimeUtil.formatRelativeTime(page.updatedAt),
            if (list) Makers.name(page, madeBy) else null,
            path.ifEmpty { null } ?: if (subs > 0) "$subs sub-page" + (if (subs == 1) "" else "s") else null,
        ).joinToString("  ·  ")
    }

    val cover = if (serverIsOld) null else Cover.parse(space.cover)
    val grid = rememberLazyGridState()
    val density = LocalDensity.current
    val statusBar = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
    val gone by remember(cover != null) {
        derivedStateOf {
            val end = with(density) { (if (cover != null) SPACE_COVER - BAR else 1.dp).toPx() }
            if (grid.firstVisibleItemIndex > 0) 1f else (grid.firstVisibleItemScrollOffset / end).coerceIn(0f, 1f)
        }
    }
    val titleGone by remember(cover != null) {
        derivedStateOf {
            val at = with(density) { (if (cover != null) SPACE_COVER + 70.dp else 100.dp).toPx() }
            grid.firstVisibleItemIndex > 0 || grid.firstVisibleItemScrollOffset > at
        }
    }
    val barTitle by animateFloatAsState(if (titleGone) 1f else 0f, label = "title")
    val over = if (cover != null) 1f - ((gone - 0.75f) / 0.25f).coerceIn(0f, 1f) else 0f
    StatusBarIcons(light = over > 0.5f && cover?.isPale == false && !drawerOpen)

    Surface(color = MaterialTheme.colorScheme.background) {
        BoxWithConstraints(Modifier.fillMaxSize()) {
            val side = ((maxWidth - 960.dp) / 2).coerceAtLeast(20.dp)
            val cards = look.mode == SpaceLook.Mode.CARDS
            LazyVerticalGrid(
                // Larger text needs wider cards.
                columns = if (cards) GridCells.Adaptive(150.dp * density.fontScale.coerceIn(1f, 1.6f)) else GridCells.Fixed(1),
                state = grid,
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(start = side, end = side, top = if (cover == null) statusBar + BAR else 0.dp, bottom = 120.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalArrangement = Arrangement.spacedBy(if (cards) 12.dp else 0.dp),
            ) {
                item(key = "top", span = { GridItemSpan(maxLineSpan) }) {
                    SpaceTop(
                        space = space,
                        about = listOfNotNull(
                            if (inside.isNotEmpty()) pagesCounted(inside.size) else null,
                            if (space.isCollection) "What ${space.appName ?: "the app"} writes lands here" else null,
                        ).joinToString("  ·  "),
                        cover = cover,
                        side = side,
                        coverHeight = SPACE_COVER + statusBar,
                        canCover = !serverIsOld,
                        onIcon = { icon = true },
                        onName = { rename = true },
                        onCover = { coverPicker = true },
                        onAddCover = { actions.setWorkspaceCover(space.id, randomCover()) },
                    )
                }
                if (inside.isNotEmpty()) {
                    item(key = "tools", span = { GridItemSpan(maxLineSpan) }) {
                        // The list has no gaps between its rows; without this the search box would jump when switching.
                        Box(Modifier.padding(top = if (cards) 0.dp else 12.dp)) { SpaceTools(space.name, query, { query = it }, look, onLook) }
                    }
                }
                if (shown.isEmpty()) {
                    item(key = "nothing", span = { GridItemSpan(maxLineSpan) }) {
                        Text(
                            when {
                                words.isNotEmpty() -> "No page in ${space.name} has “$words” in it."
                                space.isCollection -> "Nothing here yet. The next page ${space.appName ?: "the app"} writes appears here, and you can move pages in yourself."
                                else -> "Nothing here yet. Tap the round button to write the first page."
                            },
                            style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(top = 18.dp),
                        )
                    }
                }
                items(shown, key = { it.id }, contentType = { look.mode }) { page ->
                    if (cards) PageCard(page, space.tint, note(page, false), { actions.open(page.id) }, { pageMenu = page })
                    else PageListRow(page, note(page, true), { actions.open(page.id) }, { pageMenu = page })
                }
            }

            Row(
                Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.background.copy(alpha = if (cover != null) 1f - over else 1f))
                    .statusBarsPadding().height(BAR).padding(horizontal = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                BarButton(Icons.AutoMirrored.Outlined.ArrowBack, "Back", onNavigateBack, over = over)
                Text(
                    listOfNotNull(space.icon, space.name).joinToString(" "),
                    style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f).padding(horizontal = 6.dp).alpha(barTitle),
                )
                BarButton(Icons.Outlined.MoreHoriz, "Options for ${space.name}", { menu = true }, over = over)
            }

            Box(Modifier.align(Alignment.BottomEnd).navigationBarsPadding().padding(end = 16.dp, bottom = 16.dp)) {
                FloatingActionButton(
                    onClick = { actions.create(null, space.id) },
                    shape = CircleShape,
                    containerColor = MaterialTheme.colorScheme.inverseSurface,
                    contentColor = MaterialTheme.colorScheme.inverseOnSurface,
                ) { Icon(Icons.Outlined.EditNote, contentDescription = "New page", modifier = Modifier.size(28.dp)) }
            }
        }
    }

    if (menu) {
        WorkspaceActionSheet(space, inside.size, actions, { menu = false }, onItsPage = true, serverIsOld = serverIsOld,
            onUploadCover = { pickCover.launch(arrayOf("image/*")) })
    }
    if (coverPicker) WorkspaceCoverSheet(space, actions, { pickCover.launch(arrayOf("image/*")) }) { coverPicker = false }
    SpaceEdits(space, actions, rename, { rename = false }, icon, { icon = false })
    pageMenu?.let { target -> PageActionSheet(byId[target.id] ?: target, pages, workspaces, actions) { pageMenu = null } }
}
