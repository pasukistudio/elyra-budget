package de.pasukistudio.elyrabudget.ui

import android.icu.text.CompactDecimalFormat
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.Texts
import java.text.NumberFormat
import java.util.Locale
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.asin
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.log10
import kotlin.math.pow
import kotlin.math.sin

// Eigene Diagramme, wie die iOS-App sie mit Swift Charts zeichnet. Bewusst ohne Animation.

/** Ein Diagramm ist für die Sprachausgabe ein Element mit einem Satz; ohne Satz ist es Schmuck. */
private fun Modifier.chartDescription(text: String?): Modifier =
    clearAndSetSemantics { if (text != null) contentDescription = text }

// MARK: - Ring

data class Slice(val label: String, val value: Double, val color: Color)

/** Ringdiagramm mit Lücken und runden Ecken. Die Liste daneben sagt dasselbe in Worten, daher ohne Vorlesetext. */
@Composable
fun Donut(slices: List<Slice>, size: Dp = 116.dp, modifier: Modifier = Modifier, description: String? = null) {
    // Rückerstattungen können einen Anteil unter 0 drücken; er hat kein Stück im Ring.
    val shown = slices.filter { it.value > 0 && it.value.isFinite() }
    val total = shown.sumOf { it.value }
    Canvas(modifier.size(size).chartDescription(description)) {
        val outer = this.size.minDimension / 2
        val inner = outer * 0.6f
        if (shown.size == 1) {
            drawCircle(shown[0].color, (outer + inner) / 2, style = Stroke(outer - inner))
            return@Canvas
        }
        var start = -PI / 2
        for (slice in shown) {
            val sweep = 2 * PI * slice.value / total
            drawSector(DonutSector.of(start, sweep, inner.toDouble(), outer.toDouble(), 2.dp.toPx().toDouble(), 4.dp.toPx().toDouble()), slice.color)
            start += sweep
        }
    }
}

/**
 * Ein Stück des Rings. Die runden Ecken entstehen durch eine Kontur der Breite `2 × corner` um eine Fläche, die
 * rundum um `corner` kleiner ist. Winkel im Bogenmaß.
 */
internal class DonutSector(
    val innerRadius: Double, val outerRadius: Double,
    val innerStart: Double, val innerSweep: Double,
    val outerStart: Double, val outerSweep: Double,
    val corner: Double,
) {
    companion object {
        fun of(start: Double, sweep: Double, inner: Double, outer: Double, gap: Double, corner: Double): DonutSector {
            // Ein schmales Stück hat innen nur so viel Platz; Ecken und dann Lücke werden dafür kleiner.
            val room = inner * sin((sweep / 2).coerceIn(0.0, PI / 2))
            val halfGap = minOf(gap / 2, room * 0.5)
            val radius = minOf(corner, (outer - inner) / 2, (room * 0.9 - halfGap)).coerceAtLeast(0.0)
            val inset = halfGap + radius
            val innerRadius = inner + radius
            val outerRadius = outer - radius
            val innerInset = asin((inset / innerRadius).coerceIn(0.0, 1.0))
            val outerInset = asin((inset / outerRadius).coerceIn(0.0, 1.0))
            return DonutSector(
                innerRadius, outerRadius,
                start + innerInset, (sweep - 2 * innerInset).coerceAtLeast(0.0),
                start + outerInset, (sweep - 2 * outerInset).coerceAtLeast(0.0), radius,
            )
        }
    }
}

private fun DrawScope.drawSector(sector: DonutSector, color: Color) {
    fun degrees(value: Double) = Math.toDegrees(value).toFloat()
    fun box(radius: Double) = Rect(center, radius.toFloat())
    val innerEnd = sector.innerStart + sector.innerSweep
    val path = Path().apply {
        arcTo(box(sector.outerRadius), degrees(sector.outerStart), degrees(sector.outerSweep), forceMoveTo = true)
        lineTo(center.x + (sector.innerRadius * cos(innerEnd)).toFloat(), center.y + (sector.innerRadius * sin(innerEnd)).toFloat())
        arcTo(box(sector.innerRadius), degrees(innerEnd), -degrees(sector.innerSweep), forceMoveTo = false)
        close()
    }
    drawPath(path, color)
    if (sector.corner > 0) drawPath(path, color, style = Stroke((sector.corner * 2).toFloat(), join = StrokeJoin.Round))
}

// MARK: - Balken

data class ChartBar(val value: Double, val color: Color)

/** Ein Monat: ein Balken oder mehrere nebeneinander; [mark] ist ein kurzer Strich nur über diesem Monat. */
data class BarGroup(val label: String, val bars: List<ChartBar>, val mark: Double? = null) {
    constructor(label: String, value: Double, color: Color) : this(label, listOf(ChartBar(value, color)))
}

/** Gestrichelte waagerechte Linie mit Beschriftung, etwa das Limit eines Budgets. */
data class ChartLine(val value: Double, val label: String)

/** Die Werte der Achse: runde Schritte, die 0 und alle Werte umfassen. */
internal fun axisTicks(values: List<Double>, steps: Int = 4): List<Double> {
    val finite = values.filter { it.isFinite() }
    val low = minOf(0.0, finite.minOrNull() ?: 0.0)
    val high = maxOf(0.0, finite.maxOrNull() ?: 0.0)
    if (high - low <= 0.0) return listOf(0.0, 1.0)
    val raw = (high - low) / steps
    val power = 10.0.pow(floor(log10(raw)))
    val step = listOf(1.0, 2.0, 2.5, 5.0, 10.0).first { it * power >= raw * 0.999999 } * power
    val first = floor(low / step + 1e-9).toInt()
    val last = ceil(high / step - 1e-9).toInt()
    return (first..last).map { it * step }
}

