package com.openvibes.notessync.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.DriveFileMove
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.EmojiEmotions
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.Star
import androidx.compose.material.icons.outlined.StarOutline
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openvibes.notessync.data.local.PageEntity
import com.openvibes.notessync.data.local.WorkspaceEntity
import com.openvibes.notessync.data.repository.PageTreeHelper

/** Everything lists of pages can do to a page or a workspace; the shell carries it out and offers Undo. */
class NoteActions(
    val open: (pageId: String) -> Unit,
    val create: (parentId: String?, workspaceId: String?) -> Unit,
    val rename: (pageId: String, title: String) -> Unit,
    val setIcon: (pageId: String, icon: String?) -> Unit,
    val toggleFavorite: (pageId: String) -> Unit,
    val move: (pageId: String, parentId: String?, workspaceId: String?, changeWorkspace: Boolean) -> Unit,
    val trash: (pageId: String) -> Unit,
    val createWorkspace: (name: String, icon: String?) -> Unit,
    val renameWorkspace: (workspaceId: String, name: String) -> Unit,
    val setWorkspaceIcon: (workspaceId: String, icon: String?) -> Unit,
    val deleteWorkspace: (workspaceId: String) -> Unit,
)

private enum class Step { MENU, RENAME, ICON, MOVE, PROBLEM }

/** What a long press on a page opens, with the dialogs behind each action. */
@Composable
fun PageActionSheet(
    page: PageEntity,
    pages: List<PageEntity>,
    workspaces: List<WorkspaceEntity>,
    actions: NoteActions,
    onDismiss: () -> Unit,
) {
    var step by remember(page.id) { mutableStateOf(Step.MENU) }
    fun done(action: () -> Unit) { onDismiss(); action() }

    when (step) {
        Step.MENU -> ActionSheet(page.title.ifBlank { "Untitled" }, page.icon, onDismiss) {
            if (!page.syncError.isNullOrBlank()) {
                SheetAction(Icons.Outlined.ErrorOutline, "Not synced", page.syncError, danger = true) { step = Step.PROBLEM }
                SheetGap()
            }
            SheetAction(
                if (page.isFavorite) Icons.Outlined.Star else Icons.Outlined.StarOutline,
                if (page.isFavorite) "Remove from Favorites" else "Add to Favorites",
            ) { done { actions.toggleFavorite(page.id) } }
            SheetAction(Icons.Outlined.Add, "Add sub-page") { done { actions.create(page.id, null) } }
            SheetGap()
            SheetAction(Icons.Outlined.Edit, "Rename") { step = Step.RENAME }
            SheetAction(Icons.Outlined.EmojiEmotions, "Change icon") { step = Step.ICON }
            SheetAction(Icons.AutoMirrored.Outlined.DriveFileMove, "Move to…") { step = Step.MOVE }
            SheetGap()
            SheetAction(Icons.Outlined.DeleteOutline, "Move to Trash", danger = true) { done { actions.trash(page.id) } }
        }
        Step.RENAME -> NameDialog("Rename page", page.title, 500, allowEmpty = true, onDismiss = onDismiss) { actions.rename(page.id, it) }
        Step.ICON -> EmojiPickerSheet(page.icon, onSelect = { actions.setIcon(page.id, it) }, onDismiss = onDismiss)
        Step.MOVE -> MovePageDialog(page, pages, workspaces, actions, onDismiss)
        Step.PROBLEM -> AlertDialog(
            onDismissRequest = onDismiss,
            title = { Text("The server didn't take this page") },
            text = { Text(page.syncError.orEmpty()) },
            confirmButton = { TextButton(onClick = onDismiss) { Text("OK") } },
        )
    }
}

