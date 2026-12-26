package com.openvibes.notessync.ui.components

import android.app.Activity
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.core.view.WindowCompat

// The top of a page and the top of a workspace have the same parts.

/** The cover from edge to edge, although what it is in keeps [side] free on both sides. */
@Composable
fun TopCover(cover: Cover, side: Dp, height: Dp, onClick: (() -> Unit)?) {
    Box(
        Modifier.layout { measurable, constraints ->
            val px = side.roundToPx()
            val w = constraints.maxWidth + px * 2
            val p = measurable.measure(constraints.copy(minWidth = w, maxWidth = w))
            layout(constraints.maxWidth, p.height) { p.place(-px, 0) }
        },
    ) {
        CoverBanner(cover = cover, height = height, onClick = onClick)
        if (!cover.isPale) {
            Box(Modifier.fillMaxWidth().height(110.dp).background(Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0.36f), Color.Transparent))))
        }
    }
}

/** Moves something up over what is above it, and everything below follows. */
fun Modifier.pulledUp(by: Dp) = layout { measurable, constraints ->
    val p = measurable.measure(constraints)
    val dy = by.roundToPx()
    layout(p.width, (p.height - dy).coerceAtLeast(0)) { p.place(0, -dy) }
}

/** A quiet button like "Add cover". */
@Composable
fun Ghost(icon: ImageVector, label: String, onClick: () -> Unit) {
    val color = MaterialTheme.colorScheme.onSurfaceVariant
    Row(
        Modifier.clip(RoundedCornerShape(10.dp)).clickable(onClick = onClick).heightIn(min = 40.dp).padding(horizontal = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        Icon(icon, contentDescription = null, modifier = Modifier.size(17.dp), tint = color)
        Text(label, style = MaterialTheme.typography.bodyMedium, color = color)
    }
}

/** Light status bar icons over a dark cover; the theme's own ones everywhere else. */
@Composable
fun StatusBarIcons(light: Boolean) {
    val view = LocalView.current
    val dark = isSystemInDarkTheme()
    val window = (view.context as? Activity)?.window ?: return
    DisposableEffect(light, dark) {
        val bars = WindowCompat.getInsetsController(window, view)
        bars.isAppearanceLightStatusBars = !light && !dark
        onDispose { bars.isAppearanceLightStatusBars = !dark }
    }
}
