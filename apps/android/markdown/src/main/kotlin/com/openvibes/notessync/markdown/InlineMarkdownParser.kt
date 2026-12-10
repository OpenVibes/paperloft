package com.openvibes.notessync.markdown

/** Note colors (CONTRACT §3): `[text]{.red}` text color, `[text]{.bg-red}` background, `==text==` = bg yellow. */
enum class NoteColor {
    GRAY, BROWN, ORANGE, YELLOW, GREEN, BLUE, PURPLE, PINK, RED;

    val key: String get() = name.lowercase()
    val title: String get() = name.lowercase().replaceFirstChar { it.uppercase() }

    companion object {
        fun fromKey(key: String): NoteColor? = entries.firstOrNull { it.key == key }

        /** `.red .bg-yellow` → (RED, YELLOW); null when any token is unknown or none is given. */
        fun parseClasses(inner: String): Pair<NoteColor?, NoteColor?>? {
            val tokens = inner.split(' ').filter { it.isNotEmpty() }
            if (tokens.isEmpty() || tokens.size > 2) return null
            var text: NoteColor? = null
            var bg: NoteColor? = null
            for (t in tokens) {
                if (!t.startsWith(".")) return null
                val name = t.substring(1)
                if (name.startsWith("bg-")) {
                    val c = fromKey(name.substring(3)) ?: return null
                    if (bg != null) return null
                    bg = c
                } else {
                    val c = fromKey(name) ?: return null
                    if (text != null) return null
                    text = c
                }
            }
            return text to bg
        }

        fun classes(text: NoteColor?, bg: NoteColor?): String =
            listOfNotNull(text?.let { ".${it.key}" }, bg?.let { ".bg-${it.key}" }).joinToString(" ")
    }
}

sealed class InlineNode {
    data class Text(val text: String) : InlineNode()
    data class Bold(val children: List<InlineNode>) : InlineNode()
    data class Italic(val children: List<InlineNode>) : InlineNode()
    data class Strike(val children: List<InlineNode>) : InlineNode()
    data class Code(val code: String) : InlineNode()
    data class Colored(
        val children: List<InlineNode>,
        val textColor: NoteColor?,
        val background: NoteColor?,
    ) : InlineNode()
    data class Link(
        val text: String,
        val url: String,
        val isPageLink: Boolean = url.startsWith("page://"),
    ) : InlineNode()
}

object InlineMarkdownParser {
    fun parse(text: String): List<InlineNode> {
        if (text.isEmpty()) return emptyList()
        return parseRange(text, 0, text.length)
    }

    private fun parseRange(src: String, start: Int, end: Int): List<InlineNode> {
        val nodes = mutableListOf<InlineNode>()
        val buffer = StringBuilder()
        var i = start

        fun flushBuffer() {
            if (buffer.isNotEmpty()) {
                nodes.add(InlineNode.Text(buffer.toString()))
                buffer.setLength(0)
            }
        }

        while (i < end) {
            when {
                src[i] == '`' -> {
                    val close = src.indexOf('`', i + 1)
                    if (close in (i + 1) until end) {
                        flushBuffer()
                        nodes.add(InlineNode.Code(src.substring(i + 1, close)))
                        i = close + 1
                    } else {
                        buffer.append('`')
                        i++
                    }
                }

                src[i] == '[' -> {
                    val linkMatch = tryParseLink(src, i, end)
                    val colorMatch = if (linkMatch == null) tryParseColorSpan(src, i, end) else null
                    if (linkMatch != null) {
                        flushBuffer()
                        nodes.add(linkMatch.first)
                        i = linkMatch.second
                    } else if (colorMatch != null) {
                        flushBuffer()
                        val (rb, close, colors) = colorMatch
                        nodes.add(InlineNode.Colored(parseRange(src, i + 1, rb), colors.first, colors.second))
                        i = close
                    } else {
                        buffer.append('[')
                        i++
                    }
                }

                i + 1 < end && src[i] == '=' && src[i + 1] == '=' &&
                    (i + 2 >= end || src[i + 2] != '=') -> {
                    val close = if (i + 2 < end && !src[i + 2].isWhitespace()) findClosingMarker(src, "==", i + 2, end) else -1
                    if (close != -1 && close > i + 2 && !src[close - 1].isWhitespace() &&
                        (close + 2 >= end || src[close + 2] != '=')
                    ) {
                        flushBuffer()
                        nodes.add(InlineNode.Colored(parseRange(src, i + 2, close), null, NoteColor.YELLOW))
                        i = close + 2
                    } else {
                        buffer.append("==")
                        i += 2
                    }
                }

                i + 1 < end && src[i] == '*' && src[i + 1] == '*' -> {
                    val close = findClosingMarker(src, "**", i + 2, end)
                    if (close != -1 && close > i + 2) {
                        flushBuffer()
                        nodes.add(InlineNode.Bold(parseRange(src, i + 2, close)))
                        i = close + 2
                    } else {
                        buffer.append("**")
                        i += 2
                    }
                }

                i + 1 < end && src[i] == '~' && src[i + 1] == '~' -> {
                    val close = findClosingMarker(src, "~~", i + 2, end)
                    if (close != -1 && close > i + 2) {
                        flushBuffer()
                        nodes.add(InlineNode.Strike(parseRange(src, i + 2, close)))
                        i = close + 2
                    } else {
                        buffer.append("~~")
                        i += 2
                    }
                }

                src[i] == '*' -> {
                    val close = findClosingSingleAsterisk(src, i + 1, end)
                    if (close != -1 && close > i + 1) {
                        flushBuffer()
                        nodes.add(InlineNode.Italic(parseRange(src, i + 1, close)))
                        i = close + 1
                    } else {
                        buffer.append('*')
                        i++
                    }
                }

                else -> {
                    buffer.append(src[i])
                    i++
                }
            }
        }

        flushBuffer()
        return nodes
    }

