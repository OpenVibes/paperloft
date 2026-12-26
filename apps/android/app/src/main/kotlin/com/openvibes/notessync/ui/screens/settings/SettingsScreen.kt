package com.openvibes.notessync.ui.screens.settings

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.Logout
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.EditNote
import androidx.compose.material.icons.outlined.Key
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.openvibes.notessync.data.remote.ApiTokenDto
import com.openvibes.notessync.data.sync.SyncStatus
import com.openvibes.notessync.util.TimeUtil

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(
    viewModel: SettingsViewModel,
    onNavigateBack: () -> Unit,
    onLoggedOut: () -> Unit,
    onTidyUp: () -> Unit,
) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    val clipboard = LocalClipboardManager.current

    var showCreateTokenDialog by remember { mutableStateOf(false) }
    var changing by remember { mutableStateOf<ApiTokenDto?>(null) }
    var showLogoutDialog by remember { mutableStateOf(false) }
    var copiedFeedback by remember { mutableStateOf<String?>(null) }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Settings") },
                navigationIcon = {
                    IconButton(onClick = onNavigateBack) {
                        Icon(Icons.AutoMirrored.Outlined.ArrowBack, contentDescription = "Back")
                    }
                },
            )
        },
    ) { padding ->
        LazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding),
            contentPadding = PaddingValues(horizontal = 16.dp, vertical = 14.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            // Server URL & Health
            item(key = "settings-server") {
                SettingsCard {
                    Column(
                        modifier = Modifier.padding(16.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Text("Server", style = MaterialTheme.typography.titleMedium)
                        OutlinedTextField(
                            value = state.serverUrlDraft,
                            onValueChange = viewModel::onServerUrlDraftChange,
                            label = { Text("Server URL") },
                            placeholder = { Text("http://your-server:8800") },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth(),
                        )
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Button(
                                onClick = viewModel::saveAndTestServerUrl,
                                enabled = !state.isTestingHealth,
                            ) {
                                if (state.isTestingHealth) {
                                    CircularProgressIndicator(
                                        modifier = Modifier.size(16.dp),
                                        strokeWidth = 2.dp,
                                        color = MaterialTheme.colorScheme.onPrimary,
                                    )
                                } else {
                                    Text("Save & Test")
                                }
                            }
                            state.healthResult?.let { h ->
                                Text(
                                    text = "Connected" + if (!h.db) ", but its database is down" else if (!h.ollama) ", without AI" else "",
                                    style = MaterialTheme.typography.labelMedium,
                                    color = MaterialTheme.colorScheme.primary,
                                )
                            }
                        }
                        state.healthError?.let { err ->
                            Text(
                                text = err,
                                style = MaterialTheme.typography.labelMedium,
                                color = MaterialTheme.colorScheme.error,
                            )
                        }
                        state.healthHttpUrl?.let { url ->
                            OutlinedButton(onClick = viewModel::useHttp) { Text("Use $url") }
                        }
                    }
                }
            }

            // Sync
            item(key = "settings-sync") {
                SettingsCard {
                    Column(
                        modifier = Modifier.padding(16.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text("Sync", style = MaterialTheme.typography.titleMedium)
                            OutlinedButton(
                                onClick = viewModel::syncNow,
                                enabled = state.syncStatus !is SyncStatus.Syncing,
                            ) {
                                Icon(Icons.Outlined.Sync, contentDescription = null, modifier = Modifier.size(16.dp))
                                Spacer(Modifier.width(6.dp))
                                Text("Sync now")
                            }
                        }

                        val statusText = when (val s = state.syncStatus) {
                            is SyncStatus.Synced -> "Synced"
                            is SyncStatus.Syncing -> "Syncing…"
                            is SyncStatus.Offline -> "Offline"
                            is SyncStatus.Error -> "Error: ${s.message}"
                        }
                        Text("Status: $statusText", style = MaterialTheme.typography.bodyMedium)
                        Text(
                            text = "Last sync: ${state.lastSyncAt?.let { TimeUtil.formatRelativeTime(it) } ?: "Never"}",
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        Text(
                            text = "Pending changes: ${state.syncStatus.pendingCount} · Conflicts: ${state.syncStatus.conflictCount}",
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
            }

            item(key = "settings-note-taste") {
                SettingsCard {
                    Column(
                        modifier = Modifier.padding(16.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Icon(Icons.Outlined.EditNote, contentDescription = null)
                            Text("Note-taking taste", style = MaterialTheme.typography.titleMedium)
                        }
                        Text(
                            "Describe how you take notes: how you structure them, the formatting you like, your tone and wording, and how you think things through. The AI in this app and any LLM connected through MCP read this before writing in your notes.",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        if (!state.tasteLoaded) {
                            val msg = state.tasteMessage
                            if (msg == null) {
                                CircularProgressIndicator(modifier = Modifier.size(20.dp), strokeWidth = 2.dp)
                            } else {
                                Text(msg, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
                                TextButton(onClick = viewModel::loadTaste) { Text("Try again") }
                            }
                        } else {
                            OutlinedTextField(
                                value = state.tasteDraft,
                                onValueChange = viewModel::onTasteDraftChange,
                                placeholder = {
                                    Text("e.g. Short bullet points, one idea per line. A summary callout at the top. Dates as 6 Dec. No emojis.")
                                },
                                textStyle = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
                                minLines = 6,
                                maxLines = 16,
                                isError = state.tasteDraft.length > MAX_TASTE_CHARS,
                                supportingText = {
                                    Text("${state.tasteDraft.length} / $MAX_TASTE_CHARS" + (state.tasteMessage?.let { "  ·  $it" } ?: ""))
                                },
                                modifier = Modifier.fillMaxWidth(),
                            )
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                if (state.tasteDraft.isEmpty()) {
                                    TextButton(onClick = { viewModel.onTasteDraftChange(TASTE_STARTER) }) { Text("Use template") }
                                    Spacer(Modifier.weight(1f))
                                }
                                TextButton(
                                    onClick = viewModel::revertTaste,
                                    enabled = state.tasteDraft != state.tasteSaved && !state.tasteSaving,
                                ) { Text("Revert") }
                                Button(
                                    onClick = viewModel::saveTaste,
                                    enabled = state.tasteDraft != state.tasteSaved && !state.tasteSaving &&
                                        state.tasteDraft.length <= MAX_TASTE_CHARS,
                                ) { Text(if (state.tasteSaving) "Saving…" else "Save") }
                            }
                        }
                    }
                }
            }

            // AI access / Personal API tokens & MCP snippet
            item(key = "settings-ai-access") {
                SettingsCard {
                    Column(
                        modifier = Modifier.padding(16.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Icon(Icons.Outlined.Key, contentDescription = null)
                                Text("AI access (MCP tokens)", style = MaterialTheme.typography.titleMedium)
                            }
                            Row {
                                IconButton(onClick = viewModel::loadTokens) {
                                    Icon(Icons.Outlined.Refresh, contentDescription = "Refresh tokens")
                                }
                                IconButton(
                                    onClick = { showCreateTokenDialog = true },
                                    enabled = !state.isCreatingToken,
                                ) {
                                    Icon(Icons.Outlined.Add, contentDescription = "Create API token")
                                }
                            }
                        }

                        state.newlyCreatedSecretToken?.let { secret ->
                            Surface(
                                color = MaterialTheme.colorScheme.primaryContainer,
                                shape = RoundedCornerShape(8.dp),
                                modifier = Modifier.fillMaxWidth(),
                            ) {
                                Column(
                                    modifier = Modifier.padding(12.dp),
                                    verticalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    Text(
                                        "New token (shown only once):",
                                        style = MaterialTheme.typography.labelMedium,
                                        fontWeight = FontWeight.SemiBold,
                                        color = MaterialTheme.colorScheme.onPrimaryContainer,
                                    )
                                    Row(verticalAlignment = Alignment.CenterVertically) {
                                        Text(
                                            text = secret,
                                            style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
                                            color = MaterialTheme.colorScheme.onPrimaryContainer,
                                            modifier = Modifier.weight(1f),
                                        )
                                        IconButton(
                                            onClick = {
                                                clipboard.setText(AnnotatedString(secret))
                                                copiedFeedback = "Token copied"
                                            }
                                        ) {
                                            Icon(Icons.Outlined.ContentCopy, contentDescription = "Copy token")
                                        }
                                    }
                                }
                            }
                        }

                        val snippet = viewModel.mcpCommandSnippet()
                        Text(
                            "Claude Code MCP setup snippet:",
                            style = MaterialTheme.typography.labelMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        Surface(
                            color = MaterialTheme.colorScheme.surfaceVariant,
                            shape = RoundedCornerShape(8.dp),
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Row(
                                modifier = Modifier.padding(10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Text(
                                    text = snippet,
                                    style = MaterialTheme.typography.labelMedium.copy(fontFamily = FontFamily.Monospace),
                                    modifier = Modifier.weight(1f),
                                )
                                IconButton(
                                    onClick = {
                                        clipboard.setText(AnnotatedString(snippet))
                                        copiedFeedback = "MCP snippet copied"
                                    }
                                ) {
                                    Icon(Icons.Outlined.ContentCopy, contentDescription = "Copy MCP command")
                                }
                            }
                        }

                        copiedFeedback?.let { msg ->
                            Text(
                                text = msg,
                                style = MaterialTheme.typography.labelMedium,
                                color = MaterialTheme.colorScheme.primary,
                            )
                        }

                        if (state.tokensLoading) {
                            CircularProgressIndicator(modifier = Modifier.size(20.dp), strokeWidth = 2.dp)
                        } else if (state.tokensOfflineMessage != null) {
                            Text(
                                text = state.tokensOfflineMessage.orEmpty(),
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        } else if (state.tokens.isEmpty()) {
                            Text(
                                text = "No personal API tokens yet. Tap + to create one.",
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        } else {
                            HorizontalDivider()
                            state.tokenProblem?.let {
                                Text(it, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.error)
                            }
                            for (tok in state.tokens) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(tok.name, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium)
                                        Text(
                                            text = buildString {
                                                tok.appName?.let { append("For $it · ") }
                                                append("Created ${TimeUtil.formatRelativeTime(tok.createdAt)}")
                                                tok.lastUsedAt?.let {
                                                    append(" · Used ${TimeUtil.formatRelativeTime(it)}")
                                                }
                                            },
                                            style = MaterialTheme.typography.labelMedium,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                                        )
                                        if (!state.serverIsOld) {
                                            TextButton({ changing = tok }, Modifier.defaultMinSize(minWidth = 1.dp), contentPadding = PaddingValues(0.dp)) {
                                                Text(if (tok.appName == null) "Set app" else "Change app")
                                            }
                                        }
                                    }
                                    IconButton(onClick = { viewModel.revokeToken(tok.id) }) {
                                        Icon(
                                            Icons.Outlined.DeleteOutline,
                                            contentDescription = "Revoke token",
                                            tint = MaterialTheme.colorScheme.error,
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }

            if (!state.serverIsOld) {
                item(key = "settings-tidy") {
                    SettingsCard {
                        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            Text("Tidy up", style = MaterialTheme.typography.titleMedium)
                            Text(
                                "Pages agents wrote into Personal can move to their collections. You choose which.",
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                            OutlinedButton(onClick = onTidyUp) { Text("Look through them") }
                        }
                    }
                }
            }

            // Account & Logout
            item(key = "settings-account") {
                SettingsCard {
                    Column(
                        modifier = Modifier.padding(16.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text("Account", style = MaterialTheme.typography.titleMedium)
                        Text(
                            text = "Signed in as @${state.username}",
                            style = MaterialTheme.typography.bodyMedium,
                        )
                        Text(
                            text = "Device ID: ${state.deviceId}",
                            style = MaterialTheme.typography.labelMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        Spacer(Modifier.height(4.dp))
                        Button(
                            onClick = { showLogoutDialog = true },
                            enabled = !state.isLoggingOut,
                            colors = ButtonDefaults.buttonColors(
                                containerColor = MaterialTheme.colorScheme.error.copy(alpha = 0.1f),
                                contentColor = MaterialTheme.colorScheme.error,
                            ),
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Icon(Icons.AutoMirrored.Outlined.Logout, contentDescription = null, modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(8.dp))
                            Text("Log out & wipe local data")
                        }
                    }
                }
            }

            item { Spacer(Modifier.height(24.dp)) }
        }
    }

    if (showCreateTokenDialog) {
        NewKeyDialog(state.knownApps, state.serverIsOld, viewModel::createToken) { showCreateTokenDialog = false }
    }
    changing?.let { token -> KeyAppDialog(token, state.knownApps, { viewModel.setTokenApp(token.id, it) }) { changing = null } }

    if (showLogoutDialog) {
        AlertDialog(
            onDismissRequest = { showLogoutDialog = false },
            title = { Text("Log out?") },
            text = {
                Text(
                    if (state.syncStatus.pendingCount > 0) {
                        "You have ${state.syncStatus.pendingCount} unsynced local change(s). Logging out will wipe all local pages and credentials from this device."
                    } else {
                        "This will wipe all cached notes and tokens from this device."
                    }
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        showLogoutDialog = false
                        viewModel.logout(onLoggedOut)
                    }
                ) {
                    Text("Log out", color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = {
                TextButton(onClick = { showLogoutDialog = false }) { Text("Cancel") }
            },
        )
    }
}

@Composable
private fun SettingsCard(content: @Composable () -> Unit) {
    Surface(
        shape = RoundedCornerShape(20.dp),
        color = MaterialTheme.colorScheme.surfaceContainer,
        modifier = Modifier.fillMaxWidth(),
    ) { content() }
}
