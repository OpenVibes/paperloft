package com.openvibes.notessync.ui.components

import android.graphics.Paint
import android.graphics.Typeface
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.isSpecified
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.core.content.res.ResourcesCompat
import com.openvibes.notessync.R
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.openvibes.notessync.markdown.CellCheckbox
import com.openvibes.notessync.markdown.MarkdownTable
import kotlinx.coroutines.delay
import kotlin.math.min

/** The look of a grid: the editor's, or the smaller one in AI answers. */
private class GridLook(val text: TextStyle, val header: TextStyle, val padH: Dp, val padV: Dp, val minCol: Dp, val maxCol: Dp, val box: Dp) {
    val boxGap = 6.dp
}

@Composable
private fun gridLook(compact: Boolean): GridLook {
    val text = if (compact) MaterialTheme.typography.bodyMedium else MaterialTheme.typography.bodyLarge
    return remember(text, compact) {
        GridLook(text, text.copy(fontWeight = FontWeight.SemiBold), if (compact) 8.dp else 10.dp, if (compact) 5.dp else 8.dp,
            64.dp, if (compact) 200.dp else 240.dp, if (compact) 18.dp else 20.dp)
    }
}

/**
 * What the user is doing in one table: the cell being edited, the open menu, a column being dragged. It lives
 * outside the rows, so a row can leave the screen (the editor's list makes only the visible ones) without
 * losing anything.
 */
@Stable
class TableUi {
    /** The table as last shown; set by the screen before the rows are drawn. */
    var table: MarkdownTable = MarkdownTable.blank()
    var onChange: (MarkdownTable) -> Unit = {}

    /** Shown as raw Markdown instead of a grid. */
    var raw by mutableStateOf(false)
    var editing by mutableStateOf<Pair<Int, Int>?>(null)
    var draft by mutableStateOf(TextFieldValue(""))
    var menuFor by mutableStateOf<Pair<Int, Int>?>(null)

    /** Every column's width in dp while an edge is being dragged; saved when the finger lifts. */
    var dragged by mutableStateOf<List<Float>?>(null)
    var draggedColumn by mutableStateOf(-1)
    val scroll = ScrollState(0)

    /** The cell's text for what the field holds: a checkbox cell's field holds only its label. */
    private fun composed(row: Int, col: Int): String =
        table.checkbox(row, col)?.let { CellCheckbox(it.checked, draft.text.trimStart()).text } ?: draft.text

    /** The table with the cell being edited written in. */
    private fun committed(): MarkdownTable {
        val e = editing ?: return table
        val text = composed(e.first, e.second)
        return if (table.cell(e.first, e.second) != text) table.withCell(e.first, e.second, text) else table
    }

    private fun set(t: MarkdownTable) {
        if (t == table) return
        table = t
        onChange(t)
    }

    fun commit() = set(committed())

    /** Writes the cell being edited, ends the edit and changes the table. */
    fun apply(change: (MarkdownTable) -> MarkdownTable) {
        val t = committed()
        editing = null
        set(change(t))
    }

    fun begin(row: Int, col: Int) {
        val text = table.checkbox(row, col)?.label ?: table.cell(row, col)
        draft = TextFieldValue(text, TextRange(text.length))
        editing = row to col
    }

    /** Ticks a box; the cell being typed in keeps its caret when it is the one ticked. */
    fun toggle(row: Int, col: Int) {
        set(committed().withCheckboxToggled(row, col))
        if (editing != (row to col)) editing = null
    }

    fun next(row: Int, col: Int) {
        var t = committed()
        var r = row
        var c = col + 1
        if (c >= t.columnCount) { c = 0; r += 1 }
        if (r >= t.rows.size) t = t.withRowInserted(t.rows.size)
        set(t)
        begin(r, c)
    }

    fun startResize(col: Int, widths: List<Dp>) {
        if (editing != null) { commit(); editing = null }
        draggedColumn = col
        dragged = widths.map { it.value }
    }

    /** The other columns stay as wide as they were, so only this one follows the finger. */
    fun resizeBy(dp: Float) {
        val range = MarkdownTable.WIDTH_RANGE
        dragged = dragged?.mapIndexed { i, w -> if (i == draggedColumn) (w + dp).coerceIn(range.first.toFloat(), range.last.toFloat()) else w }
    }

