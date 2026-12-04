package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** Farben und Bausteine im Stil der iOS-App (gruppierter Hintergrund, abgerundete Karten). */
object Ios {
    @Composable
    fun green() = if (LocalDark.current) Color(0xFF30D158) else Color(0xFF34C759)

    @Composable
    fun orange() = if (LocalDark.current) Color(0xFFFF9F0A) else Color(0xFFFF9500)

    @Composable
    fun red() = if (LocalDark.current) Color(0xFFFF453A) else Color(0xFFFF3B30)

    @Composable
    fun teal() = if (LocalDark.current) Color(0xFF40C8E0) else Color(0xFF30B0C7)

    /** Ampel wie in der Übersicht: grün, orange, rot. */
    @Composable
    fun status(status: de.pasukistudio.elyrabudget.data.MonthlyBudgetStatus): Color = when (status) {
        de.pasukistudio.elyrabudget.data.MonthlyBudgetStatus.NO_LIMIT -> MaterialTheme.colorScheme.onSurfaceVariant
        de.pasukistudio.elyrabudget.data.MonthlyBudgetStatus.GREEN -> green()
        de.pasukistudio.elyrabudget.data.MonthlyBudgetStatus.ORANGE -> orange()
        else -> red()
    }
}

/** Eine Karte wie `secondarySystemGroupedBackground`. */
@Composable
fun Card(
    modifier: Modifier = Modifier,
    radius: Dp = 18.dp,
    padding: Dp = 16.dp,
    outline: Boolean = false,
    onClick: (() -> Unit)? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    val color = MaterialTheme.colorScheme.surfaceContainer
    val shape = RoundedCornerShape(radius)
    val border = if (outline) BorderStroke(1.dp, MaterialTheme.colorScheme.onSurface.copy(alpha = 0.07f)) else null
    val base = modifier.fillMaxWidth()
    if (onClick != null) {
        Surface(onClick = onClick, shape = shape, color = color, border = border, modifier = base) {
            Column(Modifier.padding(padding), content = content)
        }
    } else {
        Surface(shape = shape, color = color, border = border, modifier = base) {
            Column(Modifier.padding(padding), content = content)
        }
    }
}

/** Kopf einer Karte: Symbol, Titel, rechts eine Aktion. */
@Composable
fun CardHeader(title: String, icon: androidx.compose.ui.graphics.vector.ImageVector? = null, action: String? = null, onAction: () -> Unit = {}) {
    Row(Modifier.fillMaxWidth().padding(bottom = 10.dp), verticalAlignment = Alignment.CenterVertically) {
        if (icon != null) {
            Icon(icon, null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(20.dp))
            androidx.compose.foundation.layout.Spacer(Modifier.padding(start = 8.dp))
        }
        Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
        if (action != null) {
            Text(
                action, color = MaterialTheme.colorScheme.primary, style = MaterialTheme.typography.bodyMedium,
                modifier = Modifier.clickable(onClick = onAction).padding(4.dp),
            )
        }
    }
}

/** Abgerundetes Quadrat mit Symbol, wie das Abzeichen in iOS (Radius = Größe × 0,26). */
@Composable
fun SquareBadge(icon: String, colorHex: String, size: Int = 40) {
    val color = hex(colorHex)
    Box(
        Modifier.size(size.dp).clip(RoundedCornerShape((size * 0.26f).dp)).background(color.copy(alpha = 0.15f)),
        contentAlignment = Alignment.Center,
    ) {
        Icon(Icons2.of(icon), null, tint = color, modifier = Modifier.size((size * 0.52f).dp))
    }
}

/** Fortschrittsbalken: 6 dp hoch, abgerundet. */
@Composable
fun Bar(progress: Double, color: Color, modifier: Modifier = Modifier, height: Dp = 6.dp) {
    Box(modifier.fillMaxWidth().height(height).clip(RoundedCornerShape(height)).background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.10f))) {
        Box(Modifier.fillMaxWidth(progress.toFloat().coerceIn(0f, 1f)).height(height).clip(RoundedCornerShape(height)).background(color))
    }
}

