package com.openvibes.notessync.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.unit.dp
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import com.openvibes.notessync.R

/** Inter for text, and its display cut (tighter, finer) for titles. */
@OptIn(ExperimentalTextApi::class)
private fun inter(size: Float) = FontFamily(
    listOf(400, 500, 600, 700).map { w ->
        Font(
            R.font.inter,
            weight = FontWeight(w),
            variationSettings = FontVariation.Settings(FontVariation.weight(w), FontVariation.Setting("opsz", size)),
        )
    }
)

val InterText = inter(14f)
val InterDisplay = inter(32f)

object NotionColors {
    /** The midnight of the logo: the round "new page" button and short messages at the bottom. */
    val Ink = Color(0xFF192241)
    val Ivory = Color(0xFFFCF3DF)

    val LightBackground = Color(0xFFFFFFFF)
    val LightSurface = Color(0xFFF7F6F3)
    val LightSurfaceVariant = Color(0xFFF1F0EC)
    val LightOnSurface = Color(0xFF1B1C20)
    val LightOnSurfaceVariant = Color(0xFF706F6A)
    val LightOutline = Color(0xFFEAE8E3)
    val LightAccent = Color(0xFF2E6BE6)
    val LightAccentContainer = Color(0xFFE8F0FE)
    val LightOnAccentContainer = Color(0xFF143C8A)

    val DarkBackground = Color(0xFF191919)
    val DarkSurface = Color(0xFF202020)
    val DarkSurfaceVariant = Color(0xFF2B2B29)
    val DarkOnSurface = Color(0xFFECEBE8)
    val DarkOnSurfaceVariant = Color(0xFF9B9A97)
    val DarkOutline = Color(0xFF333330)
    val DarkAccent = Color(0xFF5B92F7)
    val DarkAccentContainer = Color(0xFF1E3359)
    val DarkOnAccentContainer = Color(0xFFD6E4FF)

    val ConflictBadgeLight = Color(0xFFB35F00)
    val ConflictContainerLight = Color(0xFFFFF3E0)
    val ConflictBadgeDark = Color(0xFFFFB74D)
    val ConflictContainerDark = Color(0xFF3D2B10)

    val ErrorLight = Color(0xFFC93B3B)
    val ErrorDark = Color(0xFFEB5757)
}

private val LightColors = lightColorScheme(
    primary = NotionColors.LightAccent,
    onPrimary = Color.White,
    primaryContainer = NotionColors.LightAccentContainer,
    onPrimaryContainer = NotionColors.LightOnAccentContainer,
    secondary = NotionColors.LightOnSurfaceVariant,
    onSecondary = Color.White,
    secondaryContainer = NotionColors.LightSurfaceVariant,
    onSecondaryContainer = NotionColors.LightOnSurface,
    background = NotionColors.LightBackground,
    onBackground = NotionColors.LightOnSurface,
    surface = NotionColors.LightBackground,
    onSurface = NotionColors.LightOnSurface,
    surfaceVariant = NotionColors.LightSurfaceVariant,
    onSurfaceVariant = NotionColors.LightOnSurfaceVariant,
    surfaceContainerLow = NotionColors.LightBackground,
    surfaceContainer = NotionColors.LightSurface,
    surfaceContainerHigh = NotionColors.LightBackground,
    outline = NotionColors.LightOutline,
    outlineVariant = NotionColors.LightOutline,
    inverseSurface = NotionColors.Ink,
    inverseOnSurface = Color.White,
    inversePrimary = Color(0xFFFCD344),
    surfaceTint = Color.Transparent,
    surfaceContainerLowest = NotionColors.LightBackground,
    surfaceContainerHighest = NotionColors.LightSurfaceVariant,
    error = NotionColors.ErrorLight,
    onError = Color.White,
)

