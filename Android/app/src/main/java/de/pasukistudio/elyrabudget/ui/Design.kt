package de.pasukistudio.elyrabudget.ui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.isSpecified
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.takeOrElse
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.MonthlyBudgetStatus

// MARK: - Farben

/** Die Systemfarben von iOS, hell und dunkel. */
object Ios {
    @Composable
    @ReadOnlyComposable
    fun green() = if (LocalDark.current) Color(0xFF30D158) else Color(0xFF34C759)

    @Composable
    @ReadOnlyComposable
    fun orange() = if (LocalDark.current) Color(0xFFFF9F0A) else Color(0xFFFF9500)

    @Composable
    @ReadOnlyComposable
    fun red() = if (LocalDark.current) Color(0xFFFF453A) else Color(0xFFFF3B30)

    @Composable
    @ReadOnlyComposable
    fun teal() = if (LocalDark.current) Color(0xFF40C8E0) else Color(0xFF30B0C7)

    @Composable
    @ReadOnlyComposable
    fun blue() = if (LocalDark.current) Color(0xFF0A84FF) else Color(0xFF007AFF)

    @Composable
    @ReadOnlyComposable
    fun indigo() = if (LocalDark.current) Color(0xFF5E5CE6) else Color(0xFF5856D6)

    /** Siehe `MonthlyBudgetStatus.color`. */
    @Composable
    @ReadOnlyComposable
    fun status(status: MonthlyBudgetStatus): Color = status.color
}

/** Eine Farbe je Bedeutung, wie `DesignColor` auf iOS. Die Akzentfarbe bleibt `colorScheme.primary`. */
object DesignColor {
    /** Im Rahmen. */
    val ok: Color @Composable @ReadOnlyComposable get() = Ios.green()

    /** Knapp am Limit oder fällig. */
    val warn: Color @Composable @ReadOnlyComposable get() = Ios.orange()

    /** Die rote Stufe des Bereichs. */
    val over: Color @Composable @ReadOnlyComposable get() = Ios.red()
    val income: Color @Composable @ReadOnlyComposable get() = Ios.green()
    val refund: Color @Composable @ReadOnlyComposable get() = Ios.blue()
    val saving: Color @Composable @ReadOnlyComposable get() = Ios.teal()
    val fixedCost: Color @Composable @ReadOnlyComposable get() = Ios.indigo()
    val page: Color @Composable @ReadOnlyComposable get() = DesignContrast.page(LocalDark.current)
    val card: Color @Composable @ReadOnlyComposable get() = DesignContrast.card(LocalDark.current)
}

/** Die einzige Stelle, die sagt, welche Farbe ein Budgetstand hat. */
val MonthlyBudgetStatus.color: Color
    @Composable @ReadOnlyComposable get() = when (this) {
        MonthlyBudgetStatus.NO_LIMIT -> MaterialTheme.colorScheme.onSurfaceVariant
        MonthlyBudgetStatus.GREEN -> DesignColor.ok
        MonthlyBudgetStatus.ORANGE -> DesignColor.warn
        else -> DesignColor.over
    }

/** Kontrast nach WCAG, wie `DesignContrast` auf iOS. */
object DesignContrast {
    const val MINIMUM = 4.5
    private val nearBlack = Color(0xFF141414)

    fun page(dark: Boolean): Color = if (dark) Color.Black else Color(0xFFF2F2F7)
    fun card(dark: Boolean): Color = if (dark) Color(0xFF1C1C1E) else Color.White

    fun ratio(first: Color, second: Color): Double {
        val a = luminance(first)
        val b = luminance(second)
        return (maxOf(a, b) + 0.05) / (minOf(a, b) + 0.05)
    }

    fun onColor(background: Color): Color {
        val white = ratio(Color.White, background)
        return if (white >= MINIMUM || white >= ratio(nearBlack, background)) Color.White else nearBlack
    }

