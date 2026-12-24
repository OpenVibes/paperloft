package com.openvibes.notessync.ui.components

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.BiasAlignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import coil.compose.SubcomposeAsyncImage

/**
 * A page's cover: the banner across the top of the page (CONTRACT §2.1 `cover`).
 *
 * On the wire it is one string: `preset:<name>`, `nsfile://<id>` or an `http(s)://` image URL,
 * optionally followed by `#y=<0-100>` (0 = top of the picture shows, 100 = bottom).
 */
data class Cover(val source: Source, val y: Float = 50f) {
    sealed class Source {
        data class Preset(val name: String) : Source()
        data class File(val id: String) : Source()
        data class Url(val url: String) : Source()
    }

    val isPicture: Boolean get() = source !is Source.Preset

    val preset: CoverPreset? get() = (source as? Source.Preset)?.let { CoverPreset.named(it.name) }

    /** What Coil loads for a picture cover. */
    val imageModel: String?
        get() = when (source) {
            is Source.File -> "nsfile://${source.id}"
            is Source.Url -> source.url
            is Source.Preset -> null
        }

    val raw: String
        get() {
            val base = when (source) {
                is Source.Preset -> "preset:${source.name}"
                is Source.File -> "nsfile://${source.id}"
                is Source.Url -> source.url
            }
            val rounded = Math.round(y)
            return if (isPicture && rounded != 50) "$base#y=$rounded" else base
        }

    fun withY(newY: Float) = copy(y = newY.coerceIn(0f, 100f))

    companion object {
        private val UUID_RE = Regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")

        fun parse(raw: String?): Cover? {
            var s = raw?.trim().orEmpty()
            if (s.isEmpty()) return null
            var y = 50f
            val at = s.lastIndexOf("#y=")
            if (at >= 0) {
                s.substring(at + 3).toFloatOrNull()?.let {
                    y = it.coerceIn(0f, 100f)
                    s = s.substring(0, at)
                }
            }
            return when {
                s.startsWith("preset:") -> Cover(Source.Preset(s.removePrefix("preset:")), y)
                s.startsWith("nsfile://", ignoreCase = true) -> {
                    val id = s.substring("nsfile://".length).lowercase()
                    if (UUID_RE.matches(id)) Cover(Source.File(id), y) else null
                }
                s.startsWith("https://") || s.startsWith("http://") -> Cover(Source.Url(s), y)
                else -> null
            }
        }
    }
}

/** Built-in covers. Same names and colours as the Mac app and docs/CONTRACT.md §2.1. */
data class CoverPreset(val name: String, val label: String, val colors: List<Long>) {
    val isGradient: Boolean get() = colors.size > 1

    val brush: Brush
        get() {
            val cs = colors.map { Color(0xFF000000 or it) }
            return Brush.linearGradient(if (cs.size == 1) listOf(cs[0], cs[0]) else cs)
        }

    companion object {
        val all = listOf(
            CoverPreset("gray", "Gray", listOf(0xE4E3E0)),
            CoverPreset("brown", "Brown", listOf(0xEADBD1)),
            CoverPreset("orange", "Orange", listOf(0xF8DCC4)),
            CoverPreset("yellow", "Yellow", listOf(0xFBEBB8)),
            CoverPreset("green", "Green", listOf(0xD5EAD6)),
            CoverPreset("blue", "Blue", listOf(0xD2E3F1)),
            CoverPreset("purple", "Purple", listOf(0xE3D9F0)),
            CoverPreset("pink", "Pink", listOf(0xF4DCE6)),
            CoverPreset("red", "Red", listOf(0xF6D6D2)),
            CoverPreset("loft", "Loft", listOf(0x2A3BD6, 0x5B7CF5)),
            CoverPreset("highlighter", "Highlighter", listOf(0xFFE14D, 0xFFB648)),
            CoverPreset("dusk", "Dusk", listOf(0x2A3BD6, 0xD14D8A)),
            CoverPreset("sea", "Sea", listOf(0x0F7C8C, 0x3B5BDB)),
            CoverPreset("meadow", "Meadow", listOf(0x2F9E6B, 0xB8D96A)),
            CoverPreset("ember", "Ember", listOf(0xD9482B, 0xF2A93B)),
            CoverPreset("night", "Night", listOf(0x14182B, 0x2E3560)),
            CoverPreset("sand", "Sand", listOf(0xEFE6D2, 0xD9C7A3)),
        )

        /** Unknown names (from a newer app) are drawn as gray. */
        fun named(name: String): CoverPreset = all.firstOrNull { it.name == name } ?: all[0]

        val solids get() = all.filterNot { it.isGradient }
        val gradients get() = all.filter { it.isGradient }

        /** What "Add cover" picks: a gradient that varies by page (same rule as the Mac app). */
        fun suggested(pageId: String): CoverPreset {
            val g = gradients
            var h = 0u
            for (c in pageId) h = h * 31u + c.code.toUInt()
            return g[(h % g.size.toUInt()).toInt()]
        }
    }
}

