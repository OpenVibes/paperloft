package com.openvibes.notessync.ui.screens.home

import com.openvibes.notessync.ui.components.CoverPreset
import com.openvibes.notessync.ui.components.plainLine
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate
import java.time.ZoneOffset

class HomeScreenTest {
    private fun group(at: String) = dayGroup(at, LocalDate.of(2026, 12, 26), ZoneOffset.UTC)

    @Test
    fun recentPagesAreGroupedByDay() {
        assertEquals("Today", group("2026-12-26T00:01:00.000Z"))
        assertEquals("Yesterday", group("2026-12-25T23:59:00.000Z"))
        assertEquals("Last 7 days", group("2026-12-20T10:00:00.000Z"))
        assertEquals("Last 30 days", group("2026-12-19T10:00:00.000Z"))
        assertEquals("Earlier", group("2026-10-01T10:00:00.000Z"))
    }

    @Test
    fun aNewCoverIsAlwaysAGeometricPicture() {
        val names = List(300) { CoverPreset.random() }
        assertTrue(names.all { it.artwork?.section == CoverPreset.Section.GEOMETRIC })
        assertEquals(6, names.toSet().size)
    }

    @Test
    fun snippetsLoseTheirMarkdownSigns() {
        assertEquals("Moodboard Three <mark>logo</mark> ideas", plainLine("- [x] Moodboard - [ ] Three <mark>logo</mark> ideas"))
        assertEquals("Client Paid Kite 2-3 Dec", plainLine("| Client | Paid | | --- | :---: | | Kite | 2-3 Dec |"))
        assertEquals("Lines hand-drawn, #1", plainLine("## Lines *hand-drawn*, #1"))
    }
}
