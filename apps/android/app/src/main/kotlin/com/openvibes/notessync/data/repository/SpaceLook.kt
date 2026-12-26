package com.openvibes.notessync.data.repository

import android.content.Context
import android.icu.text.Collator
import android.icu.text.RuleBasedCollator
import com.openvibes.notessync.data.local.PageEntity

/** How the pages of a workspace are shown. */
data class SpaceLook(val mode: Mode = Mode.CARDS, val sort: Sort = Sort.INDEX) {
    enum class Mode { CARDS, LIST }
    enum class Sort(val label: String) { INDEX("My order"), EDITED("Last edited"), CREATED("Newest first"), TITLE("Title") }

    fun sorted(pages: List<PageEntity>): List<PageEntity> = when (sort) {
        Sort.INDEX -> pages.sortedWith(PageTreeHelper.PAGE_ORDER_COMPARATOR)
        Sort.EDITED -> pages.sortedByDescending { it.updatedAt }
        Sort.CREATED -> pages.sortedByDescending { it.createdAt }
        Sort.TITLE -> pages.sortedWith { a, b -> byTitle.compare(a.title.ifBlank { "Untitled" }, b.title.ifBlank { "Untitled" }) }
    }

    private companion object {
        /** "Paper 9" before "paper 10". */
        val byTitle: Collator = Collator.getInstance().also { (it as? RuleBasedCollator)?.numericCollation = true }
    }
}

/** Remembers the look of each workspace, on this phone only. */
class SpaceLooks(context: Context) {
    private val prefs = context.getSharedPreferences("paperloft_space_looks", Context.MODE_PRIVATE)

    fun of(workspaceId: String): SpaceLook {
        val (mode, sort) = prefs.getString(workspaceId, null)?.split(' ')?.takeIf { it.size == 2 } ?: return SpaceLook()
        return SpaceLook(
            SpaceLook.Mode.entries.find { it.name == mode } ?: SpaceLook.Mode.CARDS,
            SpaceLook.Sort.entries.find { it.name == sort } ?: SpaceLook.Sort.INDEX,
        )
    }

    fun set(workspaceId: String, look: SpaceLook) = prefs.edit().putString(workspaceId, "${look.mode} ${look.sort}").apply()

    fun clear() = prefs.edit().clear().apply()
}
