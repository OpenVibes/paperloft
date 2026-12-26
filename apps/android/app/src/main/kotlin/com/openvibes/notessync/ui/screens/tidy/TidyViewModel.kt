package com.openvibes.notessync.ui.screens.tidy

import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import com.openvibes.notessync.AppContainer
import com.openvibes.notessync.data.remote.TidyGroup
import com.openvibes.notessync.data.remote.TidyMove
import com.openvibes.notessync.data.remote.isMissingEndpoint
import com.openvibes.notessync.data.remote.tidyMove
import com.openvibes.notessync.data.remote.tidySuggestions
import com.openvibes.notessync.data.remote.tidyUndo
import com.openvibes.notessync.ui.components.pagesCounted
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

data class TidyUiState(
    /** Null while the server looks. */
    val groups: List<TidyGroup>? = null,
    val problem: String? = null,
    val moving: Boolean = false,
    /** Names there are already, to choose from. */
    val names: List<String> = emptyList(),
)

/** Moves pages an agent wrote out of Personal. The server does it, all of them or none, then this phone fetches it. */
class TidyViewModel(private val container: AppContainer) : ViewModel() {
    private val _uiState = MutableStateFlow(TidyUiState())
    val uiState: StateFlow<TidyUiState> = _uiState.asStateFlow()

    init { load() }

    fun load() {
        viewModelScope.launch { guarded { container.syncEngine.syncNow(); refresh() } }
    }

    private suspend fun refresh() {
        val names = container.workspaceRepository.observeActive().first().map { it.name }.distinct().sorted()
        val groups = container.apiClient.tidySuggestions()
        _uiState.update { it.copy(groups = groups, problem = null, names = names) }
    }

    fun move(pageIds: List<String>, name: String, onMoved: (message: String, undo: suspend () -> String?) -> Unit) {
        if (_uiState.value.moving) return
        _uiState.update { it.copy(moving = true) }
        viewModelScope.launch {
            guarded {
                val key = name.trim()
                val there = container.workspaceRepository.observeActive().first()
                    .sortedByDescending { it.isCollection }.firstOrNull { it.name.trim().equals(key, ignoreCase = true) }
                val done = container.apiClient.tidyMove(pageIds, there?.id, key.takeIf { there == null })
                onMoved("${pagesCounted(done.moved.size)} moved to ${done.workspace.name}") {
                    takeBack(done)
                }
                container.syncEngine.syncNow()
                refresh()
            }
            _uiState.update { it.copy(moving = false) }
        }
    }

    /** Says how it went. */
    private suspend fun takeBack(done: TidyMove): String? = try {
        val answer = container.apiClient.tidyUndo(done)
        container.syncEngine.syncNow()
        guarded { refresh() }
        "${pagesCounted(answer.returned)} back in Personal" +
            if (answer.left > 0) ". ${pagesCounted(answer.left)} had been moved since and stayed" else ""
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        e.message
    }

    private suspend fun guarded(work: suspend () -> Unit) {
        try {
            work()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (e.isMissingEndpoint) container.serverAge.noteMissingEndpoint()
            _uiState.update { it.copy(problem = e.message ?: "The server didn't answer.") }
        }
    }

    class Factory(private val container: AppContainer) : ViewModelProvider.Factory {
        @Suppress("UNCHECKED_CAST")
        override fun <T : ViewModel> create(modelClass: Class<T>): T = TidyViewModel(container) as T
    }
}
