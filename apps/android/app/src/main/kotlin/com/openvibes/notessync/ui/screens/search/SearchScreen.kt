package com.openvibes.notessync.ui.screens.search

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Clear
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.openvibes.notessync.ui.components.BarButton
import com.openvibes.notessync.ui.components.ConflictBadge
import com.openvibes.notessync.ui.components.HighlightedSnippetText
import com.openvibes.notessync.ui.components.PageTile
import com.openvibes.notessync.ui.components.QuietNote

@Composable
fun SearchScreen(
    viewModel: SearchViewModel,
    onNavigateBack: () -> Unit,
    onOpenPage: (String) -> Unit,
) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()

    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { if (state.query.isEmpty()) focus.requestFocus() }

    Scaffold(
        contentWindowInsets = WindowInsets(0),
        topBar = {
            Row(
                Modifier.fillMaxWidth().statusBarsPadding().height(60.dp).padding(start = 6.dp, end = 16.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                BarButton(Icons.AutoMirrored.Outlined.ArrowBack, "Back", onNavigateBack)
                BasicTextField(
                    value = state.query,
                    onValueChange = viewModel::onQueryChange,
                    singleLine = true,
                    textStyle = MaterialTheme.typography.bodyLarge.copy(color = MaterialTheme.colorScheme.onSurface),
                    cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                    modifier = Modifier.weight(1f).padding(start = 4.dp).focusRequester(focus),
                    decorationBox = { inner ->
                        Row(
                            Modifier.clip(RoundedCornerShape(14.dp)).background(MaterialTheme.colorScheme.surfaceContainer).height(46.dp).padding(start = 14.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Box(Modifier.weight(1f)) {
                                if (state.query.isEmpty()) {
                                    Text("Search your notes", style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                                inner()
                            }
                            if (state.query.isNotEmpty()) {
                                BarButton(Icons.Outlined.Clear, "Clear", { viewModel.onQueryChange("") }, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                        }
                    },
                )
            }
        },
    ) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).imePadding()) {
            // The line keeps its height, so results don't jump when a search ends.
            Box(Modifier.fillMaxWidth().height(2.dp)) {
                if (state.isSearching) LinearProgressIndicator(Modifier.fillMaxWidth().height(2.dp), trackColor = Color.Transparent)
            }
            when {
                state.query.isBlank() -> QuietNote("Search by words or meaning", "\"that place with the good tarts\" works too.",
                    Modifier.fillMaxWidth().padding(top = 60.dp), Icons.Outlined.Search)
                !state.isSearching && state.results.isEmpty() -> QuietNote("Nothing found", "Try other words" + if (state.includeTrash) "." else ", or look in Trash too.",
                    Modifier.fillMaxWidth().padding(top = 60.dp), Icons.Outlined.Search)
                else -> LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(start = 8.dp, end = 8.dp, top = 6.dp, bottom = 24.dp)) {
                    items(state.results, key = { it.pageId }) { hit ->
                        Row(
                            Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).clickable { onOpenPage(hit.pageId) }.padding(12.dp),
                            horizontalArrangement = Arrangement.spacedBy(14.dp),
                        ) {
                            PageTile(hit.icon)
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                    Text(hit.title.ifBlank { "Untitled" }, style = MaterialTheme.typography.titleMedium, maxLines = 1,
                                        overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
                                    if (hit.isConflict) ConflictBadge()
                                }
                                if (hit.headingPath.isNotEmpty()) {
                                    Text(hit.headingPath.joinToString(" › "), style = MaterialTheme.typography.labelMedium,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                }
                                if (hit.snippet.isNotBlank()) HighlightedSnippetText(snippet = hit.snippet, maxLines = 3)
                            }
                        }
                    }
                }
            }
            if (state.query.isNotBlank()) {
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 20.dp).padding(top = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        state.fallbackReason ?: if (state.mode == SearchOriginMode.OFFLINE_FTS) "Searched on this phone" else "",
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.weight(1f),
                    )
                    TextButton(onClick = { viewModel.onIncludeTrashChange(!state.includeTrash) }) {
                        Text(if (state.includeTrash) "Leave out Trash" else "Look in Trash too")
                    }
                }
            }
        }
    }
}
