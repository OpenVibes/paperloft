package com.openvibes.notessync.ui.screens.settings

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.openvibes.notessync.data.remote.ApiTokenDto
import com.openvibes.notessync.ui.components.NameField

private const val WHAT_AN_APP_DOES = "New pages this key writes go into that app’s collection. Empty: they go into Personal."

@Composable
fun NewKeyDialog(knownApps: List<String>, serverIsOld: Boolean, onCreate: (name: String, app: String) -> Unit, onDismiss: () -> Unit) {
    var name by remember { mutableStateOf("") }
    var app by remember { mutableStateOf("") }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Create API token") },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedTextField(
                    value = name,
                    onValueChange = { name = it.take(100) },
                    label = { Text("Token name") },
                    placeholder = { Text("e.g. Claude on Laptop") },
                    singleLine = true,
                    shape = RoundedCornerShape(12.dp),
                    modifier = Modifier.fillMaxWidth(),
                )
                if (!serverIsOld) {
                    NameField(app, { app = it }, "This key is for (optional)", knownApps, placeholder = "e.g. Hookmill")
                    Text(WHAT_AN_APP_DOES, style = MaterialTheme.typography.bodySmall)
                }
            }
        },
        confirmButton = {
            TextButton(enabled = name.isNotBlank(), onClick = { onDismiss(); onCreate(name, app) }) { Text("Create") }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}

/** Which app an existing key is for. */
@Composable
fun KeyAppDialog(token: ApiTokenDto, knownApps: List<String>, onSave: (app: String) -> Unit, onDismiss: () -> Unit) {
    var app by remember { mutableStateOf(token.appName.orEmpty()) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("What “${token.name}” is for") },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                NameField(app, { app = it }, "This key is for", knownApps, placeholder = "e.g. Hookmill")
                Text("$WHAT_AN_APP_DOES Pages it wrote before stay where they are.", style = MaterialTheme.typography.bodySmall)
            }
        },
        confirmButton = { TextButton(onClick = { onDismiss(); onSave(app) }) { Text("Save") } },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}
