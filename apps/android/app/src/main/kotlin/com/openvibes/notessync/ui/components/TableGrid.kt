package com.openvibes.notessync.ui.components

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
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
import androidx.compose.material.icons.outlined.Add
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
import com.openvibes.notessync.markdown.MarkdownTable
import kotlin.math.min

/**
 * A pipe table drawn as a grid. Read-only in AI answers; in the editor ([editable]) a tap edits a
 * cell, the keyboard's Next key moves to the next cell (adding a row after the last one), and a long
 * press opens row and column actions. Every finished cell edit calls [onChange] with the new table.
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

    fun commit() {
        val e = editing ?: return
        if (table.cell(e.first, e.second) != draft.text) onChange(table.withCell(e.first, e.second, draft.text))
    }

    fun begin(row: Int, col: Int, source: MarkdownTable = table) {
        val text = source.cell(row, col)
        draft = TextFieldValue(text, TextRange(text.length))
        editing = row to col
    }

    fun next(row: Int, col: Int) {
        commit()
        var t = if (table.cell(row, col) != draft.text) table.withCell(row, col, draft.text) else table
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
    val natural: List<Dp> = remember(table, compact) {
        (0 until table.columnCount).map { c ->
            var px = measurer.measure(table.header[c], headerStyle).size.width
            for (r in table.rows) px = maxOf(px, measurer.measure(r[c], baseStyle).size.width)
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
                                            text = buildInlineMarkdownAnnotatedString(table.cell(r, c), onOpenPage),
                                            style = style,
                                            modifier = Modifier.fillMaxWidth(),
                                        )
                                    }
                                    DropdownMenu(expanded = menuFor == (r to c), onDismissRequest = { menuFor = null }) {
                                        @Composable
                                        fun act(label: String, change: (MarkdownTable) -> MarkdownTable) =
                                            DropdownMenuItem(text = { Text(label) }, onClick = {
                                                menuFor = null; commit(); editing = null; onChange(change(table))
                                            })
                                        if (r >= 0) act("Insert row above") { it.withRowInserted(r) }
                                        act("Insert row below") { it.withRowInserted(r + 1) }
                                        if (r >= 0) act("Delete row") { it.withRowRemoved(r) }
                                        HorizontalDivider()
                                        act("Insert column left") { it.withColumnInserted(c) }
                                        act("Insert column right") { it.withColumnInserted(c + 1) }
                                        if (table.columnCount > 1) act("Delete column") { it.withColumnRemoved(c) }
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
