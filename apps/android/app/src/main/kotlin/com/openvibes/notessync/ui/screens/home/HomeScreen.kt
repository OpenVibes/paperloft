package com.openvibes.notessync.ui.screens.home

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AutoAwesome
import androidx.compose.material.icons.outlined.CloudOff
import androidx.compose.material.icons.outlined.EditNote
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.Menu
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.coerceAtLeast
import androidx.compose.ui.unit.dp
import com.openvibes.notessync.data.local.PageEntity
import com.openvibes.notessync.data.local.WorkspaceEntity
import com.openvibes.notessync.data.repository.PageTreeHelper
import com.openvibes.notessync.data.sync.SyncStatus
import com.openvibes.notessync.ui.components.BarButton
import com.openvibes.notessync.ui.components.ConflictBadge
import com.openvibes.notessync.ui.components.CoverThumb
import com.openvibes.notessync.ui.components.NoteActions
import com.openvibes.notessync.ui.components.PageActionSheet
import com.openvibes.notessync.ui.components.PageGlyph
import com.openvibes.notessync.ui.components.PageTile
import com.openvibes.notessync.ui.components.QuietNote
import com.openvibes.notessync.ui.components.SectionTitle
import com.openvibes.notessync.ui.components.WorkspaceActionSheet
import com.openvibes.notessync.util.ConflictTitleHelper
import com.openvibes.notessync.util.TimeUtil
import kotlinx.coroutines.delay
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

private const val PERSONAL = "personal"

