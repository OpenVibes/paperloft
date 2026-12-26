package com.openvibes.notessync.ui.screens.settings

import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import com.openvibes.notessync.AppContainer
import com.openvibes.notessync.data.local.SessionState
import com.openvibes.notessync.data.local.SessionStore
import com.openvibes.notessync.data.remote.ApiException
import com.openvibes.notessync.data.remote.ApiTokenDto
import com.openvibes.notessync.data.remote.HealthResponse
import com.openvibes.notessync.data.remote.setTokenApp
import com.openvibes.notessync.data.sync.SyncStatus
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

data class SettingsUiState(
    val serverUrlDraft: String = "",
    val savedServerUrl: String = "",
    val username: String = "",
    val deviceId: String = "",
    val lastSyncAt: String? = null,
    val syncStatus: SyncStatus = SyncStatus.Synced(null),
    val healthResult: HealthResponse? = null,
    val healthError: String? = null,
    /** Offered with [healthError] when the server answers there without https. */
    val healthHttpUrl: String? = null,
    val isTestingHealth: Boolean = false,
    val tokens: List<ApiTokenDto> = emptyList(),
    val tokensLoading: Boolean = false,
    val tokensOfflineMessage: String? = null,
    val newlyCreatedSecretToken: String? = null,
    val isCreatingToken: Boolean = false,
    /** Why the app of a key could not be changed. */
    val tokenProblem: String? = null,
    /** Hides what came with server 0.9.0. */
    val serverIsOld: Boolean = false,
    /** Apps there are already, to choose from when saying what a key is for. */
    val knownApps: List<String> = emptyList(),
    val isLoggingOut: Boolean = false,
    // Note-taking taste (CONTRACT §4): read by the in-app AI and every MCP client before writing.
    val tasteDraft: String = "",
    val tasteSaved: String = "",
    val tasteLoaded: Boolean = false,
    val tasteSaving: Boolean = false,
    val tasteMessage: String? = null,
)

const val MAX_TASTE_CHARS = 20_000

val TASTE_STARTER = """
## How I structure notes
- 

## Formatting I like
- 

## Tone and wording
- 

## How I think
- 
""".trimIndent()