    /** Mischt in 5-%-Schritten Richtung Schwarz (hell) oder Weiß (dunkel), bis die Farbe auf Seite und Karte lesbar ist. */
    fun readable(color: Color, dark: Boolean): Color {
        val target = if (dark) 1f else 0f
        var result = color
        var step = 0
        while (minOf(ratio(result, page(dark)), ratio(result, card(dark))) < MINIMUM && step < 20) {
            step += 1
            val share = step / 20f
            result = Color(
                red = color.red + (target - color.red) * share,
                green = color.green + (target - color.green) * share,
                blue = color.blue + (target - color.blue) * share,
            )
        }
        return result
    }

    private fun luminance(color: Color): Double {
        fun linear(value: Float): Double {
            val x = value.toDouble().coerceIn(0.0, 1.0)
            return if (x <= 0.04045) x / 12.92 else Math.pow((x + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue)
    }
}

/** Weiß oder fast Schwarz, je nachdem, was sich auf einer Fläche dieser Farbe besser liest. */
val Color.onColor: Color get() = DesignContrast.onColor(this)

/** Diese Farbe als Text auf Karte oder Seite, mindestens 4,5:1. Ohne Farbe bleibt es dabei. */
@Composable
@ReadOnlyComposable
fun Color.readable(): Color = if (isSpecified) DesignContrast.readable(this, LocalDark.current) else this

/** Leichter Verlauf wie `color.gradient` in SwiftUI: oben etwas heller. */
internal fun Color.softGradient(startY: Float = 0f, endY: Float = Float.POSITIVE_INFINITY): Brush =
    Brush.verticalGradient(listOf(lerp(this, Color.White, 0.18f).copy(alpha = alpha), this), startY, endY)

// MARK: - Schrift

/** Die Textstile von iOS bei Standardschrift, in sp. */
object DesignType {
    private fun style(size: Int, line: Int, weight: FontWeight = FontWeight.Normal) =
        TextStyle(fontSize = size.sp, lineHeight = line.sp, fontWeight = weight)

    val largeTitle = style(34, 41)
    val title2 = style(22, 28)
    val title3 = style(20, 25)
    val headline = style(17, 22, FontWeight.SemiBold)
    val body = style(17, 22)
    val callout = style(16, 21)
    val subheadline = style(15, 20)
    val footnote = style(13, 18)
    val caption = style(12, 16)
    val caption2 = style(11, 13)
}

/** Ziffern gleicher Breite; die Schriftart bleibt. */
val TextStyle.mono: TextStyle get() = copy(fontFeatureSettings = "tnum")

private fun TextStyle.weight(weight: FontWeight) = copy(fontWeight = weight)

/** Sehr große Schrift: Nebeneinander wird untereinander. */
@Composable
@ReadOnlyComposable
fun isLargeType(): Boolean = LocalDensity.current.fontScale >= 1.5f

/** Eine Zeile, die bis auf 60 % schrumpft und nie umbricht: für Beträge und Titel in Köpfen. */
@Composable
fun ShrinkingText(text: String, style: TextStyle, modifier: Modifier = Modifier, color: Color = Color.Unspecified, textAlign: TextAlign? = null) {
    Text(
        text, modifier, color = color, style = style, textAlign = textAlign, maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis,
        autoSize = TextAutoSize.StepBased(minFontSize = style.fontSize * 0.6f, maxFontSize = style.fontSize, stepSize = 0.5.sp),
    )
}

// MARK: - Karten

/** Hält Karten auf breiten Geräten lesbar schmal und mittig. */
fun Modifier.designContentWidth(): Modifier =
    fillMaxWidth().wrapContentWidth(Alignment.CenterHorizontally).widthIn(max = 700.dp).fillMaxWidth()

/** Abgerundete Karte auf der Seite: Radius 24, kein Rand, kein Schatten, höchstens 700 breit. */
@Composable
fun DesignCard(
    modifier: Modifier = Modifier,
    padding: Dp = 16.dp,
    onClick: (() -> Unit)? = null,
    content: @Composable ColumnScope.() -> Unit,
) = Card(modifier, padding = padding, onClick = onClick, content = content)

/** `DesignCard` mit abweichendem Radius oder Rand, für Bildschirme, die noch nicht umgebaut sind. */
@Composable
fun Card(
    modifier: Modifier = Modifier,
    radius: Dp = 24.dp,
    padding: Dp = 16.dp,
    outline: Boolean = false,
    onClick: (() -> Unit)? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    val color = MaterialTheme.colorScheme.surfaceContainer
    val shape = RoundedCornerShape(radius)
    val border = if (outline) BorderStroke(1.dp, MaterialTheme.colorScheme.onSurface.copy(alpha = 0.07f)) else null
    val base = modifier.designContentWidth()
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

/** Kopf einer Karte: Symbolkachel, Titel, rechts Zusatz und Pfeil. Reicht der Platz nicht, steht der Zusatz darunter. */
@Composable
fun CardHeader(
    title: String,
    symbol: String,
    color: Color,
    modifier: Modifier = Modifier,
    detail: String? = null,
    showsChevron: Boolean = false,
) {
    Layout(
        modifier = modifier.fillMaxWidth().semantics(mergeDescendants = true) {},
        content = {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                IconTile(symbol, color, size = 32.dp)
                Text(title, style = DesignType.headline)
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                if (detail != null) Text(detail, style = DesignType.subheadline.mono, color = MaterialTheme.colorScheme.onSurfaceVariant)
                if (showsChevron) Chevron()
            }
        },
    ) { (lead, trailing), constraints ->
        val gap = 8.dp.roundToPx()
        val available = constraints.maxWidth
        val sideBySide = available == Constraints.Infinity ||
            lead.maxIntrinsicWidth(Constraints.Infinity) + gap + trailing.maxIntrinsicWidth(Constraints.Infinity) <= available
        val loose = constraints.copy(minWidth = 0, minHeight = 0)
        val end = trailing.measure(loose)
        val start = lead.measure(loose)
        val width = if (available == Constraints.Infinity) start.width + gap + end.width else available
        if (sideBySide) {
            val height = maxOf(start.height, end.height)
            layout(width, height) {
                start.placeRelative(0, (height - start.height) / 2)
                end.placeRelative(width - end.width, (height - end.height) / 2)
            }
        } else {
            val below = if (end.height > 0) 6.dp.roundToPx() else 0
            layout(width, start.height + below + end.height) {
                start.placeRelative(0, 0)
                end.placeRelative(0, start.height + below)
            }
        }
    }
}

/** Der blasse Pfeil am Ende einer Zeile, die weiterführt. */
@Composable
fun Chevron() {
    Icon(Icons2.of("chevron.right"), null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.3f))
}

/** Überschrift zwischen Karten, rechts ein Zusatz. */
@Composable
fun SectionTitle(title: String, modifier: Modifier = Modifier, trailing: String? = null) {
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    val base = modifier.fillMaxWidth().padding(horizontal = 4.dp).semantics(mergeDescendants = true) { heading() }
    if (isLargeType()) {
        Column(base, verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = DesignType.headline)
            if (trailing != null) ShrinkingText(trailing, DesignType.subheadline.mono, color = grey)
        }
    } else {
        Row(base, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(title, Modifier.weight(1f).alignByBaseline(), style = DesignType.headline)
            if (trailing != null) ShrinkingText(trailing, DesignType.subheadline.mono, Modifier.alignByBaseline(), color = grey)
        }
    }
}

