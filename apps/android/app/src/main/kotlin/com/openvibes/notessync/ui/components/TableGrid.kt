package com.openvibes.notessync.ui.components

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckBox
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.CheckBoxOutlineBlank
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.openvibes.notessync.markdown.CellCheckbox
import com.openvibes.notessync.markdown.MarkdownTable
import kotlin.math.min

/**
 * A pipe table drawn as a grid. Read-only in AI answers; in the editor ([editable]) a tap edits a
 * cell, the keyboard's Next key moves to the next cell (adding a row after the last one), and a long
 * press opens row and column actions. Every finished cell edit calls [onChange] with the new table.
 * A body cell starting with `[ ]` or `[x]` shows a checkbox (CONTRACT §3): tapping the box ticks it,
 * tapping the text edits only the label.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun TableGrid(
    table: MarkdownTable,
    onOpenPage: (String) -> Unit,
    modifier: Modifier = Modifier,
    editable: Boolean = false,
    compact: Boolean = false,
    onChange: (MarkdownTable) -> Unit = {},
    onEditRaw: (() -> Unit)? = null,
    onDelete: (() -> Unit)? = null,
) {
    val baseStyle = if (compact) MaterialTheme.typography.bodyMedium else MaterialTheme.typography.bodyLarge
    val headerStyle = baseStyle.copy(fontWeight = FontWeight.SemiBold)
    val padH = if (compact) 8.dp else 10.dp
    val padV = if (compact) 5.dp else 8.dp
    val minCol = 64.dp
    val maxCol = if (compact) 200.dp else 240.dp
    val line = MaterialTheme.colorScheme.outlineVariant
    val headerBg = MaterialTheme.colorScheme.surfaceVariant
    val accent = MaterialTheme.colorScheme.primary

    var editing by remember { mutableStateOf<Pair<Int, Int>?>(null) }
    var draft by remember { mutableStateOf(TextFieldValue("")) }
    var menuFor by remember { mutableStateOf<Pair<Int, Int>?>(null) }
    var moreOpen by remember { mutableStateOf(false) }

    /** The cell's text for what the field holds: a checkbox cell's field holds only its label. */
    fun composed(row: Int, col: Int, source: MarkdownTable = table): String =
        source.checkbox(row, col)?.let { CellCheckbox(it.checked, draft.text.trimStart()).text } ?: draft.text

    /** The table with the cell being edited written in. */
    fun committed(): MarkdownTable {
        val e = editing ?: return table
        val text = composed(e.first, e.second)
        return if (table.cell(e.first, e.second) != text) table.withCell(e.first, e.second, text) else table
    }

    fun commit() {
        val t = committed()
        if (t != table) onChange(t)
    }

    fun begin(row: Int, col: Int, source: MarkdownTable = table) {
        val text = source.checkbox(row, col)?.label ?: source.cell(row, col)
        draft = TextFieldValue(text, TextRange(text.length))
        editing = row to col
    }

    /** Ticks a box; the cell being typed in keeps its caret when it is the one ticked. */
    fun toggle(row: Int, col: Int) {
        onChange(committed().withCheckboxToggled(row, col))
        if (editing != (row to col)) editing = null
    }

    fun next(row: Int, col: Int) {
        var t = committed()
        if (t != table) onChange(t)
        var r = row
        var c = col + 1
        if (c >= t.columnCount) { c = 0; r += 1 }
        if (r >= t.rows.size) {
            t = t.withRowInserted(t.rows.size)
            onChange(t)
        }
        begin(r, c, t)
    }

    val measurer = rememberTextMeasurer()
    val density = LocalDensity.current
    val boxSize = if (compact) 18.dp else 20.dp
    val boxGap = 6.dp
    val natural: List<Dp> = remember(table, compact) {
        (0 until table.columnCount).map { c ->
            var px = measurer.measure(table.header[c], headerStyle).size.width
            for (r in table.rows) {
                val box = CellCheckbox.parse(r[c])
                val extra = if (box != null) with(density) { (boxSize + boxGap).roundToPx() } else 0
                px = maxOf(px, measurer.measure(box?.label ?: r[c], baseStyle).size.width + extra)
            }
            val w = with(density) { px.toDp() } + padH * 2 + 2.dp
            w.coerceIn(minCol, maxCol)
        }
    }

    Column(modifier = modifier.fillMaxWidth()) {
        BoxWithConstraints(modifier = Modifier.fillMaxWidth()) {
            val widths = fitColumns(natural, maxWidth - 2.dp, minCol)
            val scrolls = widths.fold(0.dp) { a, b -> a + b } > maxWidth - 2.dp
            val gridModifier = if (scrolls) Modifier.horizontalScroll(rememberScrollState()) else Modifier
            Box(modifier = gridModifier) {
                Column(
                    modifier = Modifier
                        .clip(RoundedCornerShape(8.dp))
                        .border(1.dp, line, RoundedCornerShape(8.dp)),
                ) {
                    for (r in -1 until table.rows.size) {
                        Row(modifier = Modifier.height(IntrinsicSize.Min)) {
                            for (c in 0 until table.columnCount) {
                                val isHeader = r < 0
                                val lastCol = c == table.columnCount - 1
                                val lastRow = r == table.rows.size - 1
                                val align = when (table.align[c]) {
                                    MarkdownTable.Align.CENTER -> TextAlign.Center
                                    MarkdownTable.Align.RIGHT -> TextAlign.End
                                    else -> TextAlign.Start
                                }
                                val style = (if (isHeader) headerStyle else baseStyle).copy(
                                    color = MaterialTheme.colorScheme.onSurface,
                                    textAlign = align,
                                )
                                Box(
                                    modifier = Modifier
                                        .width(widths[c])
                                        .fillMaxHeight()
                                        .background(
                                            when {
                                                editing == (r to c) -> accent.copy(alpha = 0.10f)
                                                isHeader -> headerBg
                                                else -> MaterialTheme.colorScheme.surface.copy(alpha = 0f)
                                            },
                                        )
                                        .drawBehind {
                                            val s = 1.dp.toPx()
                                            if (!lastCol) drawLine(line, Offset(size.width - s / 2, 0f), Offset(size.width - s / 2, size.height), s)
                                            if (!lastRow) drawLine(line, Offset(0f, size.height - s / 2), Offset(size.width, size.height - s / 2), s)
                                        }
                                        .then(
                                            if (editable) Modifier.combinedClickable(
                                                onClick = { if (editing != (r to c)) { commit(); begin(r, c) } },
                                                onLongClick = { menuFor = r to c },
                                            ) else Modifier,
                                        )
                                        .padding(horizontal = padH, vertical = padV),
                                ) {
                                    val box = table.checkbox(r, c)
                                    Row(verticalAlignment = Alignment.Top) {
                                        if (box != null) {
                                            Icon(
                                                if (box.checked) Icons.Filled.CheckBox else Icons.Outlined.CheckBoxOutlineBlank,
                                                contentDescription = if (box.checked) "Checked" else "Not checked",
                                                tint = if (box.checked) accent else MaterialTheme.colorScheme.onSurfaceVariant,
                                                modifier = Modifier
                                                    .padding(top = 1.dp)
                                                    .size(boxSize)
                                                    .then(if (editable) Modifier.clickable { toggle(r, c) } else Modifier),
                                            )
                                            Spacer(Modifier.width(boxGap))
                                        }
                                        if (editing == (r to c)) {
                                            val focus = remember { FocusRequester() }
                                            // onFocusChanged reports "not focused" once when the field first
                                            // appears; only a real focus loss ends the edit.
                                            var hadFocus by remember(r, c) { mutableStateOf(false) }
                                            LaunchedEffect(r, c) { focus.requestFocus() }
                                            BasicTextField(
                                                value = draft,
                                                onValueChange = { draft = it.copy(text = it.text.replace("\n", " ")) },
                                                textStyle = style,
                                                cursorBrush = SolidColor(accent),
                                                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
                                                keyboardActions = KeyboardActions(onNext = { next(r, c) }),
                                                modifier = Modifier
                                                    .fillMaxWidth()
                                                    .focusRequester(focus)
                                                    .onFocusChanged { f ->
                                                        if (f.isFocused) {
                                                            hadFocus = true
                                                        } else if (hadFocus && editing == (r to c)) {
                                                            commit(); editing = null
                                                        }
                                                    },
                                            )
                                        } else {
                                            Text(
                                                text = buildInlineMarkdownAnnotatedString(box?.label ?: table.cell(r, c), onOpenPage),
                                                style = style,
                                                modifier = Modifier.fillMaxWidth(),
                                            )
                                        }
                                    }
                                    DropdownMenu(expanded = menuFor == (r to c), onDismissRequest = { menuFor = null }) {
                                        @Composable
                                        fun act(label: String, change: (MarkdownTable) -> MarkdownTable) =
                                            DropdownMenuItem(text = { Text(label) }, onClick = {
                                                menuFor = null; val t = committed(); editing = null; onChange(change(t))
                                            })
                                        if (r >= 0) act("Insert row above") { it.withRowInserted(r) }
                                        act("Insert row below") { it.withRowInserted(r + 1) }
                                        if (r >= 0) act("Delete row") { it.withRowRemoved(r) }
                                        HorizontalDivider()
                                        act("Insert column left") { it.withColumnInserted(c) }
                                        act("Insert column right") { it.withColumnInserted(c + 1) }
                                        if (table.columnCount > 1) act("Delete column") { it.withColumnRemoved(c) }
                                        HorizontalDivider()
                                        if (r >= 0) {
                                            if (box != null) act("Remove checkbox") { it.withCheckbox(r, c, false) }
                                            else act("Add checkbox") { it.withCheckbox(r, c, true) }
                                        }
                                        if (table.rows.isNotEmpty()) {
                                            val all = table.rows.indices.all { table.checkbox(it, c) != null }
                                            act(if (all) "Remove checkbox column" else "Make checkbox column") { t ->
                                                t.rows.indices.fold(t) { acc, i -> acc.withCheckbox(i, c, !all) }
                                            }
                                        }
                                        HorizontalDivider()
                                        act("Align left") { it.withAlign(c, MarkdownTable.Align.LEFT) }
                                        act("Align center") { it.withAlign(c, MarkdownTable.Align.CENTER) }
                                        act("Align right") { it.withAlign(c, MarkdownTable.Align.RIGHT) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        if (editable) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                TextButton(onClick = { commit(); editing = null; onChange(table.withRowInserted(table.rows.size)) }) {
                    Icon(Icons.Outlined.Add, contentDescription = null, modifier = Modifier.size(16.dp))
                    Spacer(Modifier.width(4.dp))
                    Text("Row", style = MaterialTheme.typography.labelLarge)
                }
                TextButton(onClick = { commit(); editing = null; onChange(table.withColumnInserted(table.columnCount)) }) {
                    Icon(Icons.Outlined.Add, contentDescription = null, modifier = Modifier.size(16.dp))
                    Spacer(Modifier.width(4.dp))
                    Text("Column", style = MaterialTheme.typography.labelLarge)
                }
                Spacer(Modifier.weight(1f))
                Box {
                    IconButton(onClick = { moreOpen = true }) {
                        Icon(Icons.Outlined.MoreHoriz, contentDescription = "Table options")
                    }
                    DropdownMenu(expanded = moreOpen, onDismissRequest = { moreOpen = false }) {
                        if (onEditRaw != null) DropdownMenuItem(text = { Text("Edit as Markdown") }, onClick = {
                            moreOpen = false; commit(); editing = null; onEditRaw()
                        })
                        if (onDelete != null) DropdownMenuItem(text = { Text("Delete table") }, onClick = {
                            moreOpen = false; editing = null; onDelete()
                        })
                    }
                }
            }
        }
    }
}

/**
 * Shrinks the widest columns first (their text wraps) until the table fits [available]; never below
 * [min]. Same rule as the macOS editor.
 */
internal fun fitColumns(natural: List<Dp>, available: Dp, min: Dp): List<Dp> {
    val total = natural.fold(0.dp) { a, b -> a + b }
    if (total <= available || natural.isEmpty()) return natural
    var low = min.value
    var high = natural.maxOf { it.value }
    repeat(24) {
        val mid = (low + high) / 2
        if (natural.sumOf { min(it.value, mid).toDouble() } > available.value) high = mid else low = mid
    }
    val cap = maxOf(min.value, kotlin.math.floor(low))
    return natural.map { Dp(min(it.value, cap)) }
}