/** "Today", "Yesterday", … for the list of recent pages. */
internal fun dayGroup(updatedAt: String, today: LocalDate = LocalDate.now(), zone: ZoneId = ZoneId.systemDefault()): String {
    val day = (TimeUtil.parseInstant(updatedAt) ?: Instant.EPOCH).atZone(zone).toLocalDate()
    return when {
        !day.isBefore(today) -> "Today"
        day == today.minusDays(1) -> "Yesterday"
        day.isAfter(today.minusDays(7)) -> "Last 7 days"
        day.isAfter(today.minusDays(30)) -> "Last 30 days"
        else -> "Earlier"
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun HomeScreen(
    workspaces: List<WorkspaceEntity>,
    activePages: List<PageEntity>,
    syncStatus: SyncStatus,
    authExpired: Boolean,
    showDrawerButton: Boolean,
    serverIsOld: Boolean,
    actions: NoteActions,
    onOpenDrawer: () -> Unit,
    onOpenSearch: () -> Unit,
    onOpenAskAi: () -> Unit,
    onSyncNow: () -> Unit,
    onReSignIn: () -> Unit,
) {
    // null = every page, PERSONAL = pages in no workspace, otherwise a workspace's id
    var filter by rememberSaveable { mutableStateOf<String?>(null) }
    var pageMenu by remember { mutableStateOf<PageEntity?>(null) }
    var workspaceMenu by remember { mutableStateOf<WorkspaceEntity?>(null) }

    val live = remember(workspaces) { workspaces.map { it.id }.toSet() }
    val byId = remember(activePages) { activePages.associateBy { it.id } }
    val workspace = workspaces.find { it.id == filter }
    if (filter != null && filter != PERSONAL && workspace == null && workspaces.isNotEmpty()) filter = null

    val shown = remember(activePages, filter, live) {
        when (filter) {
            null -> activePages
            PERSONAL -> activePages.filter { PageTreeHelper.effectiveWorkspaceId(it.id, byId, live) == null }
            else -> activePages.filter { PageTreeHelper.effectiveWorkspaceId(it.id, byId, live) == filter }
        }
    }
    val favorites = remember(shown) { shown.filter { it.isFavorite }.sortedWith(PageTreeHelper.PAGE_ORDER_COMPARATOR) }
    val recent = remember(shown) {
        shown.sortedByDescending { it.updatedAt }.take(40).groupBy { dayGroup(it.updatedAt) }
    }
    val title = workspace?.name ?: if (filter == PERSONAL) "Personal" else "Notes"

    val list = rememberLazyListState()
    val scrolled by remember { derivedStateOf { list.firstVisibleItemIndex > 0 || list.firstVisibleItemScrollOffset > 90 } }
    val barTitle by animateFloatAsState(if (scrolled) 1f else 0f, label = "title")

    var refreshing by remember { mutableStateOf(false) }
    LaunchedEffect(refreshing, syncStatus) {
        if (refreshing && syncStatus !is SyncStatus.Syncing) { delay(500); refreshing = false }
    }

    Scaffold(
        contentWindowInsets = WindowInsets(0),
        topBar = {
            Row(
                Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.background).statusBarsPadding()
                    .height(56.dp).padding(horizontal = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (showDrawerButton) BarButton(Icons.Outlined.Menu, "Open menu", onOpenDrawer) else Spacer(Modifier.width(12.dp))
                Text(title, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f).padding(horizontal = 6.dp).alpha(barTitle))
                if (workspace != null) BarButton(Icons.Outlined.MoreHoriz, "Options for ${workspace.name}", { workspaceMenu = workspace })
                BarButton(Icons.Outlined.AutoAwesome, "Ask AI", onOpenAskAi)
            }
        },
        floatingActionButton = {
            FloatingActionButton(
                onClick = { actions.create(null, workspace?.id) },
                shape = CircleShape,
                containerColor = MaterialTheme.colorScheme.inverseSurface,
                contentColor = MaterialTheme.colorScheme.inverseOnSurface,
                modifier = Modifier.padding(bottom = 28.dp),
            ) { Icon(Icons.Outlined.EditNote, contentDescription = "New page", modifier = Modifier.size(28.dp)) }
        },
    ) { padding ->
        PullToRefreshBox(
            isRefreshing = refreshing,
            onRefresh = { refreshing = true; onSyncNow() },
            modifier = Modifier.fillMaxSize().padding(padding),
        ) {
            BoxWithConstraints(Modifier.fillMaxSize()) {
                // On a tablet the notes stay a readable width in the middle.
                val side = ((maxWidth - 760.dp) / 2).coerceAtLeast(20.dp)
                LazyColumn(state = list, modifier = Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 120.dp)) {
                    item(key = "title") {
                        Column(Modifier.padding(horizontal = side)) {
                            Text(title, style = MaterialTheme.typography.headlineLarge, maxLines = 1, overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.padding(top = 4.dp, bottom = 14.dp))
                            SearchPill(onOpenSearch)
                        }
                    }
                    notice(syncStatus, authExpired, side, onSyncNow, onReSignIn)

                    if (workspaces.isNotEmpty()) {
                        item(key = "filters") {
                            LazyRow(
                                Modifier.padding(top = 14.dp),
                                contentPadding = PaddingValues(horizontal = side),
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                item { FilterPill("All", null, filter == null) { filter = null } }
                                item { FilterPill("Personal", null, filter == PERSONAL) { filter = PERSONAL } }
                                items(workspaces.sortedBy { it.isCollection }, key = { it.id }) { ws ->
                                    FilterPill(ws.name, ws.icon, filter == ws.id) { filter = ws.id }
                                }
                            }
                        }
                    }

                    if (favorites.isNotEmpty()) {
                        item(key = "favorites-title") { SectionTitle("Favorites", Modifier.padding(start = side, top = 26.dp, bottom = 12.dp)) }
                        item(key = "favorites") {
                            LazyRow(contentPadding = PaddingValues(horizontal = side), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                items(favorites, key = { it.id }) { page ->
                                    FavoriteCard(page, { actions.open(page.id) }, { pageMenu = page }, Modifier.animateItem())
                                }
                            }
                        }
                    }

                    if (recent.isEmpty()) {
                        item(key = "empty") {
                            QuietNote("Nothing here yet", "Tap the round button to write the first page.",
                                Modifier.fillMaxWidth().padding(top = 40.dp), Icons.Outlined.EditNote)
                        }
                    }
                    recent.forEach { (day, pages) ->
                        item(key = "day-$day") { SectionTitle(day, Modifier.padding(start = side, top = 26.dp, bottom = 4.dp)) }
                        items(pages, key = { "recent-${it.id}" }) { page ->
                            val place = page.parentId?.let { byId[it]?.title?.ifBlank { "Untitled" } }
                                ?: if (filter == null) workspaces.find { it.id == page.workspaceId }?.name else null
                            RecentRow(page, place, { actions.open(page.id) }, { pageMenu = page },
                                Modifier.animateItem().padding(horizontal = side - 12.dp))
                        }
                    }
                }
            }
        }
    }

    pageMenu?.let { target -> PageActionSheet(byId[target.id] ?: target, activePages, workspaces, actions) { pageMenu = null } }
    workspaceMenu?.let { WorkspaceActionSheet(it, shown.size, actions, { workspaceMenu = null }, serverIsOld = serverIsOld) }
}

