package com.openvibes.notessync.markdown

/**
 * A GFM pipe table, parsed from a [MarkdownBlock.Table]'s raw Markdown so the editor can show a grid.
 *
 * The block keeps its raw Markdown: a table nobody touches round-trips byte for byte. Once a cell,
 * row or column is edited, the block's text becomes [serialize], the canonical form (columns padded
 * so they line up, one space inside each pipe). Cell text is inline Markdown; a `|` inside a cell is
 * stored unescaped here and written as `\|`. Same rules as the macOS `MarkdownTable`.
 */
data class MarkdownTable(
    val header: List<String>,
    val align: List<Align>,
    val rows: List<List<String>>,
    /** Column widths the user set by dragging, in dp; null = automatic. */
    val widths: List<Int?> = List(header.size) { null },
) {
    enum class Align { NONE, LEFT, CENTER, RIGHT }

    val columnCount: Int get() = header.size

    fun cell(row: Int, col: Int): String {
        if (col !in 0 until columnCount) return ""
        if (row < 0) return header[col]
        return rows.getOrNull(row)?.getOrNull(col) ?: ""
    }

    /** Row -1 is the header. */
    fun withCell(row: Int, col: Int, text: String): MarkdownTable {
        if (col !in 0 until columnCount) return this
        val t = text.replace("\n", " ")
        if (row < 0) return copy(header = header.toMutableList().also { it[col] = t })
        if (row !in rows.indices) return this
        return copy(rows = rows.mapIndexed { r, cells -> if (r == row) cells.toMutableList().also { it[col] = t } else cells })
    }

    fun withRowInserted(index: Int): MarkdownTable =
        copy(rows = rows.toMutableList().also { it.add(index.coerceIn(0, rows.size), List(columnCount) { "" }) })

    fun withRowRemoved(index: Int): MarkdownTable =
        if (index !in rows.indices) this else copy(rows = rows.toMutableList().also { it.removeAt(index) })

    fun withColumnInserted(index: Int): MarkdownTable {
        val i = index.coerceIn(0, columnCount)
        return MarkdownTable(
            header = header.toMutableList().also { it.add(i, "") },
            align = align.toMutableList().also { it.add(i, Align.NONE) },
            rows = rows.map { r -> r.toMutableList().also { it.add(i, "") } },
            widths = widths.toMutableList().also { it.add(i, null) },
        )
    }

    fun withColumnRemoved(index: Int): MarkdownTable {
        if (columnCount <= 1 || index !in 0 until columnCount) return this
        return MarkdownTable(
            header = header.toMutableList().also { it.removeAt(index) },
            align = align.toMutableList().also { it.removeAt(index) },
            rows = rows.map { r -> r.toMutableList().also { it.removeAt(index) } },
            widths = widths.toMutableList().also { it.removeAt(index) },
        )
    }

    /** The checkbox in a body cell, or null (the header never has one). */
    fun checkbox(row: Int, col: Int): CellCheckbox? = if (row < 0) null else CellCheckbox.parse(cell(row, col))

    /** Ticks or unticks a checkbox cell; other cells stay as they are. */
    fun withCheckboxToggled(row: Int, col: Int): MarkdownTable {
        val box = checkbox(row, col) ?: return this
        return withCell(row, col, box.copy(checked = !box.checked).text)
    }

    /** Puts an unticked checkbox in front of a body cell's text, or takes it away (keeping the label). */
    fun withCheckbox(row: Int, col: Int, on: Boolean): MarkdownTable {
        if (row < 0) return this
        val box = checkbox(row, col)
        return when {
            on && box == null -> withCell(row, col, CellCheckbox(false, cell(row, col)).text)
            !on && box != null -> withCell(row, col, box.label)
            else -> this
        }
    }

    fun withAlign(col: Int, a: Align): MarkdownTable =
        if (col !in 0 until columnCount) this else copy(align = align.toMutableList().also { it[col] = a })

    fun withWidth(col: Int, width: Int?): MarkdownTable =
        if (col !in 0 until columnCount) this
        else copy(widths = widths.toMutableList().also { it[col] = width?.coerceIn(WIDTH_RANGE) })

    val hasWidths: Boolean get() = widths.any { it != null }

    /** Canonical Markdown: `| a | b |` rows, columns padded to the same width. */
    fun serialize(): String {
        val n = columnCount
        fun esc(s: String) = s.replace("\n", " ").replace("|", "\\|")
        val head = header.map(::esc)
        val body = rows.map { r -> r.map(::esc) }
        val width = IntArray(n) { c ->
            maxOf(3, head[c].codePointCount(0, head[c].length), body.maxOfOrNull { it[c].codePointCount(0, it[c].length) } ?: 0)
        }
        fun line(cells: List<String>) = "| " + (0 until n).joinToString(" | ") { c ->
            cells[c] + " ".repeat(width[c] - cells[c].codePointCount(0, cells[c].length))
        } + " |"
        val delim = "| " + (0 until n).joinToString(" | ") { c ->
            val w = width[c]
            when (align[c]) {
                Align.NONE -> "-".repeat(w)
                Align.LEFT -> ":" + "-".repeat(w - 1)
                Align.RIGHT -> "-".repeat(w - 1) + ":"
                Align.CENTER -> ":" + "-".repeat(w - 2) + ":"
            }
        } + " |"
        val out = listOf(line(head), delim) + body.map(::line)
        val sized = if (hasWidths) listOf("<!-- widths: " + widths.joinToString(" ") { it?.toString() ?: "-" } + " -->") else emptyList()
        return (out + sized).joinToString("\n")
    }

    companion object {
        /** Builds a table, padding every row (and the header) to the widest row. */
        fun of(
            header: List<String>,
            align: List<Align> = emptyList(),
            rows: List<List<String>>,
            widths: List<Int?> = emptyList(),
        ): MarkdownTable {
            val n = maxOf(1, header.size, rows.maxOfOrNull { it.size } ?: 0)
            fun <T> pad(list: List<T>, fill: T) = if (list.size >= n) list else list + List(n - list.size) { fill }
            return MarkdownTable(pad(header, ""), pad(align, Align.NONE), rows.map { pad(it, "") }, pad(widths, null).take(n))
        }

        val WIDTH_RANGE = 40..2000
        private val WIDTHS_REGEX = Regex("""^<!-- widths:((?: (?:\d{1,5}|-))+) *-->\s*$""")

        /**
         * `<!-- widths: 120 - 340 -->`, the line right under a table: one number or `-` (automatic) per
         * column (CONTRACT §3). Null for any other line.
         */
        fun parseWidths(line: String): List<Int?>? =
            WIDTHS_REGEX.matchEntire(line)?.groupValues?.get(1)?.trim()?.split(Regex(" +"))
                ?.map { p -> if (p == "-") null else p.toInt().coerceIn(WIDTH_RANGE) }

        /** The table as other apps should get it: without the widths line. */
        fun withoutWidths(text: String): String = text.split("\n").filter { parseWidths(it) == null }.joinToString("\n")

        fun blank(columns: Int = 3, rows: Int = 2): MarkdownTable {
            val c = columns.coerceAtLeast(1)
            return of(
                header = (1..c).map { "Column $it" },
                rows = List(rows.coerceAtLeast(1)) { List(c) { "" } },
            )
        }

        /** Null when the text isn't a GFM table (no delimiter row under the header). */
        fun parse(text: String): MarkdownTable? {
            val lines = text.split("\n").map { it.trim() }.filter { it.isNotEmpty() }
            if (lines.size < 2) return null
            val aligns = delimiter(lines[1]) ?: return null
            val header = splitRow(lines[0])
            if (header.isEmpty()) return null
            val widths = lines.last().let(::parseWidths)
            val body = lines.drop(2).let { if (widths != null) it.dropLast(1) else it }
            return of(header, aligns, body.map(::splitRow), widths.orEmpty())
        }

        private fun delimiter(line: String): List<Align>? {
            val cells = splitRow(line)
            if (cells.isEmpty()) return null
            return cells.map { c ->
                val s = c.trim()
                val left = s.startsWith(":")
                val right = s.endsWith(":")
                val dashes = s.trim(':')
                if (dashes.isEmpty() || dashes.any { it != '-' }) return null
                when {
                    left && right -> Align.CENTER
                    left -> Align.LEFT
                    right -> Align.RIGHT
                    else -> Align.NONE
                }
            }
        }

        /** Splits `| a | b \| c |` into `[a, b | c]`. Pipes inside backtick code spans don't split. */
        internal fun splitRow(line: String): List<String> {
            var s = line.trim()
            if (s.startsWith("|")) s = s.substring(1)
            if (s.endsWith("|") && !s.endsWith("\\|")) s = s.dropLast(1)
            val cells = mutableListOf<String>()
            val cur = StringBuilder()
            var inCode = 0
            var i = 0
            while (i < s.length) {
                val ch = s[i]
                if (ch == '\\' && i + 1 < s.length && s[i + 1] == '|') {
                    cur.append('|'); i += 2; continue
                }
                if (ch == '`') {
                    var run = 0
                    while (i < s.length && s[i] == '`') { run++; i++ }
                    cur.append("`".repeat(run))
                    if (inCode == 0) inCode = run else if (inCode == run) inCode = 0
                    continue
                }
                if (ch == '|' && inCode == 0) {
                    cells.add(cur.toString().trim()); cur.setLength(0)
                } else {
                    cur.append(ch)
                }
                i++
            }
            cells.add(cur.toString().trim())
            return cells
        }
    }
}

/**
 * A table cell that starts with `[ ]` or `[x]` is a checkbox, with the rest of the cell as its label.
 * Same rule as the macOS `CellCheckbox` and CONTRACT §3. Only the label's leading spaces are dropped.
 */
data class CellCheckbox(val checked: Boolean, val label: String) {
    /** The cell's text: `[x] label`, or just `[ ]` without a label. */
    val text: String get() = (if (checked) "[x]" else "[ ]") + (if (label.isEmpty()) "" else " $label")

    companion object {
        fun parse(cell: String): CellCheckbox? {
            val s = cell.trimStart(' ', '\t')
            val checked = when {
                s.startsWith("[ ]") -> false
                s.startsWith("[x]") || s.startsWith("[X]") -> true
                else -> return null
            }
            val rest = s.substring(3)
            if (rest.isNotEmpty() && rest[0] != ' ' && rest[0] != '\t') return null
            return CellCheckbox(checked, rest.trimStart(' ', '\t'))
        }
    }
}
