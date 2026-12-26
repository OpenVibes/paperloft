package com.openvibes.notessync.ui.components

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.AutoAwesome
import androidx.compose.material.icons.outlined.ChevronRight
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.Home
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalDrawerSheet
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.openvibes.notessync.R
import com.openvibes.notessync.data.local.PageEntity
import com.openvibes.notessync.data.local.WorkspaceEntity
import com.openvibes.notessync.data.repository.PageTreeHelper
import com.openvibes.notessync.data.repository.PageTreeNode
import com.openvibes.notessync.data.sync.SyncStatus
import com.openvibes.notessync.util.ConflictTitleHelper
import com.openvibes.notessync.util.TimeUtil

private data class TreeRow(val node: PageTreeNode, val open: Boolean)

private fun flatten(roots: List<PageTreeNode>, open: Map<String, Boolean>): List<TreeRow> {
    val rows = mutableListOf<TreeRow>()
    fun add(node: PageTreeNode) {
        val isOpen = open[node.page.id] == true
        rows += TreeRow(node, isOpen)
        if (isOpen) node.children.forEach(::add)
    }
    roots.forEach(::add)
    return rows
}

/**
 * The sidebar: Favorites, the workspaces, then Personal (pages in no workspace), which is a section of its own
 * and always open, then the collections, once there is one. A tap on a workspace opens or closes it; a long
 * press on anything shows what it can do.
 */
