package com.openvibes.notessync.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.EmojiEmotions
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.Palette
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openvibes.notessync.data.local.WorkspaceEntity
import com.openvibes.notessync.markdown.NoteColor
import com.openvibes.notessync.ui.theme.NoteColors

fun pagesCounted(n: Int): String = if (n == 1) "1 page" else "$n pages"

val WorkspaceEntity.tint: NoteColor? get() = color?.let(NoteColor::fromKey)

@Composable
fun isDark(): Boolean = MaterialTheme.colorScheme.surface.luminance() < 0.5f

private enum class SpaceStep { MENU, RENAME, ICON, COLOR, COVER, DELETE }

/** What a long press on a workspace or a collection opens, and the ⋯ of its own page. */
@Composable
fun WorkspaceActionSheet(
    workspace: WorkspaceEntity,
    pageCount: Int,
    actions: NoteActions,
    onDismiss: () -> Unit,
    /** The sheet belongs to the workspace's own page. */
    onItsPage: Boolean = false,
    /** Hides what an older server can't keep. */
    serverIsOld: Boolean = false,
    /** Only where a picture can be picked. */
    onUploadCover: (() -> Unit)? = null,
) {
    var step by remember(workspace.id) { mutableStateOf(SpaceStep.MENU) }
    fun done(action: () -> Unit) { onDismiss(); action() }
    when (step) {
        SpaceStep.MENU -> ActionSheet(workspace.name, workspace.icon, onDismiss) {
            if (!onItsPage) SheetAction(Icons.AutoMirrored.Outlined.OpenInNew, "Open as a page") { done { actions.openSpace(workspace.id) } }
            SheetAction(Icons.Outlined.Add, "New page") { done { actions.create(null, workspace.id) } }
            SheetGap()
            SheetAction(Icons.Outlined.Edit, "Rename") { step = SpaceStep.RENAME }
            SheetAction(Icons.Outlined.EmojiEmotions, "Change icon") { step = SpaceStep.ICON }
            if (!serverIsOld) {
                SheetAction(Icons.Outlined.Palette, "Color", workspace.tint?.title) { step = SpaceStep.COLOR }
                if (onItsPage) {
                    if (workspace.cover == null) SheetAction(Icons.Outlined.Image, "Add cover") { done { actions.setWorkspaceCover(workspace.id, randomCover()) } }
                    else SheetAction(Icons.Outlined.Image, "Change cover") { step = SpaceStep.COVER }
                }
            }
            SheetGap()
            SheetAction(Icons.Outlined.DeleteOutline, "Delete ${workspace.noun}…", danger = true) { step = SpaceStep.DELETE }
        }
        SpaceStep.RENAME -> NameDialog("Rename ${workspace.noun}", workspace.name, 120, allowEmpty = false, onDismiss = onDismiss) {
            actions.renameWorkspace(workspace.id, it)
        }
        SpaceStep.ICON -> EmojiPickerSheet(workspace.icon, onSelect = { actions.setWorkspaceIcon(workspace.id, it) }, onDismiss = onDismiss)
        SpaceStep.COLOR -> ColorSheet(workspace.tint, onDismiss) { done { actions.setWorkspaceColor(workspace.id, it?.key) } }
        SpaceStep.COVER -> WorkspaceCoverSheet(workspace, actions, onUploadCover, onDismiss)
        SpaceStep.DELETE -> DeleteWorkspaceDialog(workspace, pageCount, onDismiss) { trash -> actions.deleteWorkspace(workspace.id, trash) }
    }
}

/** What "Add cover" picks: any of the geometric pictures. */
fun randomCover(): String = Cover(Cover.Source.Preset(CoverPreset.random().name)).raw

@Composable
fun WorkspaceCoverSheet(workspace: WorkspaceEntity, actions: NoteActions, onUpload: (() -> Unit)?, onDismiss: () -> Unit) {
    CoverPickerSheet(
        current = Cover.parse(workspace.cover),
        onSelect = { raw ->
            actions.setWorkspaceCover(workspace.id, raw)
            if (raw == null || Cover.parse(raw)?.isPicture != true) onDismiss()
        },
        onUploadPicture = { onDismiss(); onUpload?.invoke() },
        onDismiss = onDismiss,
    )
}

@Composable
private fun ColorSheet(current: NoteColor?, onDismiss: () -> Unit, onPick: (NoteColor?) -> Unit) {
    val dark = isDark()
    ActionSheet("Color", null, onDismiss) {
        (listOf<NoteColor?>(null) + NoteColor.entries).forEach { c ->
            Row(
                Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp))
                    .selectable(selected = c == current, role = Role.RadioButton) { onPick(c) }
                    .heightIn(min = 46.dp).padding(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(
                    Modifier.size(22.dp).clip(CircleShape)
                        .background(if (c == null) Color.Transparent else NoteColors.background(c, dark))
                        .border(1.5.dp, if (c == null) MaterialTheme.colorScheme.outline else NoteColors.text(c, dark), CircleShape),
                )
                Spacer(Modifier.width(16.dp))
                Text(c?.title ?: "No color", style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
                if (c == current) Icon(Icons.Outlined.Check, contentDescription = null, modifier = Modifier.size(20.dp), tint = MaterialTheme.colorScheme.primary)
            }
        }
    }
}

/** Asks where the pages go. Whatever is chosen can be undone. */
@Composable
fun DeleteWorkspaceDialog(workspace: WorkspaceEntity, pageCount: Int, onDismiss: () -> Unit, onDelete: (trash: Boolean) -> Unit) {
    var trash by remember { mutableStateOf(false) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Delete “${workspace.name}”?") },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()).selectableGroup(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                if (pageCount > 0) {
                    Choice("Move its pages to Personal", "${pagesCounted(pageCount)}, nothing is deleted.", !trash) { trash = false }
                    Choice("Move its pages to the Trash", "You can restore them from there.", trash) { trash = true }
                } else {
                    Text("There are no pages in it.")
                }
                if (workspace.isCollection && workspace.appName != null) {
                    Text("It comes back, empty, the next time ${workspace.appName} writes a page.", Modifier.padding(top = 8.dp))
                }
            }
        },
        confirmButton = {
            TextButton(onClick = { onDismiss(); onDelete(trash) }) { Text("Delete ${workspace.noun}", color = MaterialTheme.colorScheme.error) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}

@Composable
private fun Choice(title: String, detail: String, selected: Boolean, onSelect: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).selectable(selected, role = Role.RadioButton, onClick = onSelect).padding(vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        RadioButton(selected = selected, onClick = null)
        Spacer(Modifier.width(14.dp))
        Column {
            Text(title, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurface)
            Text(detail, style = MaterialTheme.typography.bodySmall)
        }
    }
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
