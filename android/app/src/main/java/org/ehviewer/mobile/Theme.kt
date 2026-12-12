package org.ehviewer.mobile

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp

@Immutable
data class EhExtraColors(
    val success: Color,
    val successContainer: Color,
    val warning: Color,
    val warningContainer: Color,
    val star: Color,
    val hairline: Color,
    val badgeBg: Color,
    val badgeInk: Color,
    val cardBorder: Color,
    val coverBorder: Color,
    val glassSurface: Color,
    val glassBorder: Color,
    val thumbShadow: Color,
    val segmentTrack: Color,
    val segmentThumb: Color
)

private val lightExtra = EhExtraColors(
    success = Color(0xFF1D8348),
    successContainer = Color(0xFFE7F6EC),
    warning = Color(0xFFB36800),
    warningContainer = Color(0xFFFFF3DD),
    star = Color(0xFFE09F1F),
    hairline = Color(0x18000000),
    badgeBg = Color(0xC2111318),
    badgeInk = Color(0xFFF8FAFC),
    cardBorder = Color(0x12000000),
    coverBorder = Color(0x12000000),
    glassSurface = Color(0xFAFFFFFF),
    glassBorder = Color(0x18000000),
    thumbShadow = Color(0x1A000000),
    segmentTrack = Color(0xFFEBEBEF),
    segmentThumb = Color(0xFFFFFFFF)
)

private val darkExtra = EhExtraColors(
    success = Color(0xFF34C759),
    successContainer = Color(0xFF153320),
    warning = Color(0xFFFFB340),
    warningContainer = Color(0xFF3A2912),
    star = Color(0xFFF5B731),
    hairline = Color(0x1FFFFFFF),
    badgeBg = Color(0xCC0A0A0C),
    badgeInk = Color(0xFFF5F5F7),
    cardBorder = Color(0x18FFFFFF),
    coverBorder = Color(0x16FFFFFF),
    glassSurface = Color(0xF51C1C1E),
    glassBorder = Color(0x22FFFFFF),
    thumbShadow = Color(0x4D000000),
    segmentTrack = Color(0xFF1E1E20),
    segmentThumb = Color(0xFF3A3A3E)
)

@Immutable
data class ReaderPalette(
    val canvas: Color,
    val controls: Color,
    val controlBorder: Color,
    val statusBg: Color,
    val pillBg: Color,
    val readyDot: Color,
    val track: Color
)

private val lightReaderPalette = ReaderPalette(
    canvas = Color(0xFFFFFFFF),
    controls = Color(0xF7FFFFFF),
    controlBorder = Color(0x16000000),
    statusBg = Color(0xE0FFFFFF),
    pillBg = Color(0x0E000000),
    readyDot = Color(0xFF1F8A4C),
    track = Color(0x22000000)
)

private val darkReaderPalette = ReaderPalette(
    canvas = Color(0xFF000000),
    controls = Color(0xF01C1C1E),
    controlBorder = Color(0x22FFFFFF),
    statusBg = Color(0xC4141416),
    pillBg = Color(0x1EFFFFFF),
    readyDot = Color(0xFF34C759),
    track = Color(0x38FFFFFF)
)

val LocalEhColors = staticCompositionLocalOf { lightExtra }
val LocalReaderColors = staticCompositionLocalOf { lightReaderPalette }
val LocalDarkTheme = staticCompositionLocalOf { false }

private val paperScheme = lightColorScheme(
    primary = Color(0xFF0071E3),
    onPrimary = Color(0xFFFFFFFF),
    primaryContainer = Color(0xFFE8F3FF),
    onPrimaryContainer = Color(0xFF003875),
    secondary = Color(0xFF545A66),
    onSecondary = Color(0xFFFFFFFF),
    secondaryContainer = Color(0xFFEEEEF2),
    onSecondaryContainer = Color(0xFF1E222A),
    tertiary = Color(0xFF5856D6),
    onTertiary = Color(0xFFFFFFFF),
    tertiaryContainer = Color(0xFFECEBFC),
    onTertiaryContainer = Color(0xFF222066),
    background = Color(0xFFF7F7F9),
    onBackground = Color(0xFF141416),
    surface = Color(0xFFF7F7F9),
    onSurface = Color(0xFF141416),
    surfaceVariant = Color(0xFFEBEBEF),
    onSurfaceVariant = Color(0xFF63636A),
    surfaceContainerLowest = Color(0xFFFFFFFF),
    surfaceContainerLow = Color(0xFFFAFAFC),
    surfaceContainer = Color(0xFFF1F1F4),
    surfaceContainerHigh = Color(0xFFEBEBEF),
    surfaceContainerHighest = Color(0xFFE0E0E6),
    outline = Color(0xFF92929A),
    outlineVariant = Color(0xFFDFDFE6),
    error = Color(0xFFD93025),
    onError = Color(0xFFFFFFFF),
    errorContainer = Color(0xFFFCECEC),
    onErrorContainer = Color(0xFF7A1713)
)

