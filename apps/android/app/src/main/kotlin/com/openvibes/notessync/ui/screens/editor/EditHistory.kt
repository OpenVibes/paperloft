package com.openvibes.notessync.ui.screens.editor

import androidx.compose.ui.text.TextRange
import com.openvibes.notessync.markdown.MarkdownBlock
import com.openvibes.notessync.markdown.MarkdownTable

/** One state of a page that undo can go back to, and where the caret was. */
data class EditSnapshot(
    val title: String,
    val blocks: List<MarkdownBlock>,
    val icon: String? = null,
    val cover: String? = null,
    val focusedBlockId: String? = null,
    val selection: TextRange? = null,
) {
    fun samePageAs(other: EditSnapshot) =
        title == other.title && icon == other.icon && cover == other.cover && blocks == other.blocks
}

/**
 * Undo and redo for one open page. Letters typed without a pause are one step; everything else (Enter, a
 * tick, a table row, a cover) is a step of its own.
 */
class EditHistory(private val limit: Int = 200, private val pauseMs: Long = 1500) {
    private val undoStack = ArrayDeque<EditSnapshot>()
    private val redoStack = ArrayDeque<EditSnapshot>()
    private var run: String? = null
    private var runAt = 0L

    var current: EditSnapshot? = null
        private set

    val canUndo: Boolean get() = undoStack.isNotEmpty()
    val canRedo: Boolean get() = redoStack.isNotEmpty()

    /** The page was opened, or changed by another device: older steps would overwrite that text. */
    fun reset(snapshot: EditSnapshot) {
        undoStack.clear()
        redoStack.clear()
        run = null
        current = snapshot
    }

    /** Remembers where the caret is, so undo puts it back there. */
    fun caret(blockId: String?, selection: TextRange?) {
        current = current?.copy(focusedBlockId = blockId, selection = selection)
    }

    /** Icon or cover set somewhere else: nothing to undo here. */
    fun adoptLooks(icon: String?, cover: String?) {
        current = current?.copy(icon = icon, cover = cover)
    }

    /** [typing] names what is being typed in; the same name again without a pause continues that step. */
    fun record(next: EditSnapshot, typing: String? = null, now: Long = System.currentTimeMillis()) {
        val before = current
        if (before == null || before.samePageAs(next)) {
            current = next
            return
        }
        val continues = typing != null && typing == run && now - runAt <= pauseMs && undoStack.isNotEmpty()
        if (!continues) {
            undoStack.addLast(before)
            if (undoStack.size > limit) undoStack.removeFirst()
        }
        redoStack.clear()
        run = typing
        runAt = now
        current = next
    }

    fun undo(): EditSnapshot? = step(undoStack, redoStack)

    fun redo(): EditSnapshot? = step(redoStack, undoStack)

    private fun step(from: ArrayDeque<EditSnapshot>, to: ArrayDeque<EditSnapshot>): EditSnapshot? {
        val target = from.removeLastOrNull() ?: return null
        current?.let(to::addLast)
        run = null
        current = target
        return target
    }

    companion object {
        /** The name of a typing run in a block; deleting after writing starts a new step. */
        fun typingIn(blockId: String, before: String, after: String): String =
            "text:$blockId:" + if (after.length >= before.length) "+" else "-"

        /** Typing in one table cell is a run too; anything else done to a table is not. */
        fun typingInTable(blockId: String, before: String, after: String): String? {
            val a = MarkdownTable.parse(before) ?: return null
            val b = MarkdownTable.parse(after) ?: return null
            if (a.columnCount != b.columnCount || a.rows.size != b.rows.size) return null
            var found: String? = null
            for (r in -1 until a.rows.size) for (c in 0 until a.columnCount) {
                if (a.cell(r, c) == b.cell(r, c)) continue
                if (found != null || a.checkbox(r, c)?.checked != b.checkbox(r, c)?.checked) return null
                found = "cell:$blockId:$r:$c"
            }
            return found
        }
    }
}
