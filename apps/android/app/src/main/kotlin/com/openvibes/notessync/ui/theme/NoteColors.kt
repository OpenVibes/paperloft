package com.openvibes.notessync.ui.theme

import androidx.compose.ui.graphics.Color
import com.openvibes.notessync.markdown.NoteColor

/** Text and background colors for `[text]{.red}`, `[text]{.bg-red}` and `==highlight==` (same as macOS). */
object NoteColors {
    private val text = mapOf(
        NoteColor.GRAY to (0xFF787774 to 0xFF9B9B9B), NoteColor.BROWN to (0xFF9F6B53 to 0xFFBA856F),
        NoteColor.ORANGE to (0xFFD9730D to 0xFFC77D48), NoteColor.YELLOW to (0xFFCB912F to 0xFFCA9849),
        NoteColor.GREEN to (0xFF448361 to 0xFF529E72), NoteColor.BLUE to (0xFF337EA9 to 0xFF5E87C9),
        NoteColor.PURPLE to (0xFF9065B0 to 0xFF9D68D3), NoteColor.PINK to (0xFFC14C8A to 0xFFD15796),
        NoteColor.RED to (0xFFD44C47 to 0xFFDF5452),
    )
    private val bg = mapOf(
        NoteColor.GRAY to (0xFFF1F1EF to 0xFF3A3A3A), NoteColor.BROWN to (0xFFF4EEEE to 0xFF4A3228),
        NoteColor.ORANGE to (0xFFFBECDD to 0xFF5C3B23), NoteColor.YELLOW to (0xFFFBF0C4 to 0xFF5E4A1F),
        NoteColor.GREEN to (0xFFEDF3EC to 0xFF243D30), NoteColor.BLUE to (0xFFE7F3F8 to 0xFF143A4E),
        NoteColor.PURPLE to (0xFFF3EDF8 to 0xFF3C2D49), NoteColor.PINK to (0xFFF9EEF3 to 0xFF4E2C3C),
        NoteColor.RED to (0xFFFDEBEC to 0xFF522E2A),
    )

    fun text(c: NoteColor, dark: Boolean): Color = text.getValue(c).let { Color(if (dark) it.second else it.first) }
    fun background(c: NoteColor, dark: Boolean): Color = bg.getValue(c).let { Color(if (dark) it.second else it.first) }
}
