package com.openvibes.notessync.ui.screens.editor

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.ChevronRight
import androidx.compose.material.icons.outlined.History
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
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
import androidx.compose.ui.unit.dp
import com.openvibes.notessync.data.remote.ApiException
import com.openvibes.notessync.data.remote.PageRevision
import com.openvibes.notessync.ui.components.BarButton
import com.openvibes.notessync.ui.components.QuietNote
import com.openvibes.notessync.ui.components.RichMarkdownView
import com.openvibes.notessync.ui.components.SectionTitle
import com.openvibes.notessync.util.TimeUtil
import kotlinx.coroutines.CancellationException
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

private val TIME = DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT)
private val DAY = DateTimeFormatter.ofPattern("d MMMM yyyy")

private fun PageRevision.moment() = (TimeUtil.parseInstant(createdAt) ?: Instant.EPOCH).atZone(ZoneId.systemDefault())

private fun dayName(day: LocalDate): String = when (day) {
    LocalDate.now() -> "Today"
    LocalDate.now().minusDays(1) -> "Yesterday"
    else -> day.format(DAY)
}

private fun writer(source: String) = when (source) {
    "mcp" -> "An agent"
    "ai" -> "AI"
    "api" -> "A script"
    else -> "You"
}

/** Older versions of the page, kept by the server: pick one, read it, put it back. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun HistorySheet(viewModel: EditorViewModel, onDismiss: () -> Unit) {
    var versions by remember { mutableStateOf<List<PageRevision>?>(null) }
    var picked by remember { mutableStateOf<PageRevision?>(null) }
    val texts = remember { mutableStateMapOf<Int, String>() }
    var problem by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(Unit) {
        try {
            versions = viewModel.versions()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            problem = describe(e)
        }
    }
    LaunchedEffect(picked) {
        val rev = picked?.rev ?: return@LaunchedEffect
        if (rev in texts) return@LaunchedEffect
        problem = null
        try {
            texts[rev] = viewModel.versionText(rev)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            problem = describe(e)
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = MaterialTheme.colorScheme.surface,
    ) {
        val version = picked
        Column(Modifier.fillMaxWidth().fillMaxHeight(0.88f)) {
            if (version == null) {
                Text("Page History", style = MaterialTheme.typography.headlineSmall, modifier = Modifier.padding(horizontal = 24.dp).padding(bottom = 6.dp))
                val all = versions
                when {
                    problem != null -> Centered { QuietNote("Can't show the history", problem, icon = Icons.Outlined.History) }
                    all == null -> Centered { CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp) }
                    all.isEmpty() -> Centered { QuietNote("No older versions yet", "They appear here once this page has synced.", icon = Icons.Outlined.History) }
                    else -> LazyColumn(Modifier.fillMaxSize()) {
                        all.groupBy { it.moment().toLocalDate() }.forEach { (day, group) ->
                            item(key = "$day") { SectionTitle(dayName(day), Modifier.padding(start = 24.dp, top = 18.dp, bottom = 4.dp)) }
                            items(group, key = { it.rev }) { v -> VersionRow(v, latest = v.rev == all.first().rev) { picked = v } }
                        }
                    }
                }
            } else {
                BackHandler { picked = null }
                val text = texts[version.rev]
                Row(Modifier.fillMaxWidth().padding(start = 12.dp, end = 20.dp), verticalAlignment = Alignment.CenterVertically) {
                    BarButton(Icons.AutoMirrored.Outlined.ArrowBack, "All versions", { picked = null })
                    Column(Modifier.weight(1f).padding(start = 6.dp)) {
                        Text(version.moment().format(TIME), style = MaterialTheme.typography.titleMedium)
                        Text(dayName(version.moment().toLocalDate()), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    Button(
                        enabled = text != null && text.trim() != viewModel.currentMarkdown().trim(),
                        onClick = {
                            onDismiss()
                            viewModel.restoreVersion(text.orEmpty(), dayName(version.moment().toLocalDate()) + ", " + version.moment().format(TIME))
                        },
                    ) { Text("Restore") }
                }
                when {
                    text != null -> Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp, vertical = 16.dp),
                        verticalArrangement = Arrangement.spacedBy(14.dp)) {
                        Text(version.title.ifBlank { "Untitled" }, style = MaterialTheme.typography.headlineMedium)
                        if (text.isBlank()) Text("The page was empty.", color = MaterialTheme.colorScheme.onSurfaceVariant)
                        else RichMarkdownView(text, onOpenPage = {})
                    }
                    problem != null -> Centered { QuietNote("Can't show this version", problem) }
                    else -> Centered { CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp) }
                }
            }
        }
    }
}

@Composable
private fun Centered(content: @Composable () -> Unit) = Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { content() }

@Composable
private fun VersionRow(v: PageRevision, latest: Boolean, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 12.dp).clip(RoundedCornerShape(12.dp)).clickable(onClick = onClick)
            .heightIn(min = 56.dp).padding(horizontal = 12.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(8.dp).clip(CircleShape).background(
            if (latest) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.35f)))
        Spacer(Modifier.width(16.dp))
        Column(Modifier.weight(1f)) {
            Text(v.moment().format(TIME), style = MaterialTheme.typography.titleMedium)
            Text("${if (latest) "Now" else writer(v.source)}  ·  ${"%,d".format(v.chars)} characters",
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Icon(Icons.Outlined.ChevronRight, contentDescription = null, modifier = Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

private fun describe(e: Exception): String = when {
    e is ApiException.HttpError && e.httpCode == 404 -> "The server has no history for this page yet."
    e is ApiException.NetworkError -> "Older versions are kept on your server, and it can't be reached right now."
    else -> e.message ?: "Something went wrong."
}
