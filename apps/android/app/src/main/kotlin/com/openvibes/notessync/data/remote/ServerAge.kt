package com.openvibes.notessync.data.remote

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * Whether the server is from before 0.9.0, so that what came with it is hidden instead of failing.
 * Not known counts as new: the first missing address tells.
 */
class ServerAge(private val health: suspend () -> HealthResponse) {
    private val _isOld = MutableStateFlow(false)
    val isOld: StateFlow<Boolean> = _isOld.asStateFlow()

    fun note(answer: HealthResponse) { _isOld.value = !knowsCollections(answer.version) }

    fun noteMissingEndpoint() { _isOld.value = true }

    suspend fun ask() {
        try {
            note(health())
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            // Offline: whatever it was before.
        }
    }

    companion object {
        fun knowsCollections(version: String): Boolean {
            val n = version.split('.').mapNotNull { it.toIntOrNull() }
            return n.size < 2 || n[0] > 0 || n[1] >= 9
        }
    }
}