/** Runde Anzeige mit Prozent, wie das Messgerät im Kopf der Übersicht. */
@Composable
fun Gauge(progress: Double, color: Color, size: Dp = 78.dp, label: String) {
    val track = color.copy(alpha = 0.25f)
    Box(Modifier.size(size), contentAlignment = Alignment.Center) {
        Canvas(Modifier.size(size)) {
            val stroke = Stroke(width = 7.dp.toPx(), cap = StrokeCap.Round)
            val inset = stroke.width / 2
            val arc = Size(this.size.width - stroke.width, this.size.height - stroke.width)
            drawArc(track, -90f, 360f, false, Offset(inset, inset), arc, style = stroke)
            drawArc(color, -90f, (360f * progress.toFloat().coerceIn(0f, 1f)), false, Offset(inset, inset), arc, style = stroke)
        }
        Text(label, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
    }
}

/** Fortschrittsring für Sparziele, 42 dp, Linie 4 dp. */
@Composable
fun Ring(progress: Double, color: Color, size: Dp = 42.dp, label: String? = null) {
    val track = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.10f)
    Box(Modifier.size(size), contentAlignment = Alignment.Center) {
        Canvas(Modifier.size(size)) {
            val stroke = Stroke(width = 4.dp.toPx(), cap = StrokeCap.Round)
            val inset = stroke.width / 2
            val arc = Size(this.size.width - stroke.width, this.size.height - stroke.width)
            drawArc(track, -90f, 360f, false, Offset(inset, inset), arc, style = stroke)
            drawArc(color, -90f, 360f * progress.toFloat().coerceIn(0f, 1f), false, Offset(inset, inset), arc, style = stroke)
        }
        if (label != null) Text(label, fontSize = 10.sp, fontWeight = FontWeight.Medium)
    }
}

data class Slice(val label: String, val value: Double, val color: Color)

/** Ringdiagramm mit Innenradius 0,58 und kleinen Lücken, wie `SectorMark`. */
@Composable
fun Donut(slices: List<Slice>, size: Dp = 128.dp) {
    val total = slices.sumOf { it.value }.takeIf { it > 0 } ?: 1.0
    Canvas(Modifier.size(size)) {
        val thickness = this.size.width * (1 - 0.58f) / 2
        val stroke = Stroke(width = thickness, cap = StrokeCap.Butt)
        val inset = thickness / 2
        val arc = Size(this.size.width - thickness, this.size.height - thickness)
        var start = -90f
        for (slice in slices) {
            val sweep = (360f * (slice.value / total)).toFloat()
            val gap = if (slices.size > 1) 2f else 0f
            drawArc(slice.color, start + gap / 2, (sweep - gap).coerceAtLeast(0.5f), false, Offset(inset, inset), arc, style = stroke)
            start += sweep
        }
    }
}

@Composable
fun PageDots(count: Int, current: Int, color: Color) {
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        for (index in 0 until count) {
            Box(
                Modifier.height(6.dp).size(width = if (index == current) 18.dp else 6.dp, height = 6.dp)
                    .clip(RoundedCornerShape(3.dp)).background(if (index == current) color else color.copy(alpha = 0.3f)),
            )
        }
    }
}

/** Kennzeichnung für Pro-Funktionen. */
@Composable
fun ProBadge() {
    Text(
        "PRO", fontSize = 10.sp, fontWeight = FontWeight.Bold, color = Color.White,
        modifier = Modifier.clip(RoundedCornerShape(4.dp)).background(MaterialTheme.colorScheme.primary).padding(horizontal = 5.dp, vertical = 1.dp),
    )
}

@Composable
fun Divider() = androidx.compose.material3.HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))

/** Eine Zeile in einer Gruppe: Text links, Wert rechts. */
@Composable
fun ValueRow(label: String, value: String, valueColor: Color = Color.Unspecified, onClick: (() -> Unit)? = null) {
    Row(
        Modifier.fillMaxWidth().let { if (onClick != null) it.clickable(onClick = onClick) else it }.padding(vertical = 10.dp),
        horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, style = MaterialTheme.typography.bodyLarge)
        Text(value, style = MaterialTheme.typography.bodyLarge, color = if (valueColor == Color.Unspecified) MaterialTheme.colorScheme.onSurfaceVariant else valueColor)
    }
}

/** Karte der Übersicht: Titel mit Symbol, darunter die Zeilen (Radius 18, Rand 7 %). */
@Composable
fun OverviewCard(title: String, icon: androidx.compose.ui.graphics.vector.ImageVector, content: @Composable ColumnScope.() -> Unit) {
    Card(radius = 18.dp, padding = 16.dp, outline = true) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(icon, null, tint = MaterialTheme.colorScheme.onSurface, modifier = Modifier.size(20.dp))
            Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
        }
        Column(Modifier.padding(top = 14.dp), verticalArrangement = Arrangement.spacedBy(14.dp), content = content)
    }
}

@Composable
fun OverviewEmpty(text: String) = Text(text, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)

fun shortDay(date: java.time.LocalDate): String =
    String.format(java.util.Locale.GERMANY, "%d. %s", date.dayOfMonth, date.month.getDisplayName(java.time.format.TextStyle.SHORT, java.util.Locale.GERMANY))
