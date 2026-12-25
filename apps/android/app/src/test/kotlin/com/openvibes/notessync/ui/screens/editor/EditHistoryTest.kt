package com.openvibes.notessync.ui.screens.editor

import androidx.compose.ui.text.TextRange
import com.openvibes.notessync.markdown.MarkdownBlock
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class EditHistoryTest {
    private fun page(text: String, cover: String? = null) =
        EditSnapshot("Title", listOf(MarkdownBlock.Paragraph(id = "p", text = text)), cover = cover)

    private fun EditSnapshot?.text() = (this!!.blocks.single() as MarkdownBlock.Paragraph).text

    @Test
    fun typingWithoutAPauseIsOneStep() {
        val h = EditHistory()
        h.reset(page(""))
        h.record(page("H"), "text:p:+", now = 1000)
        h.record(page("Hi"), "text:p:+", now = 1200)
        h.record(page("Hi there"), "text:p:+", now = 5000)
        assertEquals("Hi", h.undo().text())
        assertEquals("", h.undo().text())
        assertNull(h.undo())
        assertEquals("Hi", h.redo().text())
        assertEquals("Hi there", h.redo().text())
        assertFalse(h.canRedo)
    }

    @Test
    fun aNewEditDropsRedoAndOtherEditsAreTheirOwnStep() {
        val h = EditHistory()
        h.reset(page("a"))
        h.record(page("a", cover = "preset:tiles"), now = 1000)
        h.record(page("b", cover = "preset:tiles"), now = 1001)
        assertEquals("a", h.undo().text())
        assertEquals("preset:tiles", h.current!!.cover)
        h.record(page("c", cover = "preset:tiles"), "text:p:+", now = 1002)
        assertFalse(h.canRedo)
        h.undo()
        assertNull(h.undo()!!.cover)
    }

    @Test
    fun undoPutsTheCaretBackAndNothingChangedIsNoStep() {
        val h = EditHistory()
        h.reset(page("one"))
        h.caret("p", TextRange(2))
        h.record(page("one"), now = 1)
        assertFalse(h.canUndo)
        h.caret("p", TextRange(3))
        h.record(page("one!"), now = 2)
        assertEquals(TextRange(3), h.undo()!!.selection)
    }

    @Test
    fun aChangeFromAnotherDeviceClearsTheSteps() {
        val h = EditHistory()
        h.reset(page("a"))
        h.record(page("b"))
        assertTrue(h.canUndo)
        h.reset(page("from the Mac"))
        assertFalse(h.canUndo)
        assertFalse(h.canRedo)
    }

    @Test
    fun onlyTypingInOneCellIsARun() {
        val t = "| A | B |\n| --- | --- |\n| one | [ ] two |"
        assertNotNull(EditHistory.typingInTable("t", t, t.replace("one", "ones")))
        assertNull(EditHistory.typingInTable("t", t, t.replace("[ ]", "[x]")))
        assertNull(EditHistory.typingInTable("t", t, "$t\n| x | y |"))
        assertNull(EditHistory.typingInTable("t", t, t.replace("one", "1").replace("two", "2")))
    }
}