// MARK: - Zeichen

/** Material-Symbole haben rundum 2 von 24 Teilen Luft, SF Symbols nicht: der Rahmen, in dem das Zeichen selbst `mark` groß ist. */
internal fun symbolBox(mark: Dp): Dp = mark * (24f / 20f)

/** Weißes Symbol auf farbiger Kachel. Wächst mit der Schrift, höchstens auf das 1,6-Fache. */
@Composable
fun IconTile(symbol: String, color: Color, modifier: Modifier = Modifier, size: Dp = 36.dp) {
    val side = size * LocalDensity.current.fontScale.coerceAtMost(1.6f)
    Box(
        modifier.size(side).clip(RoundedCornerShape(side * 0.3f)).background(color.softGradient()),
        contentAlignment = Alignment.Center,
    ) {
        Icon(Icons2.of(symbol), null, tint = Color.White, modifier = Modifier.size(symbolBox(side * 0.52f)))
    }
}

/** Alter Name des getönten Abzeichens; neue Stellen nehmen `IconTile` oder (Verwalten, Archiv) `IconBadge`. */
@Composable
fun SquareBadge(icon: String, colorHex: String, size: Int = 40) = IconBadge(icon, colorHex, size)

private fun share(progress: Double): Float = if (progress.isNaN()) 0f else progress.coerceIn(0.0, 1.0).toFloat()

