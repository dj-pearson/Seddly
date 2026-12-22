package com.pearsonmedia.seddly.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

// Seddly Brand Colors
object SeddlyColors {
    val Primary = Color(0xFF3F4FD6)

    /** Accent surfaces on dark. White text on it, never accent-coloured text. */
    val PrimaryDark = Color(0xFF5B68EA)

    /** Accent-coloured text and icons on dark. */
    val PrimaryOnDark = Color(0xFFA3ADFF)
    val Secondary = Color(0xFF34A853)
    val SecondaryDark = Color(0xFF81C995)
    val Error = Color(0xFFEA4335)
    val ErrorDark = Color(0xFFFF6E6E)

    // Status colors
    val Pending = Color(0xFFFFA726)
    val Fulfilled = Color(0xFF66BB6A)
    val Overdue = Color(0xFFEF5350)
    val Disputed = Color(0xFFAB47BC)
    val Dismissed = Color(0xFF78909C)

    // Confidence
    val ConfidenceHigh = Color(0xFF43A047)
    val ConfidenceMedium = Color(0xFFFFA000)
    val ConfidenceLow = Color(0xFFE53935)

    // Urgency
    val UrgencyOverdue = Color(0xFFD32F2F)
    val UrgencyApproaching = Color(0xFFF57C00)
    val UrgencySafe = Color(0xFF388E3C)

    fun statusColor(status: String): Color = when (status) {
        "pending" -> Pending
        "fulfilled" -> Fulfilled
        "overdue" -> Overdue
        "disputed" -> Disputed
        "dismissed" -> Dismissed
        else -> Pending
    }

    /** [score] is 0-10. */
    fun confidenceColor(score: Int): Color = when {
        score >= 7 -> ConfidenceHigh
        score >= 4 -> ConfidenceMedium
        else -> ConfidenceLow
    }

    fun urgencyColor(level: String): Color = when (level) {
        "OVERDUE" -> UrgencyOverdue
        "APPROACHING" -> UrgencyApproaching
        "SAFE" -> UrgencySafe
        else -> Color.Transparent
    }
}

// Spacing constants matching iOS design system
object SeddlySpacing {
    val XXS = 2
    val XS = 4
    val SM = 6
    val MD = 8
    val LG = 12
    val XL = 16
    val XXL = 24
}

private val LightColorScheme = lightColorScheme(
    primary = SeddlyColors.Primary,
    secondary = SeddlyColors.Secondary,
    error = SeddlyColors.Error,
    background = Color(0xFFFAFAFA),
    surface = Color.White,
    onPrimary = Color.White,
    onSecondary = Color.White,
    onBackground = Color(0xFF1C1B1F),
    onSurface = Color(0xFF1C1B1F),
    surfaceVariant = Color(0xFFF5F5F5),
    // Material fills anything left out with its own purple.
    primaryContainer = Color(0xFFDFE2FF),
    onPrimaryContainer = Color(0xFF1B1D33),
    secondaryContainer = Color(0xFFDFE2FF),
    onSecondaryContainer = Color(0xFF1B1D33),
    surfaceTint = SeddlyColors.Primary,
    surfaceContainerLowest = Color.White,
    surfaceContainerLow = Color(0xFFF6F7FC),
    surfaceContainer = Color(0xFFF1F2F9),
    surfaceContainerHigh = Color(0xFFECEEF6),
    surfaceContainerHighest = Color(0xFFE8EAF3)
)

private val DarkColorScheme = darkColorScheme(
    // Text buttons and icons use this one, so it is the readable accent.
    primary = SeddlyColors.PrimaryOnDark,
    primaryContainer = SeddlyColors.PrimaryDark,
    onPrimaryContainer = Color.White,
    secondary = SeddlyColors.SecondaryDark,
    error = SeddlyColors.ErrorDark,
    background = Color(0xFF121212),
    surface = Color(0xFF1E1E1E),
    onPrimary = Color(0xFF1B1D33),
    onSecondary = Color(0xFF003A20),
    onBackground = Color(0xFFE6E1E5),
    onSurface = Color(0xFFE6E1E5),
    surfaceVariant = Color(0xFF2C2C2C),
    secondaryContainer = Color(0xFF353A66),
    onSecondaryContainer = Color(0xFFDFE2FF),
    surfaceTint = SeddlyColors.PrimaryOnDark,
    surfaceContainerLowest = Color(0xFF0E0F1C),
    surfaceContainerLow = Color(0xFF1A1B24),
    surfaceContainer = Color(0xFF1F202A),
    surfaceContainerHigh = Color(0xFF282A35),
    surfaceContainerHighest = Color(0xFF31333F)
)

@Composable
fun SeddlyTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    content: @Composable () -> Unit
) {
    MaterialTheme(
        colorScheme = if (darkTheme) DarkColorScheme else LightColorScheme,
        content = content
    )
}