@Composable
fun SidebarDrawerContent(
    username: String?,
    workspaces: List<WorkspaceEntity>,
    pages: List<PageEntity>,
    trashedCount: Int,
    selectedPageId: String?,
    selectedSpaceId: String?,
    serverIsOld: Boolean,
    currentRoute: String,
    syncStatus: SyncStatus,
    actions: NoteActions,
    onHome: () -> Unit,
    onSearch: () -> Unit,
    onAskAi: () -> Unit,
    onTrash: () -> Unit,
    onSettings: () -> Unit,
    onSyncNow: () -> Unit,
) {
    val openPages = remember { mutableStateMapOf<String, Boolean>() }
    val closedWorkspaces = remember { mutableStateMapOf<String, Boolean>() }
    var pageMenu by remember { mutableStateOf<PageEntity?>(null) }
    var workspaceMenu by remember { mutableStateOf<WorkspaceEntity?>(null) }
    var newWorkspace by remember { mutableStateOf(false) }

    val (collections, own) = remember(workspaces) { workspaces.partition { it.isCollection } }
    val live = remember(workspaces) { workspaces.map { it.id }.toSet() }
    val byId = remember(pages) { pages.associateBy { it.id } }
    val favorites = remember(pages) { pages.filter { it.isFavorite }.sortedWith(PageTreeHelper.PAGE_ORDER_COMPARATOR) }
    val trees = remember(pages, workspaces) { workspaces.associate { it.id to PageTreeHelper.buildTreeForWorkspace(pages, it.id, live) } }
    val personal = remember(pages, live) { PageTreeHelper.buildTreeForWorkspace(pages, null, live) }

    // The open page is always visible in the tree.
    LaunchedEffect(selectedPageId) {
        val id = selectedPageId ?: return@LaunchedEffect
        PageTreeHelper.breadcrumbsFor(id, byId).forEach { openPages[it.id] = true }
        PageTreeHelper.effectiveWorkspaceId(id, byId, live)?.let { closedWorkspaces.remove(it) }
    }

    ModalDrawerSheet(
        modifier = Modifier.width(316.dp),
        drawerContainerColor = MaterialTheme.colorScheme.surfaceContainer,
        drawerShape = RoundedCornerShape(topEnd = 24.dp, bottomEnd = 24.dp),
    ) {
        Column(Modifier.fillMaxHeight()) {
            Row(Modifier.padding(start = 20.dp, end = 20.dp, top = 14.dp, bottom = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                AppMark(34.dp)
                Spacer(Modifier.width(12.dp))
                Column {
                    Text("Paperloft", style = MaterialTheme.typography.titleLarge)
                    if (!username.isNullOrBlank()) {
                        Text(username, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
            NavRow(Icons.Outlined.Home, "Home", currentRoute == "home", onHome)
            NavRow(Icons.Outlined.Search, "Search", currentRoute == "search", onSearch)
            NavRow(Icons.Outlined.AutoAwesome, "Ask AI", currentRoute.startsWith("ask_ai"), onAskAi)

            LazyColumn(Modifier.weight(1f).fillMaxWidth(), contentPadding = PaddingValues(top = 6.dp, bottom = 16.dp)) {
                fun tree(prefix: String, roots: List<PageTreeNode>, base: Int) =
                    items(flatten(roots, openPages), key = { "$prefix-${it.node.page.id}" }) { row ->
                        val page = row.node.page
                        PageRow(
                            page = page,
                            depth = base + row.node.depth,
                            selected = page.id == selectedPageId,
                            open = if (row.node.children.isEmpty()) null else row.open,
                            onToggle = { openPages[page.id] = !row.open },
                            onClick = { actions.open(page.id) },
                            onLongClick = { pageMenu = page },
                            modifier = Modifier.animateItem(),
                        )
                    }

                fun space(ws: WorkspaceEntity) {
                    val closed = closedWorkspaces[ws.id] == true
                    item(key = "ws-${ws.id}") {
                        WorkspaceRow(
                            workspace = ws,
                            selected = ws.id == selectedSpaceId,
                            count = if (closed) PageTreeHelper.countPagesInWorkspace(pages, ws.id, live) else null,
                            onToggle = { closedWorkspaces[ws.id] = !closed },
                            onLongClick = { workspaceMenu = ws },
                            onAdd = { closedWorkspaces.remove(ws.id); actions.create(null, ws.id) },
                            modifier = Modifier.animateItem(),
                        )
                    }
                    if (!closed) {
                        val roots = trees[ws.id].orEmpty()
                        if (roots.isEmpty()) item(key = "ws-none-${ws.id}") { EmptyRow("New page", 1) { actions.create(null, ws.id) } }
                        tree("ws-${ws.id}", roots, 1)
                    }
                }

                if (favorites.isNotEmpty()) {
                    item(key = "favorites") { SectionHeader("Favorites") }
                    items(favorites, key = { "fav-${it.id}" }) { page ->
                        PageRow(page, 0, page.id == selectedPageId, null, {}, { actions.open(page.id) }, { pageMenu = page })
                    }
                }

                item(key = "workspaces") { SectionHeader("Workspaces", "New workspace") { newWorkspace = true } }
                if (own.isEmpty()) {
                    item(key = "no-workspaces") { EmptyRow("Group pages by project or topic") { newWorkspace = true } }
                }
                own.forEach(::space)

                item(key = "personal") { SectionHeader("Personal", "New page in Personal") { actions.create(null, null) } }
                if (personal.isEmpty()) item(key = "no-personal") { EmptyRow("New page") { actions.create(null, null) } }
                tree("own", personal, 0)

                if (collections.isNotEmpty()) {
                    item(key = "collections") { SectionHeader("Collections") }
                    collections.forEach(::space)
                }
            }

            Row(
                Modifier.fillMaxWidth().padding(start = 12.dp, end = 10.dp, top = 6.dp, bottom = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                SyncLine(syncStatus, onSyncNow, Modifier.weight(1f))
                BarButton(Icons.Outlined.DeleteOutline, if (trashedCount > 0) "Trash, $trashedCount pages" else "Trash", onTrash,
                    tint = MaterialTheme.colorScheme.onSurfaceVariant)
                BarButton(Icons.Outlined.Settings, "Settings", onSettings, tint = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }

    pageMenu?.let { target -> PageActionSheet(byId[target.id] ?: target, pages, workspaces, actions) { pageMenu = null } }
    workspaceMenu?.let {
        WorkspaceActionSheet(it, PageTreeHelper.countPagesInWorkspace(pages, it.id, live), actions, { workspaceMenu = null }, serverIsOld = serverIsOld)
    }
    if (newWorkspace) NewWorkspaceDialog(actions.createWorkspace) { newWorkspace = false }
}

/** The app's icon, drawn small. */
@Composable
fun AppMark(size: Dp, modifier: Modifier = Modifier) {
    Image(
        painter = painterResource(R.drawable.ic_launcher_foreground),
        contentDescription = null,
        modifier = modifier.size(size).clip(RoundedCornerShape(size * 0.26f)).background(Color(0xFFFCD344)).scale(1.45f),
    )
}

@Composable
private fun Modifier.sidebarRow(selected: Boolean = false) = this
    .fillMaxWidth()
    .padding(horizontal = 10.dp)
    .clip(RoundedCornerShape(10.dp))
    .background(if (selected) MaterialTheme.colorScheme.onSurface.copy(alpha = 0.07f) else Color.Transparent)

@Composable
private fun NavRow(icon: ImageVector, label: String, selected: Boolean, onClick: () -> Unit) {
    Row(
        Modifier.sidebarRow(selected).clickable(onClick = onClick).height(42.dp).padding(horizontal = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, contentDescription = null, modifier = Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Spacer(Modifier.width(12.dp))
        Text(label, style = MaterialTheme.typography.bodyLarge, fontWeight = if (selected) FontWeight.Medium else FontWeight.Normal)
    }
}

@Composable
private fun SectionHeader(title: String, addLabel: String? = null, onAdd: () -> Unit = {}) {
    Row(
        Modifier.fillMaxWidth().padding(start = 22.dp, end = 12.dp, top = 14.dp).height(34.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        SectionTitle(title, Modifier.weight(1f))
        if (addLabel != null) PlusButton(addLabel, onAdd)
    }
}

@Composable
private fun PlusButton(label: String, onClick: () -> Unit) {
    Box(
        Modifier.size(36.dp).clip(CircleShape).clickable(onClick = onClick).semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        Icon(Icons.Outlined.Add, contentDescription = null, modifier = Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun WorkspaceRow(
    workspace: WorkspaceEntity,
    selected: Boolean,
    count: Int?,
    onToggle: () -> Unit,
    onLongClick: () -> Unit,
    onAdd: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val haptics = LocalHapticFeedback.current
    Row(
        modifier
            .sidebarRow(selected)
            .combinedClickable(
                onClickLabel = if (count == null) "Close" else "Open",
                onLongClickLabel = "Options",
                onLongClick = { haptics.performHapticFeedback(HapticFeedbackType.LongPress); onLongClick() },
                onClick = onToggle,
            )
            .height(40.dp)
            .padding(start = 12.dp, end = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        PageGlyph(workspace.icon ?: "📁", 20.dp)
        Spacer(Modifier.width(12.dp))
        Text(workspace.name, style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.SemiBold, maxLines = 1,
            overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        if (count != null) {
            Text("$count", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(end = 14.dp))
        } else {
            PlusButton("New page in ${workspace.name}", onAdd)
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun PageRow(
    page: PageEntity,
    depth: Int,
    selected: Boolean,
    /** null = no sub-pages. */
    open: Boolean?,
    onToggle: () -> Unit,
    onClick: () -> Unit,
    onLongClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val haptics = LocalHapticFeedback.current
    Row(
        modifier
            .sidebarRow(selected)
            .combinedClickable(
                onLongClickLabel = "Page options",
                onLongClick = { haptics.performHapticFeedback(HapticFeedbackType.LongPress); onLongClick() },
                onClick = onClick,
            )
            .height(40.dp)
            .padding(start = 12.dp + 18.dp * depth, end = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        PageGlyph(page.icon, 19.dp)
        Spacer(Modifier.width(12.dp))
        Text(page.title.ifBlank { "Untitled" }, style = MaterialTheme.typography.bodyLarge,
            fontWeight = if (selected) FontWeight.Medium else FontWeight.Normal,
            maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        if (ConflictTitleHelper.isConflictCopy(page.title)) {
            ConflictBadge(Modifier.padding(horizontal = 6.dp))
        }
        if (!page.syncError.isNullOrBlank()) {
            Icon(Icons.Outlined.ErrorOutline, contentDescription = "Not synced", tint = MaterialTheme.colorScheme.error,
                modifier = Modifier.padding(end = 6.dp).size(16.dp))
        }
        if (open != null) {
            val turn by animateFloatAsState(if (open) 90f else 0f, label = "arrow")
            Box(
                Modifier.size(36.dp).clip(CircleShape).clickable(onClick = onToggle)
                    .semantics { contentDescription = if (open) "Hide sub-pages" else "Show sub-pages" },
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.Outlined.ChevronRight, contentDescription = null, modifier = Modifier.size(18.dp).rotate(turn),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.8f))
            }
        }
    }
}

@Composable
private fun EmptyRow(text: String, depth: Int = 0, onClick: () -> Unit) {
    Row(
        Modifier.sidebarRow().clickable(onClick = onClick).height(40.dp).padding(start = 12.dp + 18.dp * depth),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Outlined.Add, contentDescription = null, modifier = Modifier.size(19.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Spacer(Modifier.width(12.dp))
        Text(text, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** What sync is doing in one line. Changes still waiting and conflicts come before the time. */
fun syncLabel(status: SyncStatus): String {
    val parts = mutableListOf<String>()
    if (status.pendingCount > 0) parts += "${status.pendingCount} to sync"
    if (status.conflictCount > 0) parts += if (status.conflictCount == 1) "1 conflict" else "${status.conflictCount} conflicts"
    when (status) {
        is SyncStatus.Syncing -> parts.add(0, "Syncing…")
        is SyncStatus.Offline -> parts.add(0, "Offline")
        is SyncStatus.Error -> return status.message
        is SyncStatus.Synced -> if (parts.isEmpty()) parts += "Synced " + TimeUtil.formatRelativeTime(status.lastSyncAt)
    }
    return parts.joinToString(" · ").trim()
}

@Composable
private fun SyncLine(status: SyncStatus, onClick: () -> Unit, modifier: Modifier = Modifier) {
    val dot = when (status) {
        is SyncStatus.Synced -> Color(0xFF3AA76D)
        is SyncStatus.Syncing -> MaterialTheme.colorScheme.primary
        is SyncStatus.Offline -> MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f)
        is SyncStatus.Error -> MaterialTheme.colorScheme.error
    }
    Row(
        modifier.clip(RoundedCornerShape(10.dp)).clickable(onClickLabel = "Sync now", onClick = onClick).height(40.dp).padding(horizontal = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(7.dp).clip(CircleShape).background(dot))
        Spacer(Modifier.width(10.dp))
        Text(syncLabel(status), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}
