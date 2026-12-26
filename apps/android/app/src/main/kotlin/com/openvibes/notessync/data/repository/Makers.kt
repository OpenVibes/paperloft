package com.openvibes.notessync.data.repository

import com.openvibes.notessync.data.local.PageEntity
import com.openvibes.notessync.data.remote.ApiClient
import com.openvibes.notessync.data.remote.MadeBy
import com.openvibes.notessync.data.remote.ServerAge
import com.openvibes.notessync.data.remote.isMissingEndpoint
import com.openvibes.notessync.data.remote.pagesMadeBy
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update

/** Who made the pages of the workspaces looked at so far. Not kept: offline it is simply missing. */
class Makers(private val api: ApiClient, private val serverAge: ServerAge) {
    private val _known = MutableStateFlow<Map<String, MadeBy>>(emptyMap())
    val known: StateFlow<Map<String, MadeBy>> = _known.asStateFlow()

    /** Asks, when the top [pages] of the workspace have one it doesn't know. */
    suspend fun learn(workspaceId: String, pages: List<PageEntity>) {
        if (serverAge.isOld.value || pages.none { it.baseRev > 0 && it.id !in _known.value }) return
        try {
            val answer = api.pagesMadeBy(workspaceId)
            _known.update { it + answer }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (e.isMissingEndpoint) serverAge.noteMissingEndpoint()
        }
    }

    fun clear() { _known.value = emptyMap() }

    companion object {
        fun name(page: PageEntity, known: Map<String, MadeBy>): String? =
            known[page.id]?.name ?: if (page.baseRev == 0) "You" else null
    }
}
