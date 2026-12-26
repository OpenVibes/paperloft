package com.openvibes.notessync.ui.screens.space

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.List
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.SwapVert
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openvibes.notessync.data.local.PageEntity
import com.openvibes.notessync.data.local.WorkspaceEntity
import com.openvibes.notessync.data.repository.PageTreeHelper
import com.openvibes.notessync.data.repository.SpaceLook
import com.openvibes.notessync.markdown.NoteColor
import com.openvibes.notessync.ui.components.ConflictBadge
import com.openvibes.notessync.ui.components.Cover
import com.openvibes.notessync.ui.components.CoverThumb
import com.openvibes.notessync.ui.components.EmojiPickerSheet
import com.openvibes.notessync.ui.components.Ghost
import com.openvibes.notessync.ui.components.NameDialog
import com.openvibes.notessync.ui.components.NoteActions
import com.openvibes.notessync.ui.components.PageGlyph
import com.openvibes.notessync.ui.components.TopCover
import com.openvibes.notessync.ui.components.isDark
import com.openvibes.notessync.ui.components.pulledUp
import com.openvibes.notessync.ui.components.tint
import com.openvibes.notessync.ui.theme.NoteColors
import com.openvibes.notessync.util.ConflictTitleHelper

/** The cover, the icon sitting on its lower edge, the name, and a line about it. */
@Composable
internal fun SpaceTop(
    space: WorkspaceEntity,
    about: String,
    cover: Cover?,
    side: Dp,
    coverHeight: Dp,
    canCover: Boolean,
    onIcon: () -> Unit,
    onName: () -> Unit,
    onCover: () -> Unit,
    onAddCover: () -> Unit,
) {
    val quiet = MaterialTheme.colorScheme.onSurfaceVariant
    Column(Modifier.fillMaxWidth().padding(bottom = 6.dp)) {
        if (cover != null) TopCover(cover, side, coverHeight, onCover)
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom) {
            Box(
                Modifier
                    .pulledUp(if (cover != null) 38.dp else 0.dp)
                    .offset(x = (-6).dp)
                    .clip(RoundedCornerShape(16.dp))
                    .clickable(onClickLabel = "Change icon", onClick = onIcon)
                    .padding(6.dp),
            ) {
                if (!space.icon.isNullOrBlank()) PageGlyph(space.icon, 58.dp)
                else Box(
                    Modifier.size(58.dp).clip(RoundedCornerShape(14.dp)).background(
                        if (space.tint != null) NoteColors.background(space.tint!!, isDark()) else MaterialTheme.colorScheme.surfaceContainerHighest
                    ),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.Outlined.Folder, contentDescription = "Icon", modifier = Modifier.size(32.dp),
                        tint = space.tint?.let { NoteColors.text(it, isDark()) } ?: quiet)
                }
            }
            if (cover == null && canCover) Box(Modifier.padding(bottom = 12.dp)) { Ghost(Icons.Outlined.Image, "Add cover", onAddCover) }
        }
        Text(
            space.name, style = MaterialTheme.typography.headlineLarge,
            modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(8.dp)).clickable(onClickLabel = "Rename", onClick = onName).padding(vertical = 4.dp),
        )
        if (about.isNotEmpty()) Text(about, style = MaterialTheme.typography.bodyMedium, color = quiet)
    }
}

@Composable
internal fun SpaceEdits(space: WorkspaceEntity, actions: NoteActions, rename: Boolean, onRenamed: () -> Unit, icon: Boolean, onIcon: () -> Unit) {
    if (rename) NameDialog("Rename ${space.noun}", space.name, 120, allowEmpty = false, onDismiss = onRenamed) { actions.renameWorkspace(space.id, it) }
    if (icon) EmojiPickerSheet(space.icon, onSelect = { actions.setWorkspaceIcon(space.id, it) }, onDismiss = onIcon)
}

/** Search, the order, and cards or a list. */
@Composable
internal fun SpaceTools(name: String, query: String, onQuery: (String) -> Unit, look: SpaceLook, onLook: (SpaceLook) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val focus = LocalFocusManager.current
    Column(Modifier.padding(top = 8.dp, bottom = 6.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(colors.surfaceContainer).heightIn(min = 46.dp).padding(start = 14.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Outlined.Search, contentDescription = null, modifier = Modifier.size(20.dp), tint = colors.onSurfaceVariant)
            BasicTextField(
                value = query,
                onValueChange = onQuery,
                singleLine = true,
                textStyle = MaterialTheme.typography.bodyLarge.copy(color = colors.onSurface),
                cursorBrush = SolidColor(colors.primary),
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                keyboardActions = KeyboardActions(onSearch = { focus.clearFocus() }),
                modifier = Modifier.weight(1f).padding(horizontal = 10.dp, vertical = 10.dp).semantics { contentDescription = "Search in $name" },
                decorationBox = { inner ->
                    Box {
                        if (query.isEmpty()) Text("Search in $name", style = MaterialTheme.typography.bodyLarge, color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        inner()
                    }
                },
            )
            if (query.isNotEmpty()) {
                Box(Modifier.size(44.dp).clip(CircleShape).clickable(onClickLabel = "Clear") { onQuery("") }, contentAlignment = Alignment.Center) {
                    Icon(Icons.Outlined.Close, contentDescription = "Clear", modifier = Modifier.size(18.dp), tint = colors.onSurfaceVariant)
                }
            }
        }
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            SortButton(look.sort) { onLook(look.copy(sort = it)) }
            Spacer(Modifier.weight(1f))
            Row(Modifier.clip(RoundedCornerShape(12.dp)).background(colors.surfaceContainer).padding(3.dp).selectableGroup()) {
                ModeButton(Icons.Outlined.GridView, "Cards", look.mode == SpaceLook.Mode.CARDS) { onLook(look.copy(mode = SpaceLook.Mode.CARDS)) }
                ModeButton(Icons.AutoMirrored.Outlined.List, "List", look.mode == SpaceLook.Mode.LIST) { onLook(look.copy(mode = SpaceLook.Mode.LIST)) }
            }
        }
    }
}