private val graphiteScheme = darkColorScheme(
    primary = Color(0xFF389BFF),
    onPrimary = Color(0xFF041F3E),
    primaryContainer = Color(0xFF132C47),
    onPrimaryContainer = Color(0xFFD9ECFF),
    secondary = Color(0xFFB4B4BA),
    onSecondary = Color(0xFF1E1E21),
    secondaryContainer = Color(0xFF222224),
    onSecondaryContainer = Color(0xFFE5E5EA),
    tertiary = Color(0xFF9F9DF7),
    onTertiary = Color(0xFF201F5C),
    tertiaryContainer = Color(0xFF2B2A54),
    onTertiaryContainer = Color(0xFFE5E4FA),
    background = Color(0xFF000000),
    onBackground = Color(0xFFF5F5F7),
    surface = Color(0xFF000000),
    onSurface = Color(0xFFF5F5F7),
    surfaceVariant = Color(0xFF2A2A2D),
    onSurfaceVariant = Color(0xFF98989D),
    surfaceContainerLowest = Color(0xFF141416),
    surfaceContainerLow = Color(0xFF1A1A1C),
    surfaceContainer = Color(0xFF222224),
    surfaceContainerHigh = Color(0xFF2A2A2D),
    surfaceContainerHighest = Color(0xFF38383A),
    outline = Color(0xFF636366),
    outlineVariant = Color(0xFF2A2A2D),
    error = Color(0xFFFF6961),
    onError = Color(0xFF4D0F0B),
    errorContainer = Color(0xFF4A1B19),
    onErrorContainer = Color(0xFFFFDAD6)
)

private val appTypography = Typography(
    displaySmall = TextStyle(fontSize = 28.sp, lineHeight = 34.sp, letterSpacing = (-0.5).sp, fontWeight = FontWeight.Bold),
    headlineMedium = TextStyle(fontSize = 22.sp, lineHeight = 28.sp, letterSpacing = (-0.3).sp, fontWeight = FontWeight.SemiBold),
    headlineSmall = TextStyle(fontSize = 19.sp, lineHeight = 25.sp, letterSpacing = (-0.2).sp, fontWeight = FontWeight.SemiBold),
    titleLarge = TextStyle(fontSize = 18.sp, lineHeight = 24.sp, letterSpacing = (-0.2).sp, fontWeight = FontWeight.SemiBold),
    titleMedium = TextStyle(fontSize = 15.sp, lineHeight = 21.sp, letterSpacing = (-0.1).sp, fontWeight = FontWeight.SemiBold),
    titleSmall = TextStyle(fontSize = 13.5.sp, lineHeight = 19.sp, fontWeight = FontWeight.SemiBold),
    bodyLarge = TextStyle(fontSize = 15.5.sp, lineHeight = 22.sp),
    bodyMedium = TextStyle(fontSize = 14.sp, lineHeight = 20.sp),
    bodySmall = TextStyle(fontSize = 12.5.sp, lineHeight = 18.sp),
    labelLarge = TextStyle(fontSize = 13.5.sp, lineHeight = 18.sp, fontWeight = FontWeight.Medium),
    labelMedium = TextStyle(fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.Medium),
    labelSmall = TextStyle(fontSize = 11.sp, lineHeight = 14.sp, fontWeight = FontWeight.Medium)
)

fun categoryColor(name: String): Color = when (name.lowercase()) {
    "doujinshi" -> Color(0xFFE05A47)
    "manga" -> Color(0xFFE58B2B)
    "artist cg" -> Color(0xFFD9A326)
    "game cg" -> Color(0xFF3E9E56)
    "western" -> Color(0xFF68A63C)
    "non-h" -> Color(0xFF2E99B0)
    "image set" -> Color(0xFF3F7EE6)
    "cosplay" -> Color(0xFF8C5CE6)
    "asian porn" -> Color(0xFFC95DA8)
    else -> Color(0xFF7F8A9C)
}

private val favSlotPalette = listOf(
    Color(0xFF7F8A9C), Color(0xFFE05A47), Color(0xFFE58B2B), Color(0xFFD9A326),
    Color(0xFF3E9E56), Color(0xFF2EA885), Color(0xFF2E99B0), Color(0xFF3F7EE6),
    Color(0xFF8C5CE6), Color(0xFFC95DA8)
)

fun favoriteSlotColor(slot: Int): Color = favSlotPalette[slot.coerceIn(0, favSlotPalette.lastIndex)]

@Composable
fun ReaderTheme(appearance: Appearance, content: @Composable (Boolean) -> Unit) {
    val dark = when (appearance) {
        Appearance.System -> isSystemInDarkTheme()
        Appearance.Light -> false
        Appearance.Dark -> true
    }
    val extra = if (dark) darkExtra else lightExtra
    val reader = if (dark) darkReaderPalette else lightReaderPalette
    CompositionLocalProvider(
        LocalEhColors provides extra,
        LocalReaderColors provides reader,
        LocalDarkTheme provides dark
    ) {
        MaterialTheme(
            colorScheme = if (dark) graphiteScheme else paperScheme,
            typography = appTypography
        ) {
            content(dark)
        }
    }
}