    fun endResize(save: Boolean) {
        val all = dragged
        if (save && all != null) set(all.foldIndexed(table) { i, t, w -> t.withWidth(i, Math.round(w)) })
        dragged = null
        draggedColumn = -1
    }
}

fun MarkdownTable.withoutColumnWidths(): MarkdownTable = (0 until columnCount).fold(this) { t, c -> t.withWidth(c, null) }

/** Column widths for [table] in a space [available] wide. */
@Composable
fun rememberTableWidths(table: MarkdownTable, available: Dp, compact: Boolean = false): List<Dp> {
    val look = gridLook(compact)
    val density = LocalDensity.current
    val context = LocalContext.current
    val font = remember(context) { ResourcesCompat.getFont(context, R.font.inter) ?: Typeface.DEFAULT }
    val natural = remember(table, compact, density) { naturalWidths(table, look, density, font) }
    return remember(natural, table, available) {
        if (table.hasWidths) table.widths.mapIndexed { c, w -> w?.dp ?: natural[c] } else fitColumns(natural, available - 2.dp, look.minCol)
    }
}

/** Every column as wide as its longest text on one line, within limits. Long texts are not measured: they wrap anyway. */
private fun naturalWidths(table: MarkdownTable, look: GridLook, density: Density, font: Typeface): List<Dp> = with(density) {
    fun paint(style: TextStyle) = Paint().apply {
        textSize = style.fontSize.toPx()
        typeface = font
        fontVariationSettings = "'wght' ${style.fontWeight?.weight ?: 400}"
        if (style.letterSpacing.isSpecified && style.letterSpacing.isSp) letterSpacing = style.letterSpacing.toPx() / textSize
    }
    val body = paint(look.text)
    val head = paint(look.header)
    val limit = look.maxCol.toPx()
    (0 until table.columnCount).map { c ->
        var w = head.measureText(table.header[c])
        for (r in table.rows) {
            if (w >= limit) break
            val cell = r[c]
            val box = CellCheckbox.parse(cell)
            val text = box?.label ?: cell
            if (text.length > 80) { w = limit; break }
            w = maxOf(w, body.measureText(text) + if (box != null) (look.box + look.boxGap).toPx() else 0f)
        }
        (w.toDp() + look.padH * 2 + 4.dp).coerceIn(look.minCol, look.maxCol)
    }
}

/**
 * A pipe table drawn as a grid, for reading (AI answers). The editor puts the same [TableRow]s straight into its
 * list, so a table of hundreds of rows costs only what is on screen.
 */
@Composable
fun TableGrid(table: MarkdownTable, onOpenPage: (String) -> Unit, modifier: Modifier = Modifier, compact: Boolean = false) {
    val ui = remember { TableUi() }
    ui.table = table
    BoxWithConstraints(modifier = modifier.fillMaxWidth()) {
        val widths = rememberTableWidths(table, maxWidth, compact)
        Column {
            for (r in -1 until table.rows.size) TableRow(ui, table, r, widths, onOpenPage, editable = false, compact = compact)
        }
    }
}

/** The outline of one row: rounded above the header and below the last row. */
private fun DrawScope.rowOutline(first: Boolean, last: Boolean, color: Color) {
    val s = 1.dp.toPx()
    val k = 8.dp.toPx() * 2
    val l = s / 2
    val r = size.width - s / 2
    val t = if (first) s / 2 else 0f
    val b = if (last) size.height - s / 2 else size.height
    val p = Path()
    p.moveTo(l, if (last) b - k / 2 else b)
    if (first) {
        p.arcTo(Rect(l, t, l + k, t + k), 180f, 90f, false)
        p.arcTo(Rect(r - k, t, r, t + k), 270f, 90f, false)
    } else {
        p.lineTo(l, t)
        p.moveTo(r, t)
    }
    if (last) {
        p.arcTo(Rect(r - k, b - k, r, b), 0f, 90f, false)
        p.arcTo(Rect(l, b - k, l + k, b), 90f, 90f, false)
    } else {
        p.lineTo(r, b)
    }
    drawPath(p, color, style = Stroke(s))
}

