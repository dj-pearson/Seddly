@file:OptIn(ExperimentalTextApi::class)

package com.pearsonmedia.seddly.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import com.pearsonmedia.seddly.R

/** A readable text colour and the quiet background it sits on. */
@Immutable
data class Tone(val text: Color, val wash: Color)

/**
 * The website's tokens (website/src/styles/global.css), so the app and the site
 * look like one product. Every text colour reaches 4.5:1 on its own background.
 */
@Immutable
data class SeddlyPalette(
    val paper: Color,
    val surface: Color,
    val sunken: Color,
    val ink: Color,
    val muted: Color,
    val rule: Color,
    val ruleStrong: Color,
    /** Fills buttons, always under white. Too dark for text on the dark theme. */
    val accent: Color,
    val accentText: Color,
    val accentWash: Color,
    val late: Tone,
    val kept: Tone,
    val due: Tone
)

private val LightPalette = SeddlyPalette(
    paper = Color(0xFFFBFBFD),
    surface = Color.White,
    sunken = Color(0xFFF1F2F8),
    ink = Color(0xFF14152B),
    muted = Color(0xFF575A77),
    rule = Color(0xFFDFE1EC),
    ruleStrong = Color(0xFF8A8EAB),
    accent = Color(0xFF3F4FD6),
    accentText = Color(0xFF3F4FD6),
    accentWash = Color(0xFFECEEFC),
    late = Tone(Color(0xFFB3261E), Color(0xFFFBECEB)),
    kept = Tone(Color(0xFF1C6B41), Color(0xFFE7F4EC)),
    due = Tone(Color(0xFF8A4B00), Color(0xFFFBF0E0))
)

private val DarkPalette = SeddlyPalette(
    paper = Color(0xFF0F101B),
    surface = Color(0xFF181A29),
    sunken = Color(0xFF141522),
    ink = Color(0xFFEEEFF8),
    muted = Color(0xFFA7ABC6),
    rule = Color(0xFF2A2D42),
    ruleStrong = Color(0xFF70759A),
    accent = Color(0xFF5B68EA),
    accentText = Color(0xFFA3ADFF),
    accentWash = Color(0xFF20243F),
    late = Tone(Color(0xFFFF9D94), Color(0xFF3A1C1C)),
    kept = Tone(Color(0xFF7FD6A3), Color(0xFF143022)),
    due = Tone(Color(0xFFF0B768), Color(0xFF35260F))
)

private val LocalPalette = staticCompositionLocalOf { LightPalette }

object SeddlyTheme {
    val colors: SeddlyPalette
        @Composable get() = LocalPalette.current
}

// Material fills any role left out with its own purple, so all of them are named.
private fun colorScheme(p: SeddlyPalette, dark: Boolean) = (if (dark) darkColorScheme() else lightColorScheme()).copy(
    // Text buttons, cursors and selected icons use this one, so it is the readable accent.
    primary = p.accentText,
    onPrimary = if (dark) p.paper else Color.White,
    primaryContainer = p.accentWash,
    onPrimaryContainer = p.accentText,
    inversePrimary = if (dark) Color(0xFF3F4FD6) else Color(0xFFA3ADFF),
    secondary = p.accentText,
    onSecondary = if (dark) p.paper else Color.White,
    secondaryContainer = p.accentWash,
    onSecondaryContainer = p.accentText,
    tertiary = p.kept.text,
    onTertiary = if (dark) p.paper else Color.White,
    tertiaryContainer = p.kept.wash,
    onTertiaryContainer = p.kept.text,
    error = p.late.text,
    onError = if (dark) p.paper else Color.White,
    errorContainer = p.late.wash,
    onErrorContainer = p.late.text,
    background = p.paper,
    onBackground = p.ink,
    surface = p.paper,
    onSurface = p.ink,
    surfaceVariant = p.sunken,
    onSurfaceVariant = p.muted,
    surfaceTint = p.accentText,
    inverseSurface = if (dark) Color(0xFFEEEFF8) else Color(0xFF1F2140),
    inverseOnSurface = if (dark) Color(0xFF14152B) else Color(0xFFF1F2F8),
    outline = p.ruleStrong,
    outlineVariant = p.rule,
    surfaceBright = p.surface,
    surfaceDim = p.sunken,
    surfaceContainerLowest = p.surface,
    surfaceContainerLow = p.surface,
    surfaceContainer = p.surface,
    surfaceContainerHigh = p.surface,
    surfaceContainerHighest = p.sunken
)

private val InstrumentSans = FontFamily(
    listOf(FontWeight.Normal, FontWeight.Medium, FontWeight.SemiBold, FontWeight.Bold).map {
        Font(R.font.instrument_sans, it, variationSettings = FontVariation.Settings(FontVariation.weight(it.weight)))
    }
)

private val SeddlyTypography = Typography().run {
    fun TextStyle.brand(weight: FontWeight? = fontWeight, spacing: Double = 0.0) =
        copy(fontFamily = InstrumentSans, fontWeight = weight, letterSpacing = spacing.em)
    Typography(
        displayLarge = displayLarge.brand(FontWeight.Bold, -0.03),
        displayMedium = displayMedium.brand(FontWeight.Bold, -0.03),
        displaySmall = displaySmall.brand(FontWeight.Bold, -0.03),
        headlineLarge = headlineLarge.brand(FontWeight.Bold, -0.025),
        headlineMedium = headlineMedium.brand(FontWeight.Bold, -0.025),
        headlineSmall = headlineSmall.brand(FontWeight.Bold, -0.02),
        titleLarge = titleLarge.brand(FontWeight.SemiBold, -0.015),
        titleMedium = titleMedium.brand(FontWeight.SemiBold, -0.01),
        titleSmall = titleSmall.brand(FontWeight.SemiBold),
        bodyLarge = bodyLarge.brand(),
        bodyMedium = bodyMedium.brand(),
        bodySmall = bodySmall.brand(),
        labelLarge = labelLarge.brand(FontWeight.SemiBold),
        labelMedium = labelMedium.brand(FontWeight.SemiBold),
        labelSmall = labelSmall.brand(FontWeight.SemiBold)
    )
}

private val SeddlyShapes = Shapes(
    extraSmall = RoundedCornerShape(8.dp),
    small = RoundedCornerShape(10.dp),
    medium = RoundedCornerShape(12.dp),
    large = RoundedCornerShape(16.dp),
    extraLarge = RoundedCornerShape(24.dp)
)

/** For the home screen widget, which is not drawn by [SeddlyTheme]. */
fun seddlyColorScheme(dark: Boolean): ColorScheme = colorScheme(if (dark) DarkPalette else LightPalette, dark)

/** Fixed brand colours: wallpaper-based colour would make "overdue" look different on every phone. */
@Composable
fun SeddlyTheme(darkTheme: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    val palette = if (darkTheme) DarkPalette else LightPalette
    CompositionLocalProvider(LocalPalette provides palette) {
        MaterialTheme(colorScheme(palette, darkTheme), SeddlyShapes, SeddlyTypography, content)
    }
}
