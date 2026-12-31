package de.pasukistudio.elyrabudget.ui

import android.content.Context
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.Currencies
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.data.TransactionType
import java.io.File
import java.math.BigDecimal
import java.time.LocalDate
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Was sich neu anlegen lässt, in der Reihenfolge der Kacheln. */
enum class CaptureChoice(@StringRes val titleRes: Int, @StringRes val subtitleRes: Int, val symbol: String) {
    EXPENSE(R.string.shell_capture_expense, R.string.shell_capture_expense_hint, "arrow.up.right"),
    INCOME(R.string.shell_capture_income, R.string.shell_capture_income_hint, "arrow.down.left"),
    BUDGET(R.string.shell_budget, R.string.shell_capture_budget_hint, "chart.pie.fill"),
    FIXED_COST(R.string.shell_capture_fixed, R.string.shell_capture_fixed_hint, "calendar.badge.clock"),
    SAVINGS_GOAL(R.string.shell_goal, R.string.shell_capture_goal_hint, "target"),
    RESERVE(R.string.shell_free_reserve, R.string.shell_capture_reserve_hint, "tray.full.fill");

    /** Der Editor zur Kachel. Der gewählte Tag gilt nur für Buchungen. */
    fun editor(household: String?, day: LocalDate? = null): Editor = when (this) {
        EXPENSE -> Editor.Transaction(null, household, day = day)
        INCOME -> Editor.Transaction(null, household, type = TransactionType.INCOME, day = day)
        BUDGET -> Editor.BudgetItem(null, household)
        FIXED_COST -> Editor.Fixed(null, household)
        SAVINGS_GOAL -> Editor.Saving(null, household)
        RESERVE -> Editor.Saving(null, household, asReserve = true)
    }

    val color: Color
        @Composable get() = when (this) {
            EXPENSE -> Color(0xFF8E8E93)
            INCOME -> DesignColor.income
            BUDGET -> MaterialTheme.colorScheme.primary
            FIXED_COST -> DesignColor.fixedCost
            SAVINGS_GOAL, RESERVE -> DesignColor.saving
        }
}

/** Beträge für eine schnelle Ausgabe, in der Währung des Bereichs. */
internal object QuickAmounts {
    val values = listOf(5, 10, 20, 50)
    fun title(value: Int, currency: String): String = Currencies.formatWhole(BigDecimal(value), currency)
}

/** Wochentag, Tag und Monat; das Jahr nur, wenn es nicht das laufende ist (wie `DayText` auf iOS). */
internal fun dayText(date: LocalDate, today: LocalDate = LocalDate.now()): String =
    Texts.formatter(if (date.year == today.year) R.string.shell_fmt_weekday_date else R.string.shell_fmt_weekday_date_year).format(date)

/**
 * Gesetzt für einen Editor, der aus „Erfassen“ kommt: Schließen ohne Speichern führt damit zu den Kacheln zurück,
 * Speichern schließt alles.
 */
val LocalCaptureBack = staticCompositionLocalOf<(() -> Unit)?> { null }