/** Fortschrittsring mit freiem Inhalt in der Mitte. Größe und Vorlesetext setzt der Aufrufer am `modifier`. */
@Composable
fun ProgressRing(progress: Double, color: Color, modifier: Modifier = Modifier, lineWidth: Dp = 14.dp, content: @Composable () -> Unit = {}) {
    val shown by animateFloatAsState(share(progress), label = "ring")
    Box(modifier, contentAlignment = Alignment.Center) {
        Canvas(Modifier.matchParentSize()) {
            val stroke = Stroke(width = lineWidth.toPx(), cap = StrokeCap.Round)
            val diameter = size.minDimension - stroke.width
            if (diameter <= 0f) return@Canvas
            val topLeft = Offset((size.width - diameter) / 2, (size.height - diameter) / 2)
            val arc = Size(diameter, diameter)
            drawArc(color.copy(alpha = 0.18f), 0f, 360f, false, topLeft, arc, style = Stroke(stroke.width))
            if (shown > 0f) drawArc(color.softGradient(0f, size.height), -90f, 360f * shown, false, topLeft, arc, style = stroke)
        }
        Box(Modifier.padding(lineWidth * 1.5f + 4.dp), contentAlignment = Alignment.Center) { content() }
    }
}

/** Kleiner Ring für Sparziele. */
@Composable
fun Ring(progress: Double, color: Color, size: Dp = 42.dp, label: String? = null) = LabelledRing(progress, color, size, 4.dp, label, 10)

@Composable
private fun LabelledRing(progress: Double, color: Color, size: Dp, lineWidth: Dp, label: String?, fontSize: Int) {
    Box(Modifier.size(size), contentAlignment = Alignment.Center) {
        ProgressRing(progress, color, Modifier.fillMaxSize(), lineWidth)
        if (label != null) {
            ShrinkingText(label, TextStyle(fontSize = fontSize.sp, fontWeight = FontWeight.SemiBold), Modifier.padding(horizontal = lineWidth + 1.dp))
        }
    }
}

/** Flacher Balken, 8 hoch. Nur Schmuck: Die Zahlen daneben tragen die Aussage. */
@Composable
fun ProgressBar(progress: Double, color: Color, modifier: Modifier = Modifier, height: Dp = 8.dp) {
    val tall = height * LocalDensity.current.fontScale.coerceIn(1f, 1.75f)
    Canvas(modifier.fillMaxWidth().height(tall)) {
        val radius = CornerRadius(size.height / 2)
        drawRoundRect(color.copy(alpha = 0.18f), cornerRadius = radius)
        val part = share(progress)
        if (part > 0f) {
            val width = (size.width * part).coerceAtLeast(size.height).coerceAtMost(size.width)
            val left = if (layoutDirection == LayoutDirection.Rtl) size.width - width else 0f
            drawRoundRect(color.softGradient(0f, size.height), Offset(left, 0f), Size(width, size.height), radius)
        }
    }
}

/** Alter Name von `ProgressBar`. */
@Composable
fun Bar(progress: Double, color: Color, modifier: Modifier = Modifier, height: Dp = 8.dp) = ProgressBar(progress, color, modifier, height)

// MARK: - Zeilen

