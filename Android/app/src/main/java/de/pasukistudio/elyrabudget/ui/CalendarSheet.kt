package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.AreaScope
import de.pasukistudio.elyrabudget.data.DayBudget
import de.pasukistudio.elyrabudget.data.Snapshot
import java.math.BigDecimal
import java.text.NumberFormat
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.YearMonth
import java.time.format.TextStyle
import java.time.temporal.WeekFields

// MARK: - Regeln

internal object CalendarGrid {
    /** Die Wochentage in der Reihenfolge der Spalten. */
    fun weekdays(first: DayOfWeek): List<DayOfWeek> = (0L..6L).map(first::plus)

    /** Leere Felder vor dem Ersten. */
    fun blanks(month: YearMonth, first: DayOfWeek): Int = (month.atDay(1).dayOfWeek.value - first.value + 7) % 7

    /** Ausgaben eines Tages ohne Nachkommastellen, ohne Währung. */
    fun number(value: BigDecimal): String = NumberFormat.getIntegerInstance(Texts.locale).format(value)

    fun isOver(day: DayBudget.Day, figures: DayBudget): Boolean = figures.limit.signum() > 0 && day.variable > figures.allowance

    /** Was TalkBack zu einem Tag vorliest; leer ohne Buchungen. */
    fun summary(day: DayBudget.Day, over: Boolean, format: (BigDecimal) -> String): String =
        if (day.bookingCount == 0) "" else listOfNotNull(
            Texts.s(R.string.transactions_day_spent, format(day.spent)),
            if (day.income.signum() > 0) Texts.s(R.string.transactions_day_received, format(day.income)) else null,
            if (over) Texts.s(R.string.transactions_day_over) else null,
        ).joinToString(", ")
}

// MARK: - Blatt

/** Ein Monat mit den Ausgaben je Tag; ein Tipp wählt den Tag. Tage über dem Tagesbudget sind getönt. */
@Composable
fun CalendarSheet(
    snapshot: Snapshot, selected: String?, shownMonth: YearMonth, selectedDay: LocalDate?,
    onDay: (LocalDate?) -> Unit, onMonth: (YearMonth) -> Unit, onClose: () -> Unit,
) {
    // Der gezeigte Monat; die Liste dahinter ändert sich erst mit der Wahl.
    var month by rememberSaveable { mutableStateOf(selectedDay?.let(YearMonth::from) ?: shownMonth) }
    var picking by rememberSaveable { mutableStateOf(false) }
    val currency = LocalCurrency.current
    val figures = remember(snapshot, selected, month, currency) {
        val areas = snapshot.households.filter { !it.isArchived && AreaScope.contains(it, selected, currency) }
        val limit = areas.fold(BigDecimal.ZERO) { sum, area -> sum + snapshot.effectiveMonthlyBudget(area, month) }
        DayBudget.of(snapshot, areas.map { it.id }.toSet(), month, limit)
    }
    AppSheet(onClose, full = true) { dismiss ->
        SheetHeader(stringResource(R.string.transactions_choose_date), dismiss, closeTitle = stringResource(R.string.shell_close))
        Column(
            Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 32.dp).designContentWidth(),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            DesignCard(Modifier.monthSwipe { month = month.plusMonths(it.toLong()) }, padding = 12.dp) {
                MonthHeader(month, { month = month.plusMonths(it) }, { picking = true })
                DayGrid(figures, selectedDay) { onDay(it); dismiss() }
                Text(
                    legend(figures, currency), Modifier.fillMaxWidth().padding(top = 12.dp), style = DesignType.caption,
                    color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center,
                )
            }
            AdaptiveStack {
                DesignButton(stringResource(R.string.shell_today), { onDay(LocalDate.now()); dismiss() }, Modifier.fill())
                DesignButton(stringResource(R.string.transactions_whole_month), { onDay(null); onMonth(month); dismiss() }, Modifier.fill())
            }
        }
    }
    if (picking) MonthGridSheet(month, { month = it }) { picking = false }
}

@Composable
private fun legend(figures: DayBudget, currency: String): String {
    val marks = if (isLargeType()) stringResource(R.string.transactions_legend_large) else stringResource(R.string.transactions_legend, currency)
    return if (figures.limit.signum() > 0) "$marks · ${stringResource(R.string.transactions_legend_tinted)}" else marks
}

