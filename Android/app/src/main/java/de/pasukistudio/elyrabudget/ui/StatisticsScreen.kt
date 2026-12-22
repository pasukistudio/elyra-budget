package de.pasukistudio.elyrabudget.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.PictureAsPdf
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.data.AnalyticsSummary
import de.pasukistudio.elyrabudget.data.AreaScope
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.TransactionCsv
import de.pasukistudio.elyrabudget.data.TransactionPdf
import java.time.YearMonth
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// MARK: - Statistiken

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SubScreen(title: String, onBack: () -> Unit, content: @Composable () -> Unit) {
    BackHandler(onBack = onBack)
    Scaffold(topBar = {
        TopAppBar(
            title = { Text(title) },
            navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.shell_back)) } },
        )
    }) { padding -> Box(Modifier.padding(padding).fillMaxSize()) { content() } }
}

@Composable
fun StatisticsScreen(vm: AppViewModel, snapshot: Snapshot, selected: String?, month: YearMonth, onMonth: (YearMonth) -> Unit, onBack: () -> Unit) {
    val pro by vm.isPro.collectAsState()
    SubScreen(stringResource(R.string.shell_statistics), onBack) {
        val content: @Composable () -> Unit = { StatisticsContent(vm, snapshot, selected, month, onMonth) }
        if (pro) content() else ProTeaser(
            vm, StatisticsTexts.TEASER_TITLE, StatisticsTexts.TEASER_MESSAGE, StatisticsTexts.TEASER_FEATURE, Modifier.fillMaxSize(),
        ) { content() }
    }
}

@Composable
private fun StatisticsContent(vm: AppViewModel, snapshot: Snapshot, selected: String?, month: YearMonth, onMonth: (YearMonth) -> Unit) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val currency = LocalCurrency.current
    var failure by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<String?>(null) }
    val households = snapshot.households.filter { !it.isArchived && AreaScope.contains(it, selected, currency) }
    val ids = households.map { it.id }.toSet()
    val inMonth = snapshot.transactions.filter { it.householdId in ids && YearMonth.from(it.date) == month }
    val summary = AnalyticsSummary.of(snapshot, inMonth)
    val roundedUp = RoundUpSavings.of(snapshot.transactions, month, selected)
    val largest = summary.categories.maxOfOrNull { it.amount.toDouble() } ?: 0.0

    Column(Modifier.fillMaxSize().verticalScroll(androidx.compose.foundation.rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
        MonthStrip(month, onMonth)
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Tile(stringResource(R.string.shell_expenses), money(summary.spent), Modifier.weight(1f), Ios.red())
                Tile(stringResource(R.string.shell_income), money(summary.income), Modifier.weight(1f), Ios.green())
            }
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Tile(stringResource(R.string.shell_refunds), money(summary.refunds), Modifier.weight(1f), androidx.compose.ui.graphics.Color(0xFF30B0C7))
                Tile(stringResource(R.string.shell_transactions), inMonth.size.toString(), Modifier.weight(1f), Ios.orange())
            }
            if (roundedUp.hasRoundedUp) {
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Tile(
                        StatisticsTexts.ROUND_UP_TITLE, money(roundedUp.month), Modifier.weight(1f),
                        androidx.compose.ui.graphics.Color(0xFF00C7BE),
                        detail = StatisticsTexts.roundUpSince(money(roundedUp.total)),
                    )
                    androidx.compose.foundation.layout.Spacer(Modifier.weight(1f))
                }
            }
        }
        Text(StatisticsTexts.footnote(roundedUp.hasRoundedUp), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        if (summary.categories.isNotEmpty()) {
            androidx.compose.foundation.layout.Column(
                Modifier.fillMaxWidth().clip(androidx.compose.foundation.shape.RoundedCornerShape(22.dp)).background(MaterialTheme.colorScheme.surfaceContainer).padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Text(stringResource(R.string.shell_expenses_by_budget), fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                for (category in summary.categories) {
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            Text(category.name, Modifier.weight(1f), maxLines = 1)
                            Text(money(category.amount), fontWeight = FontWeight.SemiBold)
                        }
                        Box(Modifier.fillMaxWidth().height(14.dp).clip(androidx.compose.foundation.shape.RoundedCornerShape(4.dp)).background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.06f))) {
                            Box(
                                Modifier.fillMaxWidth(barFraction(category.amount.toDouble(), largest)).height(14.dp)
                                    .clip(androidx.compose.foundation.shape.RoundedCornerShape(4.dp)).background(MaterialTheme.colorScheme.primary),
                            )
                        }
                    }
                }
            }
        }
        androidx.compose.material3.Button(
            onClick = {
                scope.launch {
                    val result = withContext(Dispatchers.IO) {
                        runCatching { TransactionPdf.render(inMonth, monthTitle(month), java.time.ZoneId.systemDefault(), currency) { snapshot.household(it)?.currency } }
                    }
                    result.onSuccess { bytes ->
                        runCatching { shareFile(context, TransactionCsv.fileName(month, "pdf"), bytes, "application/pdf") }
                            .onFailure { failure = StatisticsTexts.REPORT_ERROR }
                    }.onFailure { failure = StatisticsTexts.REPORT_ERROR }
                }
            },
            modifier = Modifier.fillMaxWidth(),
        ) {
            Icon(Icons.Filled.PictureAsPdf, null, Modifier.size(18.dp))
            Text("  ${StatisticsTexts.REPORT_BUTTON}")
        }
        androidx.compose.foundation.layout.Spacer(Modifier.height(barSpace))
    }
    failure?.let { message ->
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { failure = null }, title = { Text(StatisticsTexts.REPORT_ERROR_TITLE) }, text = { Text(message) },
            confirmButton = { TextButton(onClick = { failure = null }) { Text(stringResource(R.string.shell_ok)) } },
        )
    }
}

/** Kachel mit der Farbe der Kennzahl als zartem Hintergrund (`AnalyticsMetric`). */
@Composable
private fun Tile(title: String, value: String, modifier: Modifier, tint: androidx.compose.ui.graphics.Color, detail: String? = null) {
    Column(
        modifier.clip(androidx.compose.foundation.shape.RoundedCornerShape(18.dp)).background(tint.copy(alpha = 0.12f)).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        Text(title, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(value, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
        if (detail != null) Text(detail, fontSize = 11.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}