/** Alles Neue beginnt hier: Kacheln, schnelle Beträge und „Beleg scannen“. */
@Composable
fun CaptureSheet(vm: AppViewModel, area: Household?, day: LocalDate?, scanning: Boolean = false, onOpen: (Editor) -> Unit, onClose: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val pro by vm.isPro.collectAsState()
    val currency = area?.currency ?: LocalCurrency.current
    fun openWith(receipt: ByteArray?) {
        if (receipt != null) onOpen(Editor.Transaction(null, area?.id, day = day, receipt = receipt))
    }

    // Überlebt, dass das System die App während der Aufnahme beendet.
    var photo by rememberSaveable { mutableStateOf<String?>(null) }
    val camera = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture()) { taken ->
        val file = photo?.let(::File)
        photo = null
        if (file != null) scope.launch {
            val data = withContext(Dispatchers.IO) {
                (if (taken) runCatching { file.readBytes() }.getOrNull() else null).also { file.delete() }
            }
            openWith(data?.takeIf { it.isNotEmpty() })
        }
    }
    val gallery = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri: Uri? ->
        if (uri != null) scope.launch {
            openWith(withContext(Dispatchers.IO) { runCatching { context.contentResolver.openInputStream(uri)?.use { it.readBytes() } }.getOrNull() })
        }
    }
    fun scan() = vm.requirePro(ReceiptTexts.PRO_FEATURE) {
        val file = newPhotoFile(context)
        val started = hasCamera(context) && runCatching {
            photo = file.path
            camera.launch(FileProvider.getUriForFile(context, context.packageName + ".files", file))
        }.isSuccess
        if (!started) {
            photo = null
            gallery.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
        }
    }

    // Über die Verknüpfung „Beleg scannen“ geht es gleich zur Kamera, einmal je Öffnen.
    var toScan by rememberSaveable { mutableStateOf(scanning) }
    LaunchedEffect(Unit) { if (toScan) { toScan = false; scan() } }

    AppSheet(onClose, full = true) { dismiss ->
        SheetHeader(stringResource(R.string.shell_capture), dismiss, closeTitle = stringResource(R.string.shell_cancel))
        Column(
            Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(16.dp).designContentWidth(),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            if (area != null) {
                Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                    HintLine(area.iconName, stringResource(R.string.shell_capture_area, area.name, currency))
                }
            }
            if (day != null) HintLine("calendar", stringResource(R.string.shell_capture_day, dayText(day)))
            Tiles { onOpen(it.editor(area?.id, day)) }
            QuickAmountRow(currency) { onOpen(Editor.Transaction(null, area?.id, amount = BigDecimal(it), day = day)) }
            ScanCard(pro, ::scan)
        }
    }
}

internal fun hasCamera(context: Context) =
    context.packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_CAMERA_ANY)

private fun newPhotoFile(context: Context): File =
    File(File(context.cacheDir, "camera").apply { mkdirs() }, "${UUID.randomUUID()}.jpg")

@Composable
private fun HintLine(symbol: String, text: String) {
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(Icons2.of(symbol), null, Modifier.size(20.dp), tint = grey)
        Text(text, style = DesignType.subheadline, color = grey)
    }
}

@Composable
private fun ColumnScope.Tiles(onChoose: (CaptureChoice) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        for (row in CaptureChoice.entries.chunked(if (isLargeType()) 1 else 2)) {
            Row(Modifier.height(IntrinsicSize.Max), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                for (choice in row) Tile(choice, Modifier.weight(1f).fillMaxHeight()) { onChoose(choice) }
            }
        }
    }
}

@Composable
private fun Tile(choice: CaptureChoice, modifier: Modifier, onClick: () -> Unit) {
    Surface(onClick = onClick, shape = RoundedCornerShape(22.dp), color = MaterialTheme.colorScheme.surfaceContainer, modifier = modifier) {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            IconTile(choice.symbol, choice.color, size = 38.dp)
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(stringResource(choice.titleRes), style = DesignType.headline)
                Text(stringResource(choice.subtitleRes), style = DesignType.caption, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

@Composable
private fun QuickAmountRow(currency: String, onChoose: (Int) -> Unit) {
    val accent = MaterialTheme.colorScheme.primary
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        SectionTitle(stringResource(R.string.shell_quick_add))
        for (row in QuickAmounts.values.chunked(if (isLargeType()) 2 else 4)) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for (value in row) {
                    val title = QuickAmounts.title(value, currency)
                    val spoken = stringResource(R.string.shell_quick_expense, title)
                    Surface(
                        onClick = { onChoose(value) }, shape = CircleShape, color = MaterialTheme.colorScheme.surfaceContainer,
                        modifier = Modifier.weight(1f).semantics { contentDescription = spoken },
                    ) {
                        Box(Modifier.heightIn(min = 48.dp).padding(horizontal = 6.dp), contentAlignment = Alignment.Center) {
                            ShrinkingText(title, DesignType.subheadline.mono.copy(fontWeight = FontWeight.SemiBold), color = accent.readable())
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ScanCard(pro: Boolean, onClick: () -> Unit) {
    DesignCard(padding = 14.dp, onClick = onClick) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            IconTile("doc.viewfinder", Color(0xFF8E8E93), size = 38.dp)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(stringResource(R.string.shell_scan_receipt), style = DesignType.headline)
                Text(stringResource(R.string.shell_scan_receipt_hint), style = DesignType.caption, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (!pro) ProBadge()
            Chevron()
        }
    }
}