@Composable
private fun MonthHeader(month: YearMonth, onTurn: (Long) -> Unit, onPick: () -> Unit) {
    val hint = stringResource(R.string.shell_choose_month)
    Row(Modifier.fillMaxWidth().padding(bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        TurnButton("chevron.left", stringResource(R.string.shell_previous_month)) { onTurn(-1) }
        Box(
            Modifier.weight(1f).heightIn(min = 48.dp).clip(CircleShape).clickable(onClickLabel = hint, role = Role.Button, onClick = onPick)
                .semantics { heading() },
            contentAlignment = Alignment.Center,
        ) { ShrinkingText(monthTitle(month), DesignType.headline) }
        TurnButton("chevron.right", stringResource(R.string.shell_next_month)) { onTurn(1) }
    }
}

@Composable
private fun TurnButton(symbol: String, title: String, onClick: () -> Unit) {
    Box(Modifier.size(48.dp).clip(CircleShape).clickable(role = Role.Button, onClick = onClick), contentAlignment = Alignment.Center) {
        Icon(Icons2.of(symbol), title, Modifier.size(26.dp), tint = MaterialTheme.colorScheme.primary)
    }
}

// MARK: - Raster

@Composable
private fun DayGrid(figures: DayBudget, selectedDay: LocalDate?, onPick: (LocalDate) -> Unit) {
    val firstDay = WeekFields.of(Texts.locale).firstDayOfWeek
    val today = LocalDate.now()
    val showsNumbers = !isLargeType()
    val density = LocalDensity.current
    // Sieben Spalten: Die Schrift im Raster wächst nur begrenzt.
    CompositionLocalProvider(LocalDensity provides Density(density.density, density.fontScale.coerceAtMost(1.25f))) {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(Modifier.clearAndSetSemantics {}, horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                for (day in CalendarGrid.weekdays(firstDay)) Text(
                    day.getDisplayName(TextStyle.SHORT_STANDALONE, Texts.locale), Modifier.weight(1f), maxLines = 1, textAlign = TextAlign.Center,
                    style = DesignType.caption.copy(fontWeight = FontWeight.SemiBold), color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            val cells = List(CalendarGrid.blanks(figures.month, firstDay)) { null } + (1..figures.dayCount).map(figures.month::atDay)
            for (week in cells.chunked(7)) Row(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                for (index in 0 until 7) {
                    val date = week.getOrNull(index)
                    if (date == null) Box(Modifier.weight(1f))
                    else DayCell(date, figures, date == selectedDay, date == today, showsNumbers, Modifier.weight(1f)) { onPick(date) }
                }
            }
        }
    }
}

@Composable
private fun DayCell(
    date: LocalDate, figures: DayBudget, selected: Boolean, today: Boolean, showsNumbers: Boolean, modifier: Modifier, onClick: () -> Unit,
) {
    val accent = MaterialTheme.colorScheme.primary
    val day = figures.day(date)
    val over = CalendarGrid.isOver(day, figures)
    val shape = RoundedCornerShape(12.dp)
    val small = if (selected) accent.onColor else MaterialTheme.colorScheme.onSurfaceVariant
    val spoken = dayText(date)
    val summary = CalendarGrid.summary(day, over, ::money)
    Column(
        modifier.heightIn(min = 48.dp).clip(shape)
            .background(if (selected) accent else if (over) DesignColor.over.copy(alpha = 0.16f) else Color.Transparent)
            .let { if (today && !selected) it.border(2.dp, accent, shape) else it }
            .selectable(selected, role = Role.Button, onClick = onClick)
            .semantics(mergeDescendants = true) { contentDescription = spoken; if (summary.isNotEmpty()) stateDescription = summary },
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp, Alignment.CenterVertically),
    ) {
        // Die Teile sagt schon die Zelle.
        ShrinkingText(
            date.dayOfMonth.toString(), DesignType.callout.mono.copy(fontWeight = if (today || selected) FontWeight.Bold else FontWeight.Normal),
            Modifier.clearAndSetSemantics {},
            color = if (selected) accent.onColor else if (today) accent.readable() else MaterialTheme.colorScheme.onSurface,
        )
        Box(Modifier.heightIn(min = 16.dp).clearAndSetSemantics {}, contentAlignment = Alignment.Center) {
            if (day.spent.signum() > 0 && showsNumbers) ShrinkingText(CalendarGrid.number(day.spent), DesignType.caption2.mono, color = small)
            else if (day.bookingCount > 0) Box(Modifier.size(6.dp).background(small, CircleShape))
        }
    }
}
