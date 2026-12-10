package com.openvibes.notessync.markdown

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ColorFormattingTest {
    @Test
    fun parsesColorSpansAndHighlight() {
        assertEquals(
            listOf(InlineNode.Text("a "), InlineNode.Colored(listOf(InlineNode.Text("red")), NoteColor.RED, null)),
            InlineMarkdownParser.parse("a [red]{.red}"),
        )
        assertEquals(
            listOf(InlineNode.Colored(listOf(InlineNode.Text("x")), NoteColor.GREEN, NoteColor.YELLOW)),
            InlineMarkdownParser.parse("[x]{.green .bg-yellow}"),
        )
        assertEquals(
            listOf(InlineNode.Colored(listOf(InlineNode.Text("mark")), null, NoteColor.YELLOW)),
            InlineMarkdownParser.parse("==mark=="),
        )
        assertEquals(
            listOf(InlineNode.Colored(listOf(InlineNode.Bold(listOf(InlineNode.Text("b")))), NoteColor.RED, null)),
            InlineMarkdownParser.parse("[**b**]{.red}"),
        )
    }

    @Test
    fun plainTextStaysPlain() {
        for (s in listOf("[x]{.teal}", "[x]{red}", "a == b", "x === y ===")) {
            assertTrue(s, InlineMarkdownParser.parse(s).all { it is InlineNode.Text })
        }
        assertEquals("[l](https://e.com)", (InlineMarkdownParser.parse("[l](https://e.com)")[0] as InlineNode.Link).let { "[${it.text}](${it.url})" })
    }

    @Test
    fun setColorWrapsChangesAndRemoves() {
        var e = InlineFormatting.setColor("say hello now", 4, 9, NoteColor.RED, background = false)
        assertEquals("say [hello]{.red} now", e.text)
        assertEquals(5, e.selStart); assertEquals(10, e.selEnd)
        e = InlineFormatting.setColor(e.text, e.selStart, e.selEnd, NoteColor.YELLOW, background = true)
        assertEquals("say [hello]{.red .bg-yellow} now", e.text)
        e = InlineFormatting.setColor(e.text, e.selStart, e.selEnd, null, background = false)
        assertEquals("say [hello]{.bg-yellow} now", e.text)
        e = InlineFormatting.setColor(e.text, 6, 6, null, background = true)
        assertEquals("say hello now", e.text)
    }

    @Test
    fun highlightToggle() {
        var e = InlineFormatting.toggleHighlight("key point here", 0, 9)
        assertEquals("==key point== here", e.text)
        e = InlineFormatting.toggleHighlight(e.text, 4, 4)
        assertEquals("key point here", e.text)
        e = InlineFormatting.setColor("==a==", 2, 3, NoteColor.PINK, background = true)
        assertEquals("[a]{.bg-pink}", e.text)
    }
}
