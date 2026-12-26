package com.openvibes.notessync.ui.screens.tidy

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.openvibes.notessync.data.remote.TidyGroup
import com.openvibes.notessync.data.remote.TidyPage
import com.openvibes.notessync.ui.components.NameField
import com.openvibes.notessync.ui.components.PageGlyph
import com.openvibes.notessync.ui.components.pagesCounted
import com.openvibes.notessync.util.TimeUtil

/**
 * Pages in Personal that agents wrote, grouped by what the page history really knows. Nothing is ticked in
 * advance, and only what is ticked moves, in one step that can be undone.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TidyScreen(state: TidyUiState, onMove: (pageIds: List<String>, name: String) -> Unit, onRetry: () -> Unit, onNavigateBack: () -> Unit) {
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Tidy up Personal") },
                navigationIcon = {
                    IconButton(onClick = onNavigateBack) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, contentDescription = "Back") }
                },
            )
        },
    ) { padding ->
        LazyColumn(
            Modifier.fillMaxSize().padding(padding).imePadding(),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 96.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            val groups = state.groups
            if (state.problem != null) {
                item(key = "problem") {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Text(state.problem, color = MaterialTheme.colorScheme.error)
                        OutlinedButton(onClick = onRetry) { Text("Try again") }
                    }
                }
            } else if (groups == null) {
                item(key = "looking") {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                        Text("Looking through the page history…", color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
            if (groups != null) {
                item(key = "intro") {
                    Text(
                        if (groups.isEmpty()) "Nothing to tidy up. No page in Personal was written by an agent."
                        else "Pages in Personal that agents wrote. Tick the ones to move. The rest stay where they are.",
                        style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                items(groups, key = { "${it.basis} ${it.appName} ${it.keyName}" }) { group -> Group(group, state, onMove) }
            }
        }
    }
}

@Composable
private fun Group(group: TidyGroup, state: TidyUiState, onMove: (List<String>, String) -> Unit) {
    var ticked by remember(group.pages) { mutableStateOf<Set<String>>(emptySet()) }
    var name by remember { mutableStateOf("") }
    val focus = LocalFocusManager.current
    val target = if (group.isCertain) group.appName.orEmpty() else name.trim()
    Surface(shape = RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.surfaceContainer, modifier = Modifier.fillMaxWidth()) {
        Column(Modifier.padding(horizontal = 16.dp, vertical = 14.dp)) {
            Text(group.title, style = MaterialTheme.typography.titleMedium)
            if (group.note.isNotEmpty()) {
                Text(group.note, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(top = 2.dp, bottom = 6.dp))
            }
            if (group.pages.size > 1) {
                Tick(ticked.size == group.pages.size, { on -> ticked = if (on) group.pages.map { it.id }.toSet() else emptySet() }) {
                    Text("All ${pagesCounted(group.pages.size)}", style = MaterialTheme.typography.bodyLarge)
                }
            }
            group.pages.forEach { page ->
                Tick(page.id in ticked, { on -> ticked = if (on) ticked + page.id else ticked - page.id }) { TidyPageLine(page) }
            }
            if (!group.isCertain) {
                NameField(name, { name = it }, "App or collection", state.names, Modifier.padding(top = 8.dp))
            }
            Button(
                onClick = {
                    focus.clearFocus()                                        // puts the keyboard away
                    onMove(group.pages.map { it.id }.filter { it in ticked }, target)
                },
                enabled = ticked.isNotEmpty() && target.isNotEmpty() && !state.moving,
                modifier = Modifier.padding(top = 12.dp).align(Alignment.End),
            ) {
                Text(if (ticked.isEmpty()) "Move" else "Move ${pagesCounted(ticked.size)}" + if (target.isEmpty()) "" else " to $target",
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

@Composable
private fun Tick(checked: Boolean, onChange: (Boolean) -> Unit, label: @Composable () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).toggleable(checked, role = Role.Checkbox, onValueChange = onChange)
            .heightIn(min = 48.dp).padding(vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Checkbox(checked, onCheckedChange = null)
        label()
    }
}

@Composable
private fun TidyPageLine(page: TidyPage) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        PageGlyph(page.icon, 20.dp)
        Column {
            Text(page.title.ifBlank { "Untitled" }, style = MaterialTheme.typography.bodyLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(
                listOfNotNull(
                    TimeUtil.formatRelativeTime(page.updatedAt),
                    page.subPages.takeIf { it > 0 }?.let { "with $it sub-page" + if (it == 1) "" else "s" },
                ).joinToString("  ·  "),
                style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}