@Composable
private fun SearchPill(onClick: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(MaterialTheme.colorScheme.surfaceContainer)
            .clickable(onClick = onClick)
            .height(46.dp)
            .padding(horizontal = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Outlined.Search, contentDescription = null, modifier = Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Spacer(Modifier.width(10.dp))
        Text("Search your notes", style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** A line under the search field when there is something to know: signed out, offline, a sync problem. */
private fun androidx.compose.foundation.lazy.LazyListScope.notice(
    status: SyncStatus, authExpired: Boolean, side: androidx.compose.ui.unit.Dp, onRetry: () -> Unit, onSignIn: () -> Unit,
) {
    val text = when {
        authExpired -> "You're signed out. Your notes on this phone are safe."
        status is SyncStatus.Offline -> if (status.pendingCount > 0) "Offline. ${status.pendingCount} changes will sync later." else "Offline. Everything still works."
        status is SyncStatus.Error -> status.message
        else -> return
    }
    item(key = "notice") {
        Row(
            Modifier.padding(horizontal = side).padding(top = 10.dp).fillMaxWidth().clip(RoundedCornerShape(14.dp))
                .background(MaterialTheme.colorScheme.surfaceContainer).padding(start = 14.dp, end = 4.dp, top = 2.dp, bottom = 2.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            val bad = authExpired || status is SyncStatus.Error
            Icon(if (bad) Icons.Outlined.ErrorOutline else Icons.Outlined.CloudOff, contentDescription = null, modifier = Modifier.size(18.dp),
                tint = if (bad) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
            Text(text, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f).padding(horizontal = 10.dp, vertical = 8.dp))
            if (authExpired) TextButton(onClick = onSignIn) { Text("Sign in") } else TextButton(onClick = onRetry) { Text("Try again") }
        }
    }
}

@Composable
private fun FilterPill(label: String, icon: String?, selected: Boolean, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Row(
        Modifier
            .clip(CircleShape)
            .background(if (selected) colors.inverseSurface else colors.surface)
            .border(1.dp, if (selected) colors.inverseSurface else colors.outline, CircleShape)
            .clickable(onClick = onClick)
            .height(36.dp)
            .padding(horizontal = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        if (!icon.isNullOrBlank()) PageGlyph(icon, 16.dp)
        Text(label, style = MaterialTheme.typography.labelLarge, color = if (selected) colors.inverseOnSurface else colors.onSurface, maxLines = 1)
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun FavoriteCard(page: PageEntity, onClick: () -> Unit, onLongClick: () -> Unit, modifier: Modifier = Modifier) {
    val haptics = LocalHapticFeedback.current
    Column(
        modifier
            .width(158.dp)
            .clip(RoundedCornerShape(18.dp))
            .border(1.dp, MaterialTheme.colorScheme.outline, RoundedCornerShape(18.dp))
            .combinedClickable(
                onLongClick = { haptics.performHapticFeedback(HapticFeedbackType.LongPress); onLongClick() },
                onClick = onClick,
            ),
    ) {
        Box(Modifier.fillMaxWidth().height(78.dp).background(MaterialTheme.colorScheme.surfaceContainer)) {
            CoverThumb(page.cover, Modifier.fillMaxSize())
        }
        Column(Modifier.padding(horizontal = 13.dp)) {
            PageGlyph(page.icon, 28.dp, Modifier.offset(y = (-14).dp))
            Text(page.title.ifBlank { "Untitled" }, style = MaterialTheme.typography.titleSmall, minLines = 2, maxLines = 2,
                overflow = TextOverflow.Ellipsis, modifier = Modifier.offset(y = (-7).dp))
            Spacer(Modifier.height(5.dp))
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun RecentRow(page: PageEntity, place: String?, onClick: () -> Unit, onLongClick: () -> Unit, modifier: Modifier = Modifier) {
    val haptics = LocalHapticFeedback.current
    val snippet = remember(page.content) { PageTreeHelper.buildSnippet(page.content) }
    Row(
        modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .combinedClickable(
                onLongClick = { haptics.performHapticFeedback(HapticFeedbackType.LongPress); onLongClick() },
                onClick = onClick,
            )
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        PageTile(page.icon)
        Spacer(Modifier.width(14.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(page.title.ifBlank { "Untitled" }, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Medium,
                    maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
                if (ConflictTitleHelper.isConflictCopy(page.title)) ConflictBadge()
                if (!page.syncError.isNullOrBlank()) {
                    Icon(Icons.Outlined.ErrorOutline, contentDescription = "Not synced", tint = MaterialTheme.colorScheme.error, modifier = Modifier.size(16.dp))
                }
            }
            if (snippet.isNotBlank()) {
                Text(snippet, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Text(
                listOfNotNull(TimeUtil.formatRelativeTime(page.updatedAt), place, "not synced yet".takeIf { page.dirty && TimeUtil.formatRelativeTime(page.updatedAt) != "just now" }).joinToString("  ·  "),
                style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.8f),
                maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
        }
        if (page.cover != null) {
            Spacer(Modifier.width(12.dp))
            CoverThumb(page.cover, Modifier.size(width = 62.dp, height = 44.dp).clip(RoundedCornerShape(10.dp)))
        }
    }
}
