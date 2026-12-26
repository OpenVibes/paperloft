package com.openvibes.notessync.ui.components

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ArrowDropDown
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

/** A name to type, or to choose from the [known] ones. */
@Composable
fun NameField(value: String, onValue: (String) -> Unit, label: String, known: List<String>, modifier: Modifier = Modifier, placeholder: String? = null) {
    var open by remember { mutableStateOf(false) }
    Box(modifier) {
        OutlinedTextField(
            value = value,
            onValueChange = { onValue(it.take(100)) },
            label = { Text(label) },
            placeholder = placeholder?.let { { Text(it) } },
            singleLine = true,
            shape = RoundedCornerShape(12.dp),
            trailingIcon = if (known.isEmpty()) null else {
                { IconButton(onClick = { open = true }) { Icon(Icons.Outlined.ArrowDropDown, contentDescription = "Choose one there is already") } }
            },
            modifier = Modifier.fillMaxWidth(),
        )
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            known.forEach { name -> DropdownMenuItem(text = { Text(name) }, onClick = { open = false; onValue(name) }) }
        }
    }
}