@Composable
private fun SortButton(sort: SpaceLook.Sort, onSort: (SpaceLook.Sort) -> Unit) {
    var open by remember { mutableStateOf(false) }
    val colors = MaterialTheme.colorScheme
    Box {
        Row(
            Modifier.clip(CircleShape).border(1.dp, colors.outline, CircleShape).clickable(onClickLabel = "Sort") { open = true }
                .heightIn(min = 38.dp).padding(horizontal = 14.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            Icon(Icons.Outlined.SwapVert, contentDescription = "Sorted by", modifier = Modifier.size(17.dp), tint = colors.onSurfaceVariant)
            Text(sort.label, style = MaterialTheme.typography.labelLarge)
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            SpaceLook.Sort.entries.forEach { s ->
                DropdownMenuItem(
                    text = { Text(s.label) },
                    onClick = { open = false; onSort(s) },
                    trailingIcon = if (s == sort) { { Icon(Icons.Outlined.Check, contentDescription = "Chosen", modifier = Modifier.size(18.dp)) } } else null,
                )
            }
        }
    }
}

@Composable
private fun ModeButton(icon: ImageVector, label: String, selected: Boolean, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Box(
        Modifier.size(width = 46.dp, height = 36.dp).clip(RoundedCornerShape(9.dp))
            .background(if (selected) colors.background else colors.surfaceContainer)
            .selectable(selected, role = Role.RadioButton, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, contentDescription = label, modifier = Modifier.size(19.dp), tint = if (selected) colors.onSurface else colors.onSurfaceVariant)
    }
}

/** A page as a card. All cards are the same height, so a long collection scrolls evenly. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun PageCard(page: PageEntity, tint: NoteColor?, note: String, onClick: () -> Unit, onLongClick: () -> Unit, modifier: Modifier = Modifier) {
    val haptics = LocalHapticFeedback.current
    val text = remember(page.content) { PageTreeHelper.firstLines(page.content) }
    val cover = Cover.parse(page.cover)
    val strip = cover != null || tint != null
    val height = 84.dp + with(LocalDensity.current) { 94.sp.toDp() }
    val shape = RoundedCornerShape(18.dp)
    Column(
        modifier.fillMaxWidth().height(height).clip(shape).border(1.dp, MaterialTheme.colorScheme.outline, shape)
            .combinedClickable(
                onLongClickLabel = "Page options",
                onLongClick = { haptics.performHapticFeedback(HapticFeedbackType.LongPress); onLongClick() },
                onClick = onClick,
            ),
    ) {
        if (strip) {
            Box(Modifier.fillMaxWidth().height(50.dp).background(if (cover == null && tint != null) NoteColors.background(tint, isDark()) else MaterialTheme.colorScheme.surfaceContainer)) {
                CoverThumb(page.cover, Modifier.fillMaxSize())
            }
        }
        Column(Modifier.fillMaxSize().padding(start = 13.dp, end = 13.dp, top = 11.dp, bottom = 10.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                PageGlyph(page.icon, with(LocalDensity.current) { 18.sp.toDp() }, Modifier.padding(top = 1.dp))
                Text(page.title.ifBlank { "Untitled" }, style = MaterialTheme.typography.titleSmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
            if (text.isNotEmpty()) {
                Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = if (strip) 2 else 4, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 4.dp))
            }
            Spacer(Modifier.weight(1f))
            Text(note, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.8f),
                maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/** A page in the list: its title, then when it was changed and who made it. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun PageListRow(page: PageEntity, note: String, onClick: () -> Unit, onLongClick: () -> Unit, modifier: Modifier = Modifier) {
    val haptics = LocalHapticFeedback.current
    Row(
        modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp))
            .combinedClickable(
                onLongClickLabel = "Page options",
                onLongClick = { haptics.performHapticFeedback(HapticFeedbackType.LongPress); onLongClick() },
                onClick = onClick,
            )
            .heightIn(min = 58.dp).padding(vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        PageGlyph(page.icon, 22.dp)
        Spacer(Modifier.width(14.dp))
        Column(Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(page.title.ifBlank { "Untitled" }, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false))
                if (ConflictTitleHelper.isConflictCopy(page.title)) ConflictBadge()
                if (!page.syncError.isNullOrBlank()) {
                    Icon(Icons.Outlined.ErrorOutline, contentDescription = "Not synced", tint = MaterialTheme.colorScheme.error, modifier = Modifier.size(16.dp))
                }
            }
            Text(note, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}