private val DarkColors = darkColorScheme(
    primary = NotionColors.DarkAccent,
    onPrimary = Color(0xFF0A1B3D),
    primaryContainer = NotionColors.DarkAccentContainer,
    onPrimaryContainer = NotionColors.DarkOnAccentContainer,
    secondary = NotionColors.DarkOnSurfaceVariant,
    onSecondary = Color(0xFF191919),
    secondaryContainer = NotionColors.DarkSurfaceVariant,
    onSecondaryContainer = NotionColors.DarkOnSurface,
    background = NotionColors.DarkBackground,
    onBackground = NotionColors.DarkOnSurface,
    surface = NotionColors.DarkBackground,
    onSurface = NotionColors.DarkOnSurface,
    surfaceVariant = NotionColors.DarkSurfaceVariant,
    onSurfaceVariant = NotionColors.DarkOnSurfaceVariant,
    surfaceContainerLow = NotionColors.DarkSurface,
    surfaceContainer = NotionColors.DarkSurface,
    surfaceContainerHigh = NotionColors.DarkSurfaceVariant,
    outline = NotionColors.DarkOutline,
    outlineVariant = NotionColors.DarkOutline,
    inverseSurface = NotionColors.Ivory,
    inverseOnSurface = NotionColors.Ink,
    inversePrimary = Color(0xFFB0481E),
    surfaceTint = Color.Transparent,
    surfaceContainerLowest = NotionColors.DarkBackground,
    surfaceContainerHighest = NotionColors.DarkSurfaceVariant,
    error = NotionColors.ErrorDark,
    onError = Color(0xFF2B0B0B),
)

private val NotesTypography = Typography(
    headlineLarge = TextStyle(fontFamily = InterDisplay, fontWeight = FontWeight.Bold, fontSize = 30.sp, lineHeight = 37.sp, letterSpacing = (-0.7).sp),
    headlineMedium = TextStyle(fontFamily = InterDisplay, fontWeight = FontWeight.Bold, fontSize = 24.sp, lineHeight = 31.sp, letterSpacing = (-0.45).sp),
    headlineSmall = TextStyle(fontFamily = InterDisplay, fontWeight = FontWeight.SemiBold, fontSize = 20.sp, lineHeight = 27.sp, letterSpacing = (-0.3).sp),
    titleLarge = TextStyle(fontFamily = InterDisplay, fontWeight = FontWeight.SemiBold, fontSize = 18.sp, lineHeight = 25.sp, letterSpacing = (-0.2).sp),
    titleMedium = TextStyle(fontFamily = InterText, fontWeight = FontWeight.Medium, fontSize = 16.sp, lineHeight = 23.sp, letterSpacing = (-0.15).sp),
    titleSmall = TextStyle(fontFamily = InterText, fontWeight = FontWeight.SemiBold, fontSize = 14.sp, lineHeight = 20.sp, letterSpacing = (-0.05).sp),
    bodyLarge = TextStyle(fontFamily = InterText, fontWeight = FontWeight.Normal, fontSize = 16.sp, lineHeight = 25.sp, letterSpacing = (-0.15).sp),
    bodyMedium = TextStyle(fontFamily = InterText, fontWeight = FontWeight.Normal, fontSize = 14.sp, lineHeight = 20.sp, letterSpacing = (-0.05).sp),
    bodySmall = TextStyle(fontFamily = InterText, fontWeight = FontWeight.Normal, fontSize = 13.sp, lineHeight = 18.sp, letterSpacing = (0.0).sp),
    labelLarge = TextStyle(fontFamily = InterText, fontWeight = FontWeight.Medium, fontSize = 14.sp, lineHeight = 20.sp, letterSpacing = (0.0).sp),
    labelMedium = TextStyle(fontFamily = InterText, fontWeight = FontWeight.Medium, fontSize = 12.sp, lineHeight = 16.sp, letterSpacing = (0.0).sp),
    labelSmall = TextStyle(fontFamily = InterText, fontWeight = FontWeight.SemiBold, fontSize = 12.sp, lineHeight = 16.sp, letterSpacing = (0.0).sp),
)

@Composable
fun NotesSyncTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    content: @Composable () -> Unit,
) {
    val colorScheme = if (darkTheme) DarkColors else LightColors
    MaterialTheme(
        colorScheme = colorScheme,
        typography = NotesTypography,
        shapes = Shapes(extraSmall = RoundedCornerShape(14.dp), small = RoundedCornerShape(12.dp), medium = RoundedCornerShape(16.dp)),
        content = content,
    )
}