/**
 * One row of a grid (-1 is the header). In the editor a tap edits a cell, the keyboard's Next key moves to the
 * next cell (adding a row after the last one), a long press opens row and column actions, and dragging a
 * column's edge in the header changes its width. A body cell starting with `[ ]` or `[x]` shows a checkbox
 * (CONTRACT §3): tapping the box ticks it, tapping the text edits only the label.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun TableRow(
    ui: TableUi,
    table: MarkdownTable,
    r: Int,
    columnWidths: List<Dp>,
    onOpenPage: (String) -> Unit,
    editable: Boolean,
    compact: Boolean = false,
) {
    val look = gridLook(compact)
    val drag = ui.dragged
    val widths = if (drag != null && drag.size == table.columnCount) drag.map { it.dp } else columnWidths
    val line = MaterialTheme.colorScheme.outlineVariant
    val accent = MaterialTheme.colorScheme.primary
    val isHeader = r < 0
    val lastRow = r == table.rows.size - 1
    val shape = RoundedCornerShape(if (isHeader) 8.dp else 0.dp, if (isHeader) 8.dp else 0.dp, if (lastRow) 8.dp else 0.dp, if (lastRow) 8.dp else 0.dp)
    val latestWidths by rememberUpdatedState(widths)
    Box(Modifier.fillMaxWidth().horizontalScroll(ui.scroll)) {
        Row(
            modifier = Modifier
                .height(IntrinsicSize.Min)
                .clip(shape)
                .then(if (isHeader) Modifier.background(MaterialTheme.colorScheme.surfaceVariant) else Modifier)
                .drawBehind { rowOutline(isHeader, lastRow, line) },
        ) {
            for (c in 0 until table.columnCount) {
                val lastCol = c == table.columnCount - 1
                val style = (if (isHeader) look.header else look.text).copy(
                    color = MaterialTheme.colorScheme.onSurface,
                    textAlign = when (table.align[c]) {
                        MarkdownTable.Align.CENTER -> TextAlign.Center
                        MarkdownTable.Align.RIGHT -> TextAlign.End
                        else -> TextAlign.Start
                    },
                )
                val isEditing = ui.editing == (r to c)
                Box(
                    modifier = Modifier
                        .width(widths.getOrElse(c) { look.minCol })
                        .fillMaxHeight()
                        .then(if (isEditing) Modifier.background(accent.copy(alpha = 0.10f)) else Modifier)
                        .drawBehind {
                            val s = 1.dp.toPx()
                            if (!lastCol) drawLine(line, Offset(size.width - s / 2, 0f), Offset(size.width - s / 2, size.height), s)
                            if (!lastRow) drawLine(line, Offset(0f, size.height - s / 2), Offset(size.width, size.height - s / 2), s)
                            if (ui.draggedColumn == c) drawLine(accent, Offset(size.width - s, 0f), Offset(size.width - s, size.height), s * 2)
                        }
                        .then(
                            if (editable) Modifier.combinedClickable(
                                onClick = { if (ui.editing != (r to c)) { ui.commit(); ui.begin(r, c) } },
                                onLongClick = { ui.menuFor = r to c },
                            ) else Modifier,
                        ),
                ) {
                    val box = table.checkbox(r, c)
                    Row(verticalAlignment = Alignment.Top, modifier = Modifier.padding(horizontal = look.padH, vertical = look.padV)) {
                        if (box != null) {
                            Icon(
                                if (box.checked) Icons.Filled.CheckBox else Icons.Outlined.CheckBoxOutlineBlank,
                                contentDescription = if (box.checked) "Checked" else "Not checked",
                                tint = if (box.checked) accent else MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier
                                    .padding(top = 1.dp)
                                    .size(look.box)
                                    .then(if (editable) Modifier.clickable { ui.toggle(r, c) } else Modifier),
                            )
                            Spacer(Modifier.width(look.boxGap))
                        }
                        if (isEditing) {
                            CellField(ui, r, c, style, accent)
                        } else {
                            Text(
                                text = buildInlineMarkdownAnnotatedString(box?.label ?: table.cell(r, c), onOpenPage),
                                style = style,
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                    }
                    if (isHeader && editable) {
                        // The column's edge: drag it to change the width. The small grip shows where.
                        Box(
                            contentAlignment = Alignment.CenterEnd,
                            modifier = Modifier
                                .align(Alignment.CenterEnd)
                                .width(24.dp)
                                .fillMaxHeight()
                                .semantics { contentDescription = "Drag to resize column ${c + 1}" }
                                .pointerInput(ui, c) {
                                    detectHorizontalDragGestures(
                                        onDragStart = { ui.startResize(c, latestWidths) },
                                        onDragEnd = { ui.endResize(save = true) },
                                        onDragCancel = { ui.endResize(save = false) },
                                    ) { change, dx ->
                                        change.consume()
                                        ui.resizeBy(dx.toDp().value)
                                    }
                                },
                        ) {
                            Box(
                                Modifier
                                    .padding(end = 3.dp)
                                    .size(width = 3.dp, height = 16.dp)
                                    .background(
                                        if (ui.draggedColumn == c) accent else MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.35f),
                                        RoundedCornerShape(2.dp),
                                    ),
                            )
                        }
                    }
                    if (ui.menuFor == (r to c)) DropdownMenu(expanded = true, onDismissRequest = { ui.menuFor = null }) {
                        @Composable
                        fun act(label: String, change: (MarkdownTable) -> MarkdownTable) =
                            DropdownMenuItem(text = { Text(label) }, onClick = {
                                ui.menuFor = null; ui.apply(change)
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
                        if (table.hasWidths) act("Reset column widths") { it.withoutColumnWidths() }
                    }
                }
            }
        }
    }
}

@Composable
private fun CellField(ui: TableUi, r: Int, c: Int, style: TextStyle, accent: Color) {
    val focus = remember { FocusRequester() }
    // onFocusChanged reports "not focused" once when the field first appears; only a real focus loss ends the edit.
    var hadFocus by remember(r, c) { mutableStateOf(false) }
    LaunchedEffect(r, c) { focus.requestFocus() }
    // Saved shortly after each pause in typing, like the rest of the page, not only when the cell is left.
    LaunchedEffect(ui.draft.text) { delay(400); if (ui.editing == (r to c)) ui.commit() }
    // Scrolled out of sight or the page closed: what was typed is kept.
    DisposableEffect(r, c) { onDispose { if (ui.editing == (r to c)) ui.commit() } }
    BasicTextField(
        value = ui.draft,
        onValueChange = { ui.draft = it.copy(text = it.text.replace("\n", " ")) },
        textStyle = style,
        cursorBrush = SolidColor(accent),
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
        keyboardActions = KeyboardActions(onNext = { ui.next(r, c) }),
        modifier = Modifier
            .fillMaxWidth()
            .focusRequester(focus)
            .onFocusChanged { f ->
                if (f.isFocused) {
                    hadFocus = true
                } else if (hadFocus && ui.editing == (r to c)) {
                    ui.commit(); ui.editing = null
                }
            },
    )
}

/** Under an editable grid: add a row or a column, and the table's own menu. */
@Composable
fun TableFooter(ui: TableUi, table: MarkdownTable, onEditRaw: () -> Unit, onDelete: () -> Unit) {
    var moreOpen by remember { mutableStateOf(false) }
    // Only while the table is being worked on; a long press on a cell has the same actions at any time.
    if (ui.editing == null && !moreOpen) {
        Spacer(Modifier.height(10.dp))
        return
    }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(2.dp)) {
        TextButton(onClick = { ui.apply { it.withRowInserted(it.rows.size) } }) {
            Icon(Icons.Outlined.Add, contentDescription = null, modifier = Modifier.size(16.dp))
            Spacer(Modifier.width(4.dp))
            Text("Row", style = MaterialTheme.typography.labelLarge)
        }
        TextButton(onClick = { ui.apply { it.withColumnInserted(it.columnCount) } }) {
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
                if (table.hasWidths) DropdownMenuItem(text = { Text("Reset column widths") }, onClick = {
                    moreOpen = false; ui.apply { it.withoutColumnWidths() }
                })
                DropdownMenuItem(text = { Text("Edit as Markdown") }, onClick = {
                    moreOpen = false; ui.commit(); ui.editing = null; onEditRaw()
                })
                DropdownMenuItem(text = { Text("Delete table") }, onClick = {
                    moreOpen = false; ui.editing = null; onDelete()
                })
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