interface AdaptiveStackScope {
    /** Untereinander statt nebeneinander. */
    val stacked: Boolean

    /** Nimmt den freien Platz der Zeile, untereinander die volle Breite. */
    fun Modifier.fill(): Modifier
}

/** Nebeneinander; bei sehr großer Schrift untereinander. */
@Composable
fun AdaptiveStack(modifier: Modifier = Modifier, spacing: Dp = 12.dp, content: @Composable AdaptiveStackScope.() -> Unit) {
    if (isLargeType()) {
        Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(spacing)) {
            object : AdaptiveStackScope {
                override val stacked = true
                override fun Modifier.fill() = this.fillMaxWidth()
            }.content()
        }
    } else {
        Row(modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(spacing), verticalAlignment = Alignment.CenterVertically) {
            val row = this
            object : AdaptiveStackScope {
                override val stacked = false
                override fun Modifier.fill() = with(row) { this@fill.weight(1f) }
            }.content()
        }
    }
}

/**
 * Zwei gleich breite Knöpfe nebeneinander; untereinander bei sehr großer Schrift oder wenn in der halben Breite
 * ein Wort mitten getrennt würde.
 */
@Composable
fun ButtonPair(modifier: Modifier = Modifier, spacing: Dp = 12.dp, content: @Composable () -> Unit) {
    val large = isLargeType()
    Layout(content, modifier.fillMaxWidth()) { buttons, constraints ->
        val gap = spacing.roundToPx()
        val width = constraints.maxWidth
        val half = (width - gap) / 2
        // Die kleinste Breite eines Knopfs ist die seines längsten Worts samt Symbol und Rand.
        val stacked = large || buttons.any { it.minIntrinsicWidth(Constraints.Infinity) > half }
        val each = if (stacked) width else half
        val placed = buttons.map { it.measure(Constraints(minWidth = each, maxWidth = each)) }
        val height = if (stacked) placed.sumOf { it.height } + gap * (placed.size - 1) else placed.maxOf { it.height }
        layout(width, height) {
            var offset = 0
            for (button in placed) {
                if (stacked) button.placeRelative(0, offset) else button.placeRelative(offset, (height - button.height) / 2)
                offset += (if (stacked) button.height else button.width) + gap
            }
        }
    }
}

/** Eine Zahl mit ihrer Beschriftung darüber. */
@Composable
fun StatValue(
    title: String,
    value: String,
    modifier: Modifier = Modifier,
    color: Color = Color.Unspecified,
    alignment: Alignment.Horizontal = Alignment.Start,
) {
    Column(modifier.semantics(mergeDescendants = true) {}, horizontalAlignment = alignment, verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(title, style = DesignType.caption, color = MaterialTheme.colorScheme.onSurfaceVariant)
        ShrinkingText(value, DesignType.headline.mono, color = color.readable())
    }
}

/** Symbol, Titel mit Untertitel, rechts der Betrag, darunter `note` oder ein Zeichen; bei sehr großer Schrift steht er darunter. */
@Composable
fun MoneyRow(
    symbol: String,
    color: Color,
    title: String,
    subtitle: String,
    amount: String,
    modifier: Modifier = Modifier,
    amountColor: Color = Color.Unspecified,
    note: String? = null,
    mark: (@Composable () -> Unit)? = null,
    subtitleColor: Color = Color.Unspecified,
) {
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    val texts: @Composable () -> Unit = {
        Text(title, style = DesignType.body.weight(FontWeight.Medium))
        Text(subtitle, style = DesignType.caption, color = subtitleColor.takeOrElse { grey })
    }
    val amounts: @Composable () -> Unit = {
        ShrinkingText(amount, DesignType.body.weight(FontWeight.SemiBold).mono, color = amountColor.readable())
        if (note != null) ShrinkingText(note, DesignType.caption, color = grey)
        mark?.invoke()
    }
    Row(
        modifier.fillMaxWidth().padding(vertical = 2.dp).semantics(mergeDescendants = true) {},
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        IconTile(symbol, color, size = 34.dp)
        if (isLargeType()) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) { texts(); amounts() }
        } else {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) { texts() }
            Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(2.dp)) { amounts() }
        }
    }
}

