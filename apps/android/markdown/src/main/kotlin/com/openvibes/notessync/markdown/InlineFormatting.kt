package com.openvibes.notessync.markdown

/** Result of a formatting command: the block's new text and selection (start, end). */
data class FormatEdit(val text: String, val selStart: Int, val selEnd: Int)

/**
 * Colors and the highlighter on a block's raw Markdown (same rules as the macOS app):
 * - [setColor] wraps the selection in `[text]{.red}` / `[text]{.bg-red}`, or, when the selection is in
 *   a color span, changes that span (null removes the color, and the span when nothing is left).
 * - [toggleHighlight] wraps the selection in `==text==`, or removes the background the caret is in.
 */
object InlineFormatting {
    private data class Span(val start: Int, val end: Int, val contentStart: Int, val contentEnd: Int,
                            val text: NoteColor?, val bg: NoteColor?, val isMark: Boolean)

    private val COLOR_SPAN = Regex("""\[((?:[^\[\]\n]|\[[^\[\]\n]*\])+)\]\{([^}\n]{1,40})\}""")
    private val MARK_SPAN = Regex("""(?<!=)==(?=\S)([^\n]*?\S)==(?!=)""")

    private fun spans(text: String): List<Span> {
        val out = mutableListOf<Span>()
        for (m in COLOR_SPAN.findAll(text)) {
            val colors = NoteColor.parseClasses(m.groupValues[2]) ?: continue
            // skip a link label like [a](b) — a color span needs `{` right after `]`
            val g = m.groups[1]!!.range
            out += Span(m.range.first, m.range.last + 1, g.first, g.last + 1, colors.first, colors.second, false)
        }
        for (m in MARK_SPAN.findAll(text)) {
            val g = m.groups[1]!!.range
            out += Span(m.range.first, m.range.last + 1, g.first, g.last + 1, null, NoteColor.YELLOW, true)
        }
        return out
    }

    private fun spanAt(text: String, start: Int, end: Int, needBackground: Boolean = false): Span? =
        spans(text).filter { !needBackground || it.bg != null }.lastOrNull { s ->
            if (start == end) start >= s.contentStart && start <= s.contentEnd
            else start >= s.start && end <= s.end
        }

    private fun trimmed(text: String, start: Int, end: Int): Pair<Int, Int> {
        var a = start
        var b = end
        while (a < b && text[a].isWhitespace()) a++
        while (b > a && text[b - 1].isWhitespace()) b--
        return a to b
    }

    fun setColor(text: String, selStart: Int, selEnd: Int, color: NoteColor?, background: Boolean): FormatEdit {
        val s0 = selStart.coerceIn(0, text.length)
        val e0 = selEnd.coerceIn(s0, text.length)
        val hit = spanAt(text, s0, e0)
        if (hit != null) {
            var t = hit.text
            var b = hit.bg
            if (background) b = color else t = color
            val inner = text.substring(hit.contentStart, hit.contentEnd)
            val (replacement, lead) = when {
                t == null && b == null -> inner to 0
                t == null && b == NoteColor.YELLOW && hit.isMark -> "==$inner==" to 2
                else -> "[$inner]{${NoteColor.classes(t, b)}}" to 1
            }
            val out = text.substring(0, hit.start) + replacement + text.substring(hit.end)
            return FormatEdit(out, hit.start + lead, hit.start + lead + inner.length)
        }
        if (color == null || s0 == e0) return FormatEdit(text, s0, e0)
        val (a, b) = trimmed(text, s0, e0)
        if (a == b) return FormatEdit(text, s0, e0)
        val cls = if (background) NoteColor.classes(null, color) else NoteColor.classes(color, null)
        val out = text.substring(0, a) + "[" + text.substring(a, b) + "]{" + cls + "}" + text.substring(b)
        return FormatEdit(out, a + 1, b + 1)
    }

    fun toggleHighlight(text: String, selStart: Int, selEnd: Int): FormatEdit {
        val s0 = selStart.coerceIn(0, text.length)
        val e0 = selEnd.coerceIn(s0, text.length)
        if (spanAt(text, s0, e0, needBackground = true) != null) return setColor(text, s0, e0, null, background = true)
        if (s0 == e0) return FormatEdit(text.substring(0, s0) + "====" + text.substring(s0), s0 + 2, s0 + 2)
        var (a, b) = trimmed(text, s0, e0)
        if (a == b) { a = s0; b = e0 }
        val out = text.substring(0, a) + "==" + text.substring(a, b) + "==" + text.substring(b)
        return FormatEdit(out, a + 2, b + 2)
    }
}