/** Ein Betrag an der Achse: ab einer Million in Worten, nie 1,0E7. */
internal fun axisAmount(value: Double, locale: Locale = Texts.locale): String =
    if (abs(value) >= 1_000_000) {
        CompactDecimalFormat.getInstance(locale, CompactDecimalFormat.CompactStyle.SHORT).apply { maximumSignificantDigits = 3 }.format(value)
    } else NumberFormat.getNumberInstance(locale).apply { maximumFractionDigits = 2 }.format(value)

/**
 * Balkendiagramm über Monate, mit gestrichelten Trennlinien dazwischen.
 *
 * - `barShare`: Anteil der Monatsspalte, den die Balken zusammen einnehmen.
 * - `showsAxis`: Beträge rechts mit waagerechten Linien.
 */
@Composable
fun BarChart(
    groups: List<BarGroup>,
    height: Dp,
    modifier: Modifier = Modifier,
    description: String? = null,
    barShare: Float = 0.5f,
    corner: Dp = 5.dp,
    showsAxis: Boolean = false,
    line: ChartLine? = null,
) {
    val measurer = rememberTextMeasurer()
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    val grid = MaterialTheme.colorScheme.outlineVariant
    // Die Beschriftung wächst mit, verdrängt das Diagramm aber nicht.
    val system = LocalDensity.current
    val textDensity = Density(system.density, system.fontScale.coerceAtMost(1.6f))
    val style: TextStyle = DesignType.caption2.copy(color = grey)
    val ticks = axisTicks(groups.flatMap { group -> group.bars.map { it.value } + listOfNotNull(group.mark) } + listOfNotNull(line?.value))
    Canvas(modifier.fillMaxWidth().height(height).chartDescription(description)) {
        if (groups.isEmpty()) return@Canvas
        fun text(value: String, maxWidth: Int = Constraints.Infinity): TextLayoutResult = measurer.measure(
            value, style, overflow = TextOverflow.Ellipsis, softWrap = false, maxLines = 1,
            constraints = Constraints(maxWidth = maxWidth.coerceAtLeast(0)), density = textDensity,
        )
        val amounts = if (showsAxis) ticks.map { text(axisAmount(it)) } else emptyList()
        val right = size.width - (amounts.maxOfOrNull { it.size.width }?.let { it + 6.dp.toPx() } ?: 0f)
        val column = right / groups.size
        val labels = groups.map { text(it.label, (column - 4.dp.toPx()).toInt()) }
        // Oben Platz für die halbe Zahl der höchsten Linie, sonst wäre sie abgeschnitten.
        val top = (amounts.firstOrNull()?.size?.height ?: 0) / 2f
        val bottom = size.height - labels.maxOf { it.size.height } - 4.dp.toPx()
        if (right <= 0f || bottom <= top) return@Canvas
        fun y(value: Double) = (bottom - (value - ticks.first()) / (ticks.last() - ticks.first()) * (bottom - top)).toFloat()

        amounts.forEachIndexed { index, amount ->
            val at = y(ticks[index])
            drawLine(grid, Offset(0f, at), Offset(right, at), 0.5.dp.toPx())
            drawText(amount, topLeft = Offset(right + 6.dp.toPx(), at - amount.size.height / 2f))
        }
        val dashes = PathEffect.dashPathEffect(floatArrayOf(3.dp.toPx(), 3.dp.toPx()))
        for (index in 0..groups.size) drawLine(grid, Offset(column * index, top), Offset(column * index, bottom), 0.5.dp.toPx(), pathEffect = dashes)

        groups.forEachIndexed { index, group ->
            val gap = if (group.bars.size > 1) 2.dp.toPx() else 0f
            val area = column * barShare
            val width = ((area - gap * (group.bars.size - 1)) / group.bars.size.coerceAtLeast(1)).coerceAtLeast(1f)
            group.bars.forEachIndexed { position, bar ->
                if (bar.value != 0.0 && bar.value.isFinite()) {
                    val from = minOf(y(bar.value), y(0.0))
                    val tall = abs(y(bar.value) - y(0.0))
                    val radius = minOf(corner.toPx(), width / 2, tall / 2)
                    drawRoundRect(
                        bar.color.softGradient(from, from + tall),
                        Offset(column * index + (column - area) / 2 + position * (width + gap), from), Size(width, tall), CornerRadius(radius),
                    )
                }
            }
            group.mark?.let {
                drawRect(grey, Offset(column * index + column * 0.1f, y(it) - 1.dp.toPx()), Size(column * 0.8f, 2.dp.toPx()))
            }
            val label = labels[index]
            drawText(label, topLeft = Offset(column * index + (column - label.size.width) / 2, size.height - label.size.height))
        }

        if (line != null) {
            val at = y(line.value)
            val dash = PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(), 4.dp.toPx()))
            drawLine(grey, Offset(0f, at), Offset(right, at), 1.dp.toPx(), pathEffect = dash)
            val label = text(line.label)
            val above = at - label.size.height - 2.dp.toPx()
            drawText(label, topLeft = Offset(0f, if (above >= 0f) above else at + 2.dp.toPx()))
        }
    }
}

/** Legende: farbiger Punkt und Name. */
@Composable
fun ChartLegend(entries: List<Pair<String, Color>>, modifier: Modifier = Modifier) {
    FlowRow(modifier, horizontalArrangement = Arrangement.spacedBy(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        for ((label, color) in entries) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Box(Modifier.size(8.dp).clip(CircleShape).background(color))
                Text(label, style = DesignType.caption, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}