/** The banner itself: a preset fill or a picture cropped to the banner at its saved position. */
@Composable
fun CoverBanner(cover: Cover, modifier: Modifier = Modifier, height: Dp = 180.dp, onClick: (() -> Unit)? = null) {
    val base = modifier
        .fillMaxWidth()
        .height(height)
        .semantics { contentDescription = "Page cover" }
        .let { if (onClick != null) it.clickable(onClick = onClick) else it }
    val preset = cover.preset
    if (preset != null) {
        Box(base.background(preset.brush))
        return
    }
    val placeholder = MaterialTheme.colorScheme.surfaceVariant
    SubcomposeAsyncImage(
        model = cover.imageModel,
        contentDescription = null,
        contentScale = ContentScale.Crop,
        alignment = BiasAlignment(0f, cover.y / 50f - 1f),
        modifier = base.background(placeholder),
        error = {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text("Cover picture could not be loaded", style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        },
    )
}

/** The "Change cover" button on the banner: readable on any cover, light or dark. */
@Composable
fun ChangeCoverChip(onClick: () -> Unit, modifier: Modifier = Modifier) {
    Surface(
        onClick = onClick,
        modifier = modifier,
        shape = RoundedCornerShape(8.dp),
        color = MaterialTheme.colorScheme.surface.copy(alpha = 0.88f),
        contentColor = MaterialTheme.colorScheme.onSurface,
    ) {
        Text("Change cover", style = MaterialTheme.typography.labelMedium,
            modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp))
    }
}

/** "Change cover": colours and gradients, a picture from the phone, a link, the picture's position. */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun CoverPickerSheet(
    current: Cover?,
    onSelect: (String?) -> Unit,
    onUploadPicture: () -> Unit,
    onDismiss: () -> Unit,
) {
    var link by remember { mutableStateOf("") }
    var linkError by remember { mutableStateOf<String?>(null) }
    var y by remember(current?.raw) { mutableFloatStateOf(current?.y ?: 50f) }
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheetState) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp)
                .padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text("Cover", style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
                if (current != null) TextButton(onClick = { onSelect(null) }) { Text("Remove") }
            }

            if (current != null && current.isPicture) {
                CoverBanner(current.withY(y), modifier = Modifier.clip(RoundedCornerShape(10.dp)), height = 120.dp)
                Column {
                    Text("Position", style = MaterialTheme.typography.labelLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Slider(
                        value = y,
                        onValueChange = { y = it },
                        onValueChangeFinished = { onSelect(current.withY(y).raw) },
                        valueRange = 0f..100f,
                    )
                }
            }

            SwatchSection("Colours", CoverPreset.solids, current?.preset?.name) { onSelect(Cover(Cover.Source.Preset(it.name)).raw) }
            SwatchSection("Gradients", CoverPreset.gradients, current?.preset?.name) { onSelect(Cover(Cover.Source.Preset(it.name)).raw) }

            Button(onClick = onUploadPicture, modifier = Modifier.fillMaxWidth()) {
                Icon(Icons.Outlined.Image, contentDescription = null)
                Text("  Upload a picture")
            }

            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                OutlinedTextField(
                    value = link,
                    onValueChange = { link = it; linkError = null },
                    label = { Text("Image link") },
                    placeholder = { Text("https://…") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
                    isError = linkError != null,
                    supportingText = linkError?.let { msg -> { Text(msg) } },
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedButton(
                    onClick = {
                        val c = Cover.parse(link)
                        if (c == null || c.source !is Cover.Source.Url) {
                            linkError = "That is not an http(s) link."
                        } else {
                            onSelect(c.raw)
                        }
                    },
                    enabled = link.isNotBlank(),
                    modifier = Modifier.fillMaxWidth(),
                ) { Text("Use link") }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun SwatchSection(title: String, presets: List<CoverPreset>, selected: String?, onPick: (CoverPreset) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(title, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            presets.forEach { p ->
                val isSel = p.name == selected
                Box(
                    Modifier
                        .size(width = 72.dp, height = 44.dp)
                        .clip(RoundedCornerShape(8.dp))
                        .background(p.brush)
                        .border(
                            BorderStroke(if (isSel) 2.dp else 1.dp,
                                if (isSel) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant),
                            RoundedCornerShape(8.dp),
                        )
                        .clickable { onPick(p) }
                        .semantics { contentDescription = "${p.label} cover" },
                )
            }
        }
    }
}
