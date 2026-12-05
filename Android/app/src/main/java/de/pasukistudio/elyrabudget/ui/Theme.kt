package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.AppSettings

/** Farbvorlagen wie `ColorPreset` in der iOS-App. */
object Presets {
    val all = listOf(
        "red" to "#FF3B30", "orange" to "#FF9500", "green" to "#34C759", "teal" to "#00C7BE",
        "cyan" to "#32ADE6", "blue" to "#007AFF", "indigo" to "#5856D6", "purple" to "#AF52DE",
        "pink" to "#FF2D55", "gray" to "#8E8E93",
    )
    val titles = mapOf(
        "red" to "Rot", "orange" to "Orange", "green" to "Grün", "teal" to "Türkis", "cyan" to "Cyan",
        "blue" to "Blau", "indigo" to "Indigo", "purple" to "Lila", "pink" to "Rosa", "gray" to "Grau",
    )
    const val BRAND_LIGHT = "#1D5C43"
    const val BRAND_DARK = "#34A87A"

    /** Blau ist die Voreinstellung und heißt in der App: Markengrün. */
    fun accent(values: AppSettings.Values, dark: Boolean): Color = when (values.accent) {
        "blue" -> hex(if (dark) BRAND_DARK else BRAND_LIGHT)
        "custom" -> hex(values.customHex)
        else -> hex(all.firstOrNull { it.first == values.accent }?.second ?: BRAND_LIGHT)
    }
}

fun hex(value: String): Color = runCatching {
    Color(android.graphics.Color.parseColor(if (value.startsWith("#")) value else "#$value"))
}.getOrDefault(Color(0xFF1D5C43))

@Composable
fun ElyraTheme(values: AppSettings.Values, content: @Composable () -> Unit) {
    val dark = when (values.appearance) {
        "dark" -> true
        "light" -> false
        else -> isSystemInDarkTheme()
    }
    val accent = Presets.accent(values, dark)
    val base = if (dark) darkColorScheme() else lightColorScheme()
    val grouped = if (dark) Color(0xFF000000) else Color(0xFFF2F2F7)
    val card = if (dark) Color(0xFF1C1C1E) else Color.White
    val tint = androidx.compose.ui.graphics.lerp(card, accent, if (dark) 0.22f else 0.10f)
    val scheme = base.copy(
        primary = accent, onPrimary = Color.White,
        primaryContainer = tint, onPrimaryContainer = base.onSurface,
        secondary = accent, secondaryContainer = tint, onSecondaryContainer = base.onSurface,
        tertiary = accent, surfaceTint = Color.Transparent,
        surface = grouped, background = grouped,
        surfaceContainerLowest = card, surfaceContainerLow = card, surfaceContainer = card,
        surfaceContainerHigh = if (dark) Color(0xFF2C2C2E) else Color(0xFFE9E9EE),
        surfaceContainerHighest = if (dark) Color(0xFF3A3A3C) else Color(0xFFE0E0E6),
        surfaceVariant = if (dark) Color(0xFF2C2C2E) else Color(0xFFE5E5EA),
        outline = if (dark) Color(0xFF48484A) else Color(0xFFC6C6C8),
        outlineVariant = if (dark) Color(0xFF38383A) else Color(0xFFD8D8DC),
    )
    androidx.compose.runtime.CompositionLocalProvider(LocalDark provides dark) {
        MaterialTheme(
            colorScheme = scheme,
            shapes = androidx.compose.material3.Shapes(extraSmall = androidx.compose.foundation.shape.RoundedCornerShape(20.dp)),
            content = content,
        )
    }
}

val LocalDark = androidx.compose.runtime.staticCompositionLocalOf { false }

/** Ändert sich die Währung, werden alle Beträge darunter neu gezeichnet. */
val LocalCurrency = androidx.compose.runtime.staticCompositionLocalOf { "EUR" }