@Composable
fun MovePageDialog(
    page: PageEntity,
    pages: List<PageEntity>,
    workspaces: List<WorkspaceEntity>,
    actions: NoteActions,
    onDismiss: () -> Unit,
) {
    val excluded = remember(pages, page.id) { PageTreeHelper.collectSubtreeIds(pages, page.id) }
    PagePickerDialog(
        title = "Move to",
        pages = pages,
        excludedIds = excluded,
        allowRootOption = true,
        workspaces = workspaces,
        onSelectWorkspace = { actions.move(page.id, null, it, true) },
        onSelect = { dest -> actions.move(page.id, dest?.id, null, dest == null) },
        onDismiss = onDismiss,
    )
}

@Composable
fun WorkspaceActionSheet(workspace: WorkspaceEntity, actions: NoteActions, onDismiss: () -> Unit) {
    var step by remember(workspace.id) { mutableStateOf(Step.MENU) }
    fun done(action: () -> Unit) { onDismiss(); action() }
    when (step) {
        Step.RENAME -> NameDialog("Rename workspace", workspace.name, 120, allowEmpty = false, onDismiss = onDismiss) {
            actions.renameWorkspace(workspace.id, it)
        }
        Step.ICON -> EmojiPickerSheet(workspace.icon, onSelect = { actions.setWorkspaceIcon(workspace.id, it) }, onDismiss = onDismiss)
        else -> ActionSheet(workspace.name, workspace.icon, onDismiss) {
            SheetAction(Icons.Outlined.Add, "New page") { done { actions.create(null, workspace.id) } }
            SheetAction(Icons.Outlined.Edit, "Rename") { step = Step.RENAME }
            SheetAction(Icons.Outlined.EmojiEmotions, "Change icon") { step = Step.ICON }
            SheetGap()
            SheetAction(Icons.Outlined.DeleteOutline, "Delete workspace", "Its pages move to Personal", danger = true) {
                done { actions.deleteWorkspace(workspace.id) }
            }
        }
    }
}

@Composable
private fun NameDialog(title: String, value: String, limit: Int, allowEmpty: Boolean, onDismiss: () -> Unit, onSave: (String) -> Unit) {
    var text by remember { mutableStateOf(value) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = {
            OutlinedTextField(text, onValueChange = { text = it.take(limit) }, singleLine = true,
                placeholder = { Text("Untitled") }, shape = RoundedCornerShape(12.dp), modifier = Modifier.fillMaxWidth())
        },
        confirmButton = {
            TextButton(enabled = allowEmpty || text.isNotBlank(), onClick = { onDismiss(); onSave(text.trim()) }) { Text("Save") }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}

private val WORKSPACE_ICONS = listOf("📁", "💼", "🚀", "📚", "🧠", "🔬", "🎨", "🏠", "🌿", "🎯", "🛠️", "💡")

@Composable
fun NewWorkspaceDialog(onCreate: (name: String, icon: String?) -> Unit, onDismiss: () -> Unit) {
    var name by remember { mutableStateOf("") }
    var icon by remember { mutableStateOf(WORKSPACE_ICONS.first()) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("New workspace") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                OutlinedTextField(name, onValueChange = { name = it.take(120) }, singleLine = true,
                    placeholder = { Text("Name") }, shape = RoundedCornerShape(12.dp), modifier = Modifier.fillMaxWidth())
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    WORKSPACE_ICONS.chunked(6).forEach { row ->
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            row.forEach { emoji ->
                                Box(
                                    Modifier
                                        .size(40.dp)
                                        .clip(RoundedCornerShape(11.dp))
                                        .background(if (icon == emoji) MaterialTheme.colorScheme.primaryContainer
                                            else MaterialTheme.colorScheme.surfaceVariant)
                                        .clickable { icon = emoji },
                                    contentAlignment = Alignment.Center,
                                ) { Text(emoji, fontSize = 19.sp) }
                            }
                        }
                    }
                }
            }
        },
        confirmButton = {
            TextButton(enabled = name.isNotBlank(), onClick = { onDismiss(); onCreate(name.trim(), icon) }) { Text("Create") }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}
