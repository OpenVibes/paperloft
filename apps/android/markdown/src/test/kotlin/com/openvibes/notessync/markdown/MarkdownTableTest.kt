package com.openvibes.notessync.markdown

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MarkdownTableTest {
    @Test fun parsesHeaderAlignAndRows() {
        val t = MarkdownTable.parse("| # | Name | Total |\n|---|:---|---:|\n| 1 | **Watchkeep** | 18 |\n| 2 | a \\| b | 17 |")!!
        assertEquals(listOf("#", "Name", "Total"), t.header)
        assertEquals(listOf(MarkdownTable.Align.NONE, MarkdownTable.Align.LEFT, MarkdownTable.Align.RIGHT), t.align)
        assertEquals(listOf(listOf("1", "**Watchkeep**", "18"), listOf("2", "a | b", "17")), t.rows)
    }

    @Test fun notATableWithoutDelimiterRow() {
        assertNull(MarkdownTable.parse("| just | pipes |\n| more | pipes |"))
        assertNull(MarkdownTable.parse("| one line |"))
    }

    @Test fun pipesInsideCodeDontSplit() {
        assertEquals(listOf(listOf("`a | b`")), MarkdownTable.parse("| cmd |\n| --- |\n| `a | b` |")!!.rows)
    }

    @Test fun shortRowsArePaddedAndLongRowsWidenTheTable() {
        val t = MarkdownTable.parse("| a | b |\n| --- | --- |\n| 1 |\n| 1 | 2 | 3 |")!!
        assertEquals(3, t.columnCount)
        assertEquals(listOf(listOf("1", "", ""), listOf("1", "2", "3")), t.rows)
    }

    /** Same expected text as the macOS and server tests: every client writes the same bytes. */
    @Test fun serializeIsAlignedAndRoundTrips() {
        val t = MarkdownTable.of(listOf("Name", "Score"), listOf(MarkdownTable.Align.NONE, MarkdownTable.Align.RIGHT),
            listOf(listOf("Voxdrop", "18"), listOf("a|b", "7")))
        val md = t.serialize()
        assertEquals("| Name    | Score |\n| ------- | ----: |\n| Voxdrop | 18    |\n| a\\|b    | 7     |", md)
        assertEquals(t, MarkdownTable.parse(md))
        assertEquals("line break", t.withCell(0, 1, "line\nbreak").rows[0][1])
    }

    @Test fun rowAndColumnEdits() {
        var t = MarkdownTable.blank(columns = 2, rows = 1).withRowInserted(0).withColumnInserted(1).withAlign(1, MarkdownTable.Align.CENTER)
        assertEquals(3, t.columnCount)
        assertEquals(2, t.rows.size)
        t = t.withColumnRemoved(0).withRowRemoved(0)
        assertEquals(listOf(MarkdownTable.Align.CENTER, MarkdownTable.Align.NONE), t.align)
        assertEquals(1, t.rows.size)
        assertEquals(1, MarkdownTable.blank(columns = 1).withColumnRemoved(0).columnCount)
    }

    @Test fun untouchedTableRoundTripsByteForByte() {
        val md = "|a|b|\n|-|-|\n|1|2|\n"
        assertEquals(md, MarkdownSerializer.serialize(MarkdownParser.parse(md)))
    }

    @Test fun slashTableTurnsWordsIntoFirstHeaderCell() {
        val p = MarkdownBlock.Paragraph(text = "Scores")
        val res = BlockEditorOperations.convertBlock(listOf(p), p.id, BlockTargetType.TABLE)
        val table = res.blocks.first() as MarkdownBlock.Table
        assertEquals("Scores", MarkdownTable.parse(table.rawMarkdown)!!.header.first())
        assertTrue(res.blocks.last() is MarkdownBlock.Paragraph)
    }

    // Checkbox cells: same cases and expected text as the macOS TableTests and CONTRACT §3.

    @Test fun checkboxCellsParse() {
        assertEquals(CellCheckbox(false, ""), CellCheckbox.parse("[ ]"))
        assertEquals(CellCheckbox(true, "Called"), CellCheckbox.parse("[x] Called"))
        assertEquals(CellCheckbox(true, "**done** "), CellCheckbox.parse("[X]   **done** "))
        assertNull(CellCheckbox.parse("[x](https://x.example)"))
        assertNull(CellCheckbox.parse("[ ]x"))
        assertNull(CellCheckbox.parse("[y] no"))
        assertNull(CellCheckbox.parse("Called [ ]"))
        assertEquals("[x]", CellCheckbox(true, "").text)
        assertEquals("[ ] a b", CellCheckbox(false, "a b").text)
    }

    @Test fun checkboxCellsToggleAndCanonicalText() {
        assertNull(MarkdownTable.parse("| [ ] | b |\n| --- | --- |\n| c | d |")!!.checkbox(-1, 0))
        val t = MarkdownTable.parse("| PG | Called |\n| --- | --- |\n| Rohan | [ ] |\n| Eshwar | [X] asked rate |\n| [ ] Head | x |")!!
            .withCheckboxToggled(0, 1)
            .withCheckboxToggled(1, 1)
            .withCheckboxToggled(0, 0)
            .withCheckbox(0, 0, true)
            .withCheckbox(2, 0, false)
            .withCheckbox(-1, 0, true)
        assertEquals(
            "| PG        | Called         |\n" +
                "| --------- | -------------- |\n" +
                "| [ ] Rohan | [x]            |\n" +
                "| Eshwar    | [ ] asked rate |\n" +
                "| Head      | x              |",
            t.serialize(),
        )
    }

    // Column widths and PDF links: same text as the macOS WidthsAndPDFTests and the server tests.

    private val sized = "| a   | b   |\n| --- | --- |\n| 1   | 2   |\n<!-- widths: 120 - -->"

    @Test fun widthsRoundTripAndBelongToTheTable() {
        val t = MarkdownTable.parse(sized)!!
        assertEquals(listOf(120, null), t.widths)
        assertEquals(listOf(listOf("1", "2")), t.rows)
        assertEquals(sized, t.serialize())
        assertEquals(sized.substringBeforeLast("\n"), MarkdownTable.withoutWidths(sized))
        val page = "Before\n\n$sized\n\nAfter\n"
        val blocks = MarkdownParser.parse(page)
        assertEquals(3, blocks.size)
        assertEquals(sized, (blocks[1] as MarkdownBlock.Table).rawMarkdown)
        assertEquals(page, MarkdownSerializer.serialize(blocks))
    }

    @Test fun widthsFollowTheirColumns() {
        var t = MarkdownTable.parse(sized)!!.withColumnInserted(0)
        assertEquals(listOf(null, 120, null), t.widths)
        t = t.withWidth(2, 5).withColumnRemoved(1)
        assertEquals(listOf(null, 40), t.widths)
        assertTrue("widths" !in t.withWidth(1, null).serialize())
    }

    @Test fun oddWidthLines() {
        assertNull(MarkdownTable.parseWidths("<!-- widths: -->"))
        assertNull(MarkdownTable.parseWidths("<!-- widths: 12px -->"))
        assertNull(MarkdownTable.parseWidths("<!-- note -->"))
        assertEquals(listOf(40, 2000), MarkdownTable.parseWidths("<!-- widths: 9 99999 -->"))
        assertEquals(listOf(90, null), MarkdownTable.parse("| a | b |\n|---|---|\n<!-- widths: 90 -->")!!.widths)
        assertEquals(listOf(90), MarkdownTable.parse("| a |\n|---|\n<!-- widths: 90 80 -->")!!.widths)
    }

    @Test fun pdfLinks() {
        val link = "[📄 Paper one.pdf](nsfile://4cd02d65-ee64-49f3-b7ac-b6947011466f)"
        assertEquals(PdfLink("Paper one.pdf", "4cd02d65-ee64-49f3-b7ac-b6947011466f"), PdfLink.parse(link))
        assertNull(PdfLink.parse("See $link"))
        assertNull(PdfLink.parse("[a](https://example.com/x.pdf)"))
        val page = "Intro\n\n$link\n\nMore\n"
        assertEquals(page, MarkdownSerializer.serialize(MarkdownParser.parse(page)))
    }
}