/** Filter als Kapsel: gewählt in der Akzentfarbe, sonst wie eine Karte. */
@Composable
fun FilterChip(
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    symbol: String? = null,
    accent: Color = MaterialTheme.colorScheme.primary,
) {
    Surface(
        selected = selected, onClick = onClick, modifier = modifier, shape = CircleShape,
        color = if (selected) accent else MaterialTheme.colorScheme.surfaceContainer,
        contentColor = if (selected) accent.onColor else MaterialTheme.colorScheme.onSurface,
    ) {
        Row(
            Modifier.padding(horizontal = 14.dp, vertical = 9.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            if (symbol != null) Icon(Icons2.of(symbol), null, Modifier.size(18.dp))
            Text(label, style = DesignType.subheadline.weight(FontWeight.SemiBold), maxLines = 1)
        }
    }
}

/** Kleines farbiges Etikett wie „PRO“; ohne Farbe in der Akzentfarbe. */
@Composable
fun StatusBadge(text: String, modifier: Modifier = Modifier, color: Color = Color.Unspecified) {
    val tint = color.takeOrElse { MaterialTheme.colorScheme.primary }
    Text(
        text, modifier.clip(CircleShape).background(tint.copy(alpha = 0.15f)).padding(horizontal = 8.dp, vertical = 3.dp),
        style = DesignType.caption.weight(FontWeight.Bold), color = tint.readable(), maxLines = 1,
    )
}

/** Kennzeichnung für Pro-Funktionen. */
@Composable
fun ProBadge() = StatusBadge("PRO")

/**
 * Großer Knopf: hervorgehoben in der Akzentfarbe, sonst in der Kartenfarbe. Auf einer Karte braucht der
 * zurückhaltende Knopf eine andere Fläche: `onCard = true`.
 */
@Composable
fun DesignButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    symbol: String? = null,
    prominent: Boolean = false,
    onCard: Boolean = false,
    enabled: Boolean = true,
) {
    val scheme = MaterialTheme.colorScheme
    val container = if (prominent) scheme.primary else if (onCard) scheme.surfaceVariant else scheme.surfaceContainer
    Button(
        onClick = onClick, modifier = modifier.heightIn(min = 50.dp), enabled = enabled, shape = CircleShape,
        colors = ButtonDefaults.buttonColors(containerColor = container, contentColor = if (prominent) scheme.onPrimary else scheme.onSurface),
        contentPadding = PaddingValues(horizontal = 20.dp, vertical = 12.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            if (symbol != null) Icon(Icons2.of(symbol), null, Modifier.size(20.dp))
            Text(text, style = DesignType.body.weight(FontWeight.Medium), textAlign = TextAlign.Center)
        }
    }
}

// MARK: - Ältere Bausteine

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

@Composable
fun Divider() = HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))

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

/** Karte der Übersicht: Titel mit Symbol, darunter die Zeilen. Mit `onOpen` führt der Kopf weiter. */
@Composable
fun OverviewCard(title: String, icon: ImageVector, onOpen: (() -> Unit)? = null, content: (@Composable ColumnScope.() -> Unit)? = null) {
    Card(outline = true) {
        Row(
            Modifier.fillMaxWidth().let { if (onOpen != null) it.clip(RoundedCornerShape(8.dp)).clickable(role = Role.Button, onClick = onOpen) else it },
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Icon(icon, null, tint = MaterialTheme.colorScheme.onSurface, modifier = Modifier.size(20.dp))
            Text(title, Modifier.weight(1f), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            if (onOpen != null) Chevron()
        }
        if (content != null) Column(Modifier.padding(top = 14.dp), verticalArrangement = Arrangement.spacedBy(14.dp), content = content)
    }
}

fun shortDay(date: java.time.LocalDate): String = Texts.formatter(R.string.shell_fmt_day_month_short).format(date)
