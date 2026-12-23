package de.pasukistudio.elyrabudget.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.AnalyticsMonth
import de.pasukistudio.elyrabudget.data.AnalyticsSummary
import de.pasukistudio.elyrabudget.data.AreaScope
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.TransactionCsv
import de.pasukistudio.elyrabudget.data.TransactionPdf
import java.text.NumberFormat
import java.time.YearMonth
import java.time.ZoneId
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// MARK: - Statistik

/** Die Statistik eines Monats, aus der Übersicht geschoben. */
@Composable
fun StatisticsScreen(vm: AppViewModel, snapshot: Snapshot, selected: String?, month: YearMonth, onMonth: (YearMonth) -> Unit, onBack: () -> Unit) {
    BackHandler(onBack = onBack)
    val pro by vm.isPro.collectAsState()
    Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).statusBarsPadding()) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            RoundBarButton(stringResource(R.string.shell_back), onBack) { BarIcon("chevron.backward") }
            ShrinkingText(
                stringResource(R.string.overview_statistics), DesignType.headline, Modifier.weight(1f).semantics { heading() }, textAlign = TextAlign.Center,
            )
            Spacer(Modifier.size(44.dp))
        }
        Box(Modifier.weight(1f).fillMaxWidth()) {
            if (pro) StatisticsContent(snapshot, selected, month, onMonth)
            else ProTeaser(vm, StatisticsTexts.TEASER_TITLE, StatisticsTexts.TEASER_MESSAGE, StatisticsTexts.TEASER_FEATURE, Modifier.fillMaxSize()) {
                StatisticsContent(snapshot, selected, month, onMonth)
            }
        }
    }
}

@Composable
private fun StatisticsContent(snapshot: Snapshot, selected: String?, month: YearMonth, onMonth: (YearMonth) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val currency = LocalCurrency.current
    var failure by remember { mutableStateOf<String?>(null) }
    val inArea = remember(snapshot, selected, currency) {
        val ids = snapshot.households.filter { !it.isArchived && AreaScope.contains(it, selected, currency) }.map { it.id }.toSet()
        snapshot.transactions.filter { it.householdId in ids }
    }
    val inMonth = remember(inArea, month) { inArea.filter { YearMonth.from(it.date) == month } }
    val summary = remember(snapshot, inMonth) { AnalyticsSummary.of(snapshot, inMonth) }
    val history = remember(snapshot, inArea, month) { AnalyticsMonth.history(snapshot, inArea, month) }
    val roundedUp = remember(snapshot, month, selected) { RoundUpSavings.of(snapshot.transactions, month, selected) }

    fun share() {
        scope.launch {
            withContext(Dispatchers.IO) {
                runCatching { TransactionPdf.render(inMonth, monthTitle(month), ZoneId.systemDefault(), currency) { snapshot.household(it)?.currency } }
            }.mapCatching { shareFile(context, TransactionCsv.fileName(month, "pdf"), it, "application/pdf") }
                .onFailure { failure = StatisticsTexts.REPORT_ERROR }
        }
    }

    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp).designContentWidth(),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        MonthStrip(month, onMonth)
        Figures(summary, inMonth.size, roundedUp)
        Text(
            StatisticsTexts.footnote(roundedUp.hasRoundedUp), Modifier.padding(horizontal = 4.dp),
            style = DesignType.footnote, color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        HistoryCard(history)
        if (summary.categories.isNotEmpty()) DesignCard {
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Text(stringResource(R.string.shell_expenses_by_budget), Modifier.semantics { heading() }, style = DesignType.headline)
                SpendingDonut(
                    summary.categories.map { category ->
                        Spending(category.name, category.amount, category.colorHex?.let { itemColor(it) } ?: NeutralGray, category.iconName ?: "questionmark")
                    },
                    showsShare = true,
                )
            }
        }
        DesignButton(StatisticsTexts.REPORT_BUTTON, ::share, Modifier.fillMaxWidth(), symbol = "doc.richtext")
        Spacer(Modifier.height(barSpace))
    }
    failure?.let { message ->
        AlertDialog(
            onDismissRequest = { failure = null }, title = { Text(StatisticsTexts.REPORT_ERROR_TITLE) }, text = { Text(message) },
            confirmButton = { TextButton(onClick = { failure = null }) { Text(stringResource(R.string.shell_ok)) } },
        )
    }
}

private class Figure(val title: String, val value: String, val color: Color = Color.Unspecified, val detail: String? = null)

/** Kacheln in zwei Spalten, bei sehr großer Schrift in einer. */
@Composable
private fun Figures(summary: AnalyticsSummary, count: Int, roundedUp: RoundUpSavings) {
    val leftOver = summary.leftOver
    val figures = listOfNotNull(
        Figure(stringResource(R.string.shell_expenses), money(summary.spent)),
        Figure(stringResource(R.string.shell_income), money(summary.income), DesignColor.income),
        Figure(
            stringResource(R.string.overview_left_over), money(leftOver),
            if (leftOver.signum() > 0) DesignColor.income else if (leftOver.signum() < 0) DesignColor.over else Color.Unspecified,
        ),
        Figure(stringResource(R.string.shell_transactions), NumberFormat.getIntegerInstance(Texts.locale).format(count)),
        Figure(stringResource(R.string.shell_refunds), money(summary.refunds), DesignColor.refund),
        if (roundedUp.hasRoundedUp) {
            Figure(StatisticsTexts.ROUND_UP_TITLE, money(roundedUp.month), detail = StatisticsTexts.roundUpSince(money(roundedUp.total)))
        } else null,
    )
    val columns = if (isLargeType()) 1 else 2
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        for (row in figures.chunked(columns)) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                for (figure in row) DesignCard(Modifier.weight(1f), padding = 14.dp) {
                    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        StatValue(figure.title, figure.value, color = figure.color)
                        if (figure.detail != null) Text(figure.detail, style = DesignType.caption2, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
                repeat(columns - row.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

/** Vier Monate mit je zwei Balken. Die Sprachausgabe liest die Beträge aller Monate vor. */
@Composable
private fun HistoryCard(months: List<AnalyticsMonth>) {
    val title = stringResource(R.string.overview_income_and_expenses)
    val format = Texts.formatter(R.string.shell_fmt_month_short)
    val spoken = months.map { stringResource(R.string.overview_month_spoken, monthTitle(it.month), money(it.income), money(it.spent)) }
    val income = DesignColor.income
    DesignCard {
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Text(title, Modifier.semantics { heading() }, style = DesignType.headline)
            BarChart(
                months.map { BarGroup(format.format(it.month), listOf(ChartBar(it.income.toDouble(), income), ChartBar(it.spent.toDouble(), NeutralGray))) },
                height = 220.dp, description = spoken.joinToString(". "), barShare = 0.6f, corner = 3.dp, showsAxis = true,
            )
            ChartLegend(listOf(stringResource(R.string.shell_income) to income, stringResource(R.string.shell_expenses) to NeutralGray))
        }
    }
}