    private fun tryParseLink(src: String, start: Int, end: Int): Pair<InlineNode.Link, Int>? {
        val closeBracket = src.indexOf(']', start + 1)
        if (closeBracket == -1 || closeBracket + 1 >= end || src[closeBracket + 1] != '(') {
            return null
        }
        val closeParen = src.indexOf(')', closeBracket + 2)
        if (closeParen == -1 || closeParen >= end) return null

        val label = src.substring(start + 1, closeBracket)
        val url = src.substring(closeBracket + 2, closeParen)
        if (url.isBlank() || url.contains('\n')) return null
        return InlineNode.Link(text = label, url = url) to (closeParen + 1)
    }

    /** `[text]{.red .bg-yellow}` at `start`: (index of `]`, end exclusive, colors). */
    private fun tryParseColorSpan(src: String, start: Int, end: Int): Triple<Int, Int, Pair<NoteColor?, NoteColor?>>? {
        var depth = 1
        var j = start + 1
        while (j < end) {
            val c = src[j]
            if (c == '\\') { j += 2; continue }
            if (c == '[') depth++
            if (c == ']') { depth--; if (depth == 0) break }
            j++
        }
        if (j >= end || depth != 0 || j == start + 1 || j + 1 >= end || src[j + 1] != '{') return null
        val close = src.indexOf('}', j + 2)
        if (close == -1 || close >= end || close - j > 40) return null
        val inner = src.substring(j + 2, close)
        if (inner.contains('\n')) return null
        val colors = NoteColor.parseClasses(inner) ?: return null
        return Triple(j, close + 1, colors)
    }

    private fun findClosingMarker(src: String, marker: String, from: Int, end: Int): Int {
        var idx = from
        while (idx <= end - marker.length) {
            if (src[idx] == '`') {
                val closeCode = src.indexOf('`', idx + 1)
                if (closeCode in (idx + 1) until end) {
                    idx = closeCode + 1
                    continue
                }
            }
            if (src.startsWith(marker, idx)) {
                return idx
            }
            idx++
        }
        return -1
    }

    private fun findClosingSingleAsterisk(src: String, from: Int, end: Int): Int {
        var idx = from
        while (idx < end) {
            if (src[idx] == '`') {
                val closeCode = src.indexOf('`', idx + 1)
                if (closeCode in (idx + 1) until end) {
                    idx = closeCode + 1
                    continue
                }
            }
            if (src[idx] == '*') {
                // Skip '**' only if it opens bold rather than closing italic inside '**bold *italic***'
                if (idx + 1 < end && src[idx + 1] == '*') {
                    // Check if there's an odd number of asterisks (e.g., *italic*** inside bold)
                    if (idx + 2 < end && src[idx + 2] == '*') {
                        return idx
                    }
                    idx += 2
                    continue
                }
                return idx
            }
            idx++
        }
        return -1
    }
}