class SettingsViewModel(
    private val container: AppContainer,
) : ViewModel() {

    private val _uiState = MutableStateFlow(SettingsUiState())
    val uiState: StateFlow<SettingsUiState> = _uiState.asStateFlow()

    private var initializedUrl = false

    init {
        viewModelScope.launch {
            combine(
                container.sessionStore.stateFlow,
                container.syncEngine.status,
            ) { session, sync ->
                session to sync
            }.collect { (session, sync) ->
                _uiState.update { current ->
                    val draft = if (!initializedUrl) {
                        initializedUrl = true
                        session.serverUrl
                    } else {
                        current.serverUrlDraft
                    }
                    current.copy(
                        serverUrlDraft = draft,
                        savedServerUrl = session.serverUrl,
                        username = session.username.orEmpty(),
                        deviceId = session.deviceId,
                        lastSyncAt = session.lastSyncAt,
                        syncStatus = sync,
                    )
                }
            }
        }
        viewModelScope.launch { container.serverAge.isOld.collect { old -> _uiState.update { it.copy(serverIsOld = old) } } }
        loadTokens()
        loadTaste()
    }

    fun loadTaste() {
        viewModelScope.launch {
            _uiState.update { it.copy(tasteMessage = null) }
            try {
                val t = container.apiClient.getNoteTaste().taste.removeSuffix("\n")
                _uiState.update { it.copy(tasteDraft = t, tasteSaved = t, tasteLoaded = true) }
            } catch (e: Exception) {
                if (e is kotlinx.coroutines.CancellationException) throw e
                _uiState.update { it.copy(tasteMessage = tasteError(e, "load")) }
            }
        }
    }

    fun onTasteDraftChange(value: String) = _uiState.update { it.copy(tasteDraft = value, tasteMessage = null) }

    fun revertTaste() = _uiState.update { it.copy(tasteDraft = it.tasteSaved, tasteMessage = null) }

    fun saveTaste() {
        val draft = _uiState.value.tasteDraft
        if (draft.length > MAX_TASTE_CHARS) return
        viewModelScope.launch {
            _uiState.update { it.copy(tasteSaving = true, tasteMessage = null) }
            try {
                val t = container.apiClient.setNoteTaste(draft).taste.removeSuffix("\n")
                _uiState.update { it.copy(tasteSaving = false, tasteSaved = t, tasteDraft = t, tasteMessage = "Saved") }
            } catch (e: Exception) {
                if (e is kotlinx.coroutines.CancellationException) throw e
                _uiState.update { it.copy(tasteSaving = false, tasteMessage = tasteError(e, "save")) }
            }
        }
    }

    private fun tasteError(e: Exception, verb: String): String = when (e) {
        is ApiException.NetworkError -> "Could not $verb: your server is not reachable."
        is ApiException.Unauthorized -> "Could not $verb: sign in again."
        else -> "Could not $verb: ${e.message ?: "unknown error"}"
    }

    fun onServerUrlDraftChange(value: String) {
        _uiState.update { it.copy(serverUrlDraft = value, healthResult = null, healthError = null, healthHttpUrl = null) }
    }

    fun useHttp() {
        onServerUrlDraftChange(_uiState.value.healthHttpUrl ?: return)
        saveAndTestServerUrl()
    }

    fun saveAndTestServerUrl() {
        val normalized = SessionStore.normalizeServerUrl(_uiState.value.serverUrlDraft)
        _uiState.update { it.copy(serverUrlDraft = normalized, isTestingHealth = true, healthError = null, healthHttpUrl = null) }
        viewModelScope.launch {
            container.sessionStore.setServerUrl(normalized)
            try {
                val health = container.apiClient.health(normalized)
                container.serverAge.note(health)
                _uiState.update { it.copy(isTestingHealth = false, healthResult = health, healthError = null) }
                loadTokens()
            } catch (e: Exception) {
                _uiState.update {
                    it.copy(
                        isTestingHealth = false,
                        healthResult = null,
                        healthError = e.message ?: "Unable to reach server",
                        healthHttpUrl = (e as? ApiException.ServerUsesHttp)?.httpUrl,
                    )
                }
            }
        }
    }

    fun syncNow() {
        container.syncCoordinator.triggerSyncNow()
    }

    fun loadTokens() {
        viewModelScope.launch {
            _uiState.update { it.copy(tokensLoading = true, tokensOfflineMessage = null) }
            try {
                val resp = container.apiClient.listTokens()
                val apps = container.workspaceRepository.observeActive().first().mapNotNull { it.appName }
                _uiState.update {
                    it.copy(tokensLoading = false, tokens = resp.tokens, tokensOfflineMessage = null,
                        knownApps = (apps + resp.tokens.mapNotNull { t -> t.appName }).distinct().sorted())
                }
            } catch (_: ApiException.NetworkError) {
                _uiState.update {
                    it.copy(
                        tokensLoading = false,
                        tokensOfflineMessage = "Connect to the server to manage API tokens.",
                    )
                }
            } catch (e: Exception) {
                _uiState.update {
                    it.copy(
                        tokensLoading = false,
                        tokensOfflineMessage = e.message ?: "Unable to load tokens",
                    )
                }
            }
        }
    }

    /** Which app a key is for; empty for none. */
    fun setTokenApp(tokenId: String, app: String) {
        viewModelScope.launch {
            try {
                val changed = container.apiClient.setTokenApp(tokenId, app.trim())
                _uiState.update { state -> state.copy(tokenProblem = null, tokens = state.tokens.map { if (it.id == tokenId) changed else it }) }
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
                // 405: the address is there, but this server can't change a key. 404 is a key that is gone.
                if (e is ApiException.HttpError && e.httpCode == 405) container.serverAge.noteMissingEndpoint()
                else _uiState.update { it.copy(tokenProblem = e.message ?: "Could not change the key") }
            }
        }
    }

    fun createToken(name: String, app: String = "") {
        val trimmed = name.trim()
        if (trimmed.isEmpty()) return
        viewModelScope.launch {
            _uiState.update { it.copy(isCreatingToken = true, tokensOfflineMessage = null) }
            try {
                val created = container.apiClient.createToken(trimmed, app.trim().ifEmpty { null })
                _uiState.update {
                    it.copy(
                        isCreatingToken = false,
                        newlyCreatedSecretToken = created.token,
                    )
                }
                loadTokens()
            } catch (_: ApiException.NetworkError) {
                _uiState.update {
                    it.copy(
                        isCreatingToken = false,
                        tokensOfflineMessage = "Offline: cannot create API token right now.",
                    )
                }
            } catch (e: Exception) {
                _uiState.update {
                    it.copy(
                        isCreatingToken = false,
                        tokensOfflineMessage = e.message ?: "Failed to create token",
                    )
                }
            }
        }
    }

    fun revokeToken(tokenId: String) {
        viewModelScope.launch {
            try {
                container.apiClient.deleteToken(tokenId)
                _uiState.update { state ->
                    state.copy(tokens = state.tokens.filterNot { it.id == tokenId })
                }
            } catch (e: Exception) {
                _uiState.update {
                    it.copy(tokensOfflineMessage = e.message ?: "Unable to revoke token")
                }
            }
        }
    }

    fun mcpCommandSnippet(): String {
        val server = _uiState.value.savedServerUrl.ifBlank { SessionState.DEFAULT_SERVER_PLACEHOLDER }
        val token = _uiState.value.newlyCreatedSecretToken ?: "<token>"
        return "claude mcp add --transport http notessync $server/mcp --header \"Authorization: Bearer $token\""
    }

    fun logout(onLoggedOut: () -> Unit) {
        if (_uiState.value.isLoggingOut) return
        _uiState.update { it.copy(isLoggingOut = true) }
        viewModelScope.launch {
            container.apiClient.logout()
            container.forgetAccount()
            _uiState.update { it.copy(isLoggingOut = false, newlyCreatedSecretToken = null) }
            onLoggedOut()
        }
    }

    class Factory(private val container: AppContainer) : ViewModelProvider.Factory {
        @Suppress("UNCHECKED_CAST")
        override fun <T : ViewModel> create(modelClass: Class<T>): T = SettingsViewModel(container) as T
    }
}
