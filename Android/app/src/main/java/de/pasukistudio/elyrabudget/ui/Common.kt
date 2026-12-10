@file:OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
package de.pasukistudio.elyrabudget.ui

import androidx.compose.ui.res.stringResource
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts

import androidx.compose.ui.unit.sp
import androidx.compose.runtime.collectAsState
import androidx.compose.material.icons.filled.Autorenew
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material.icons.filled.Receipt
import androidx.compose.material.icons.filled.TwoWheeler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Archive
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.data.Currencies
import java.math.BigDecimal
import java.text.NumberFormat
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale

// MARK: - Formate

// Als Zustand, damit jede Ansicht, die `money` aufruft, beim Bereichswechsel neu zeichnet.
private var currencyCode by androidx.compose.runtime.mutableStateOf(Currencies.DEFAULT)

/** Stellt die Währung für alle Beträge um: die des gewählten Bereichs. */
fun setCurrency(code: String) {
    currencyCode = Currencies.valid(code) ?: Currencies.DEFAULT
}

fun money(value: BigDecimal): String = Currencies.format(value, currencyCode)

/** Ein Betrag in der Währung des Bereichs, in dem gerade ein Editor offen ist (`LocalCurrency`). */
@androidx.compose.runtime.Composable
@androidx.compose.runtime.ReadOnlyComposable
fun areaMoney(value: BigDecimal): String = Currencies.format(value, LocalCurrency.current)

// Wie iOS (mittleres Datumsformat): „1. Sept. 2027“ auf Deutsch, „Sep 1, 2027“ auf Englisch.
fun day(date: LocalDate): String = Texts.formatter(R.string.shell_fmt_day_year).format(date)

fun monthTitle(month: YearMonth): String = Texts.formatter(R.string.shell_fmt_month_year).format(month)

/** Das Dezimalzeichen der App-Sprache: Komma auf Deutsch, Punkt auf Englisch. */
private val decimalSeparator: Char get() = java.text.DecimalFormatSymbols.getInstance(Texts.locale).decimalSeparator

/** Eine Zahl aus einem Textfeld; Komma und Punkt gelten beide. */
fun parseAmount(text: String): BigDecimal? =
    text.trim().replace(" ", "").replace(',', '.').takeIf { it.isNotEmpty() }?.toBigDecimalOrNull()

fun plain(value: BigDecimal): String = value.stripTrailingZeros().toPlainString().replace('.', decimalSeparator)

/** Ein Betrag zum Bearbeiten: immer zwei Nachkommastellen mit Dezimalzeichen der Sprache („48,60“ / „48.60“), wie in der iOS-App. */
fun amountText(value: BigDecimal): String = value.setScale(2, java.math.RoundingMode.HALF_UP).toPlainString().replace('.', decimalSeparator)

/** Beim Tippen zählen Komma und Punkt als das Dezimalzeichen der Sprache, damit das Feld nur eines zeigt. */
fun normalizeAmountInput(text: String): String = text.replace(if (decimalSeparator == ',') '.' else ',', decimalSeparator)

/** Anteil in ganzen Prozent, gerundet statt abgeschnitten. */
fun percentOf(part: Double, total: Double): Int = if (total <= 0.0) 0 else Math.round(part / total * 100).toInt()

/** „% verwendet“ einer Budgetkarte: von 0 bis 100, auch bei Überziehung oder Rückerstattung. */
fun usedPercent(usage: BigDecimal, limit: BigDecimal): Int =
    if (limit.signum() <= 0) 0 else percentOf(usage.toDouble(), limit.toDouble()).coerceIn(0, 100)

// MARK: - Symbole

private fun filledIcon(name: String, evenOdd: Boolean = false, path: androidx.compose.ui.graphics.vector.PathBuilder.() -> Unit): ImageVector =
    ImageVector.Builder(name, 24.dp, 24.dp, 24f, 24f).apply {
        addPath(
            pathData = androidx.compose.ui.graphics.vector.PathBuilder().apply(path).nodes,
            pathFillType = if (evenOdd) androidx.compose.ui.graphics.PathFillType.EvenOdd else androidx.compose.ui.graphics.PathFillType.NonZero,
            fill = androidx.compose.ui.graphics.SolidColor(Color.Black),
        )
    }.build()

/** T-Shirt wie `tshirt.fill`; Material hat nur einen Kleiderbügel. */
private val TShirtIcon = filledIcon("tshirt") {
    moveTo(16.5f, 3f); lineTo(21.5f, 5.5f); lineTo(19.5f, 10f); lineTo(17f, 9f); lineTo(17f, 21f); lineTo(7f, 21f); lineTo(7f, 9f)
    lineTo(4.5f, 10f); lineTo(2.5f, 5.5f); lineTo(7.5f, 3f)
    curveTo(8.2f, 4.7f, 9.9f, 5.5f, 12f, 5.5f); curveTo(14.1f, 5.5f, 15.8f, 4.7f, 16.5f, 3f); close()
}

/** Brille wie `eyeglasses`: zwei Ringe mit Steg und Bügeln. */
private val EyeglassesIcon = filledIcon("eyeglasses", evenOdd = true) {
    for (cx in listOf(6.5f, 17.5f)) {
        moveTo(cx, 10f); arcToRelative(4f, 4f, 0f, true, false, 0f, 8f); arcToRelative(4f, 4f, 0f, true, false, 0f, -8f); close()
        moveTo(cx, 11.5f); arcToRelative(2.5f, 2.5f, 0f, true, true, 0f, 5f); arcToRelative(2.5f, 2.5f, 0f, true, true, 0f, -5f); close()
    }
    moveTo(10.2f, 13f); lineTo(13.8f, 13f); lineTo(13.8f, 14.4f); lineTo(10.2f, 14.4f); close()
    moveTo(2.5f, 13.2f); lineTo(1f, 8f); lineTo(2.4f, 7.6f); lineTo(3.9f, 12.8f); close()
    moveTo(21.5f, 13.2f); lineTo(23f, 8f); lineTo(21.6f, 7.6f); lineTo(20.1f, 12.8f); close()
}

/** SF-Symbol-Namen aus der iOS-App, soweit sie hier eine Entsprechung haben. */
object Icons2 {
    val map: Map<String, ImageVector> = linkedMapOf(
        "cart.fill" to Icons.Filled.ShoppingCart,
        "bag.fill" to Icons.Filled.ShoppingBag,
        "tshirt.fill" to TShirtIcon,
        "fork.knife" to Icons.Filled.Restaurant,
        "cup.and.saucer.fill" to Icons.Filled.Coffee,
        "house.fill" to Icons.Filled.Home,
        "bolt.fill" to Icons.Filled.Bolt,
        "car.fill" to Icons.Filled.DirectionsCar,
        "fuelpump.fill" to Icons.Filled.LocalGasStation,
        "tram.fill" to Icons.Filled.Train,
        "airplane" to Icons.Filled.Flight,
        "bicycle" to Icons.Filled.PedalBike,
        "heart.fill" to Icons.Filled.Favorite,
        "cross.case.fill" to Icons.Filled.MedicalServices,
        "pills.fill" to Icons.Filled.Medication,
        "figure.run" to Icons.Filled.DirectionsRun,
        "gamecontroller.fill" to Icons.Filled.SportsEsports,
        "film.fill" to Icons.Filled.Movie,
        "music.note" to Icons.Filled.MusicNote,
        "book.fill" to Icons.Filled.MenuBook,
        "graduationcap.fill" to Icons.Filled.School,
        "gift.fill" to Icons.Filled.Redeem,
        "pawprint.fill" to Icons.Filled.Pets,
        "leaf.fill" to Icons.Filled.Eco,
        "wifi" to Icons.Filled.Wifi,
        "iphone" to Icons.Filled.PhoneAndroid,
        "tv.fill" to Icons.Filled.Tv,
        "wrench.fill" to Icons.Filled.Build,
        "scissors" to Icons.Filled.ContentCut,
        "banknote" to Icons.Filled.Payments,
        "creditcard.fill" to Icons.Filled.CreditCard,
        "building.columns.fill" to Icons.Filled.AccountBalance,
        "star.fill" to Icons.Filled.Star,
        "person.fill" to Icons.Filled.Person,
        "person.2.fill" to Icons.Filled.Group,
        "briefcase.fill" to Icons.Filled.Work,
        "beach.umbrella.fill" to Icons.Filled.BeachAccess,
        "shield.fill" to Icons.Filled.Shield,
        "ellipsis.circle.fill" to Icons.Filled.MoreHoriz,
        "motorcycle.fill" to Icons.Filled.TwoWheeler,
        "receipt.fill" to Icons.Filled.Receipt,
        "eyeglasses" to EyeglassesIcon,
    )

    /** Die häufigen Budget-Symbole der iOS-App, in deren Reihenfolge. */
    val budgetFeatured = listOf("cart.fill", "tshirt.fill", "bag.fill", "house.fill", "car.fill", "motorcycle.fill", "fuelpump.fill", "fork.knife", "receipt.fill", "gamecontroller.fill", "airplane", "cross.case.fill", "eyeglasses", "music.note", "scissors", "pawprint.fill", "gift.fill")

    /** Symbole für Einführung und Hinweise, nicht zur Auswahl. */
    private val extra: Map<String, ImageVector> = mapOf(
        "chart.pie.fill" to Icons.Filled.PieChart,
        "square.grid.2x2.fill" to Icons.Filled.Dashboard,
        "sparkles" to Icons.Filled.AutoAwesome,
        "checkmark" to Icons.Filled.Check,
        "plus" to Icons.Filled.Add,
        "hand.tap.fill" to Icons.Filled.TouchApp,
        "bell.fill" to Icons.Filled.Notifications,
        "person.crop.circle.fill" to Icons.Filled.AccountCircle,
        "calendar" to Icons.Filled.CalendarMonth,
        "square.grid.2x2" to Icons.Filled.Dashboard,
        "tray" to Icons.Filled.Inbox,
        "arrow.up.arrow.down" to Icons.Filled.SwapVert,
        "arrow.up.right" to Icons.Filled.NorthEast,
        "arrow.down.left" to Icons.Filled.SouthWest,
        "arrow.uturn.backward" to Icons.Filled.Undo,
        "list.bullet.rectangle" to Icons.Filled.ListAlt,
        "person.2" to Icons.Filled.Group,
        "arrow.triangle.2.circlepath" to Icons.Filled.Autorenew,
        "paperclip" to Icons.Filled.AttachFile,
        "camera" to Icons.Filled.PhotoCamera,
        "folder" to Icons.Filled.Folder,
        "photo.on.rectangle" to Icons.Filled.PhotoLibrary,
        // Namen aus dem Symbolvorrat der iPhone-App, die Android sonst nicht kennt.
        "banknote.fill" to Icons.Filled.Payments,
        "eurosign.circle.fill" to Icons.Filled.EuroSymbol,
        "target" to Icons.Filled.GpsFixed,
        "chart.line.uptrend.xyaxis" to Icons.Filled.TrendingUp,
        "laptopcomputer" to Icons.Filled.Laptop,
        "sofa.fill" to Icons.Filled.Weekend,
        "figure.2.and.child.holdinghands" to Icons.Filled.FamilyRestroom,
    )

    fun of(name: String): ImageVector = map[name] ?: extra[name] ?: Icons.Filled.Category
}

/** Symbol in einem farbigen Kreis. */
@Composable
fun IconBadge(icon: String, colorHex: String, size: Int = 40) {
    val color = hex(colorHex)
    Box(
        Modifier.size(size.dp).clip(RoundedCornerShape((size * 0.26f).dp)).background(color.copy(alpha = 0.15f)),
        contentAlignment = Alignment.Center,
    ) {
        Icon(Icons2.of(icon), contentDescription = null, tint = color, modifier = Modifier.size((size * 0.55).dp))
    }
}

// MARK: - Bausteine

@Composable
fun Section(title: String, modifier: Modifier = Modifier, trailing: @Composable () -> Unit = {}, content: @Composable () -> Unit) {
    Column(modifier.fillMaxWidth().padding(top = 12.dp, start = 16.dp, end = 16.dp)) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 2.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            trailing()
        }
        Card(padding = 0.dp) { content() }
    }
}

@Composable
fun ListRow(
    icon: String,
    colorHex: String,
    title: String,
    subtitle: String? = null,
    trailing: String? = null,
    trailingColor: Color = Color.Unspecified,
    onLongClick: (() -> Unit)? = null,
    onClick: (() -> Unit)? = null,
) {
    Row(
        Modifier.fillMaxWidth().let {
            if (onClick != null) it.combinedClickable(onLongClick = onLongClick, onClick = onClick) else it
        }
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        IconBadge(icon, colorHex)
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.bodyLarge, maxLines = 1)
            if (subtitle != null) {
                Text(subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
            }
        }
        if (trailing != null) Text(trailing, style = MaterialTheme.typography.bodyLarge, color = trailingColor)
    }
}

@Composable
fun StatusBar(progress: Double, orangeFrom: Double, redFrom: Double, modifier: Modifier = Modifier) {
    val color = when {
        progress >= redFrom -> Ios.red()
        progress >= orangeFrom -> Ios.orange()
        else -> Ios.green()
    }
    Bar(progress, color, modifier)
}

@Composable
fun AmountField(label: String, value: String, onChange: (String) -> Unit, modifier: Modifier = Modifier) {
    OutlinedTextField(
        value = value,
        onValueChange = { text -> if (text.all { it.isDigit() || it == ',' || it == '.' }) onChange(normalizeAmountInput(text)) },
        label = { Text(label) },
        singleLine = true,
        keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(keyboardType = KeyboardType.Decimal),
        suffix = { Text(Currencies.symbol(LocalCurrency.current)) },
        modifier = modifier.fillMaxWidth(),
    )
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DateField(label: String, date: LocalDate, onChange: (LocalDate) -> Unit, modifier: Modifier = Modifier) {
    var open by remember { mutableStateOf(false) }
    Box(modifier.fillMaxWidth()) {
        OutlinedTextField(
            value = day(date),
            onValueChange = {},
            readOnly = true,
            label = { Text(label) },
            trailingIcon = { Icon(Icons.Outlined.CalendarMonth, contentDescription = null) },
            modifier = Modifier.fillMaxWidth(),
        )
        // Das Textfeld nimmt keine Klicks an; die Fläche darüber öffnet den Dialog.
        Box(Modifier.matchParentSize().clickable { open = true })
    }
    if (open) {
        val state = rememberDatePickerState(initialSelectedDateMillis = date.atStartOfDay().toInstant(ZoneOffset.UTC).toEpochMilli())
        DatePickerDialog(
            onDismissRequest = { open = false },
            confirmButton = {
                TextButton(onClick = {
                    state.selectedDateMillis?.let { onChange(Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate()) }
                    open = false
                }) { Text(stringResource(R.string.shell_ok)) }
            },
            dismissButton = { TextButton(onClick = { open = false }) { Text(stringResource(R.string.shell_cancel)) } },
        ) { DatePicker(state = state) }
    }
}

/** Das Blatt „Icon auswählen“ mit Suche, wie iOS `IconPickerView`: Ein Tipp wählt und schließt. */
@Composable
fun IconPickerSheet(selected: String, colorHex: String, onSelect: (String) -> Unit, onClose: () -> Unit) {
    var search by remember { mutableStateOf("") }
    androidx.compose.ui.window.Dialog(
        onDismissRequest = onClose,
        properties = androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth = false),
    ) {
        androidx.compose.material3.Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
            Column(Modifier.fillMaxSize().padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Box(Modifier.fillMaxWidth().padding(vertical = 8.dp), contentAlignment = Alignment.Center) {
                    Text(stringResource(R.string.shell_choose_icon), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                    BarPill(stringResource(R.string.shell_done), true, onClose, Modifier.align(Alignment.CenterEnd))
                }
                androidx.compose.material3.OutlinedTextField(
                    search, { search = it }, Modifier.fillMaxWidth(), singleLine = true,
                    placeholder = { Text(stringResource(R.string.shell_search_icons)) },
                )
                LazyVerticalGrid(
                    columns = GridCells.Adaptive(52.dp),
                    modifier = Modifier.fillMaxWidth().weight(1f),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    items(IconSearch.matching(search)) { name ->
                        val isSelected = name == selected
                        Box(
                            Modifier.size(52.dp).clip(RoundedCornerShape(12.dp))
                                .background(if (isSelected) hex(colorHex).copy(alpha = 0.3f) else MaterialTheme.colorScheme.surfaceVariant)
                                .clickable { onSelect(name); onClose() },
                            contentAlignment = Alignment.Center,
                        ) { Icon(Icons2.of(name), name, tint = if (isSelected) hex(colorHex) else MaterialTheme.colorScheme.onSurfaceVariant) }
                    }
                }
            }
        }
    }
}

@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
fun ColorPicker(selected: String, onSelect: (String) -> Unit) {
    val colors = listOf(Presets.BRAND_LIGHT) + Presets.all.map { it.second }
    androidx.compose.foundation.layout.FlowRow(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        for (value in colors) {
            val isSelected = value.equals(selected, ignoreCase = true)
            Box(
                Modifier.size(36.dp).clip(CircleShape).background(hex(value))
                    .let { if (isSelected) it.padding(0.dp) else it }
                    .clickable { onSelect(value) },
                contentAlignment = Alignment.Center,
            ) { if (isSelected) Icon(Icons.Filled.Check, null, tint = Color.White) }
        }
    }
}

/** Das Modell für Teile, die nur ein Composable-Baum erreicht, etwa die Pro-Sperre in den Editoren. */
val LocalAppVm = androidx.compose.runtime.staticCompositionLocalOf<de.pasukistudio.elyrabudget.AppViewModel?> { null }

/** Farbauswahl der Editoren wie iOS `PresetColorSelectionView`: Vorlagen und darunter „Eigene Farbe“ (Pro). */
@Composable
fun EditorColorPicker(selected: String, onSelect: (String) -> Unit) {
    val vm = LocalAppVm.current
    val pro by (vm?.isPro ?: kotlinx.coroutines.flow.MutableStateFlow(false)).collectAsState()
    var dialog by remember { mutableStateOf(false) }
    val customColorsFeature = stringResource(R.string.shell_custom_colors)
    val isPreset = Presets.all.any { it.second.equals(selected, true) } || selected.equals(Presets.BRAND_LIGHT, true)
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(stringResource(R.string.shell_icon_color), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        ColorPicker(selected, onSelect)
        androidx.compose.material3.HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))
        Row(
            Modifier.fillMaxWidth().heightIn(min = 44.dp).clickable { vm?.requirePro(customColorsFeature) { dialog = true } },
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Icon(Icons.Filled.Palette, null, tint = MaterialTheme.colorScheme.primary)
            Text(stringResource(R.string.shell_custom_color), Modifier.weight(1f))
            if (pro) {
                // Wie das Farbrad bei iOS: Regenbogenring, in der Mitte die gewählte Farbe.
                Box(
                    Modifier.size(28.dp).clip(CircleShape).background(
                        androidx.compose.ui.graphics.Brush.sweepGradient(listOf(Color.Red, Color.Yellow, Color.Green, Color.Cyan, Color.Blue, Color.Magenta, Color.Red)),
                    ),
                    contentAlignment = Alignment.Center,
                ) { Box(Modifier.size(18.dp).clip(CircleShape).background(if (isPreset) MaterialTheme.colorScheme.surface else hex(selected))) }
            } else {
                Text(
                    "PRO", fontSize = 12.sp, fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.clip(CircleShape).background(MaterialTheme.colorScheme.primary.copy(alpha = 0.15f)).padding(horizontal = 8.dp, vertical = 4.dp),
                )
                Icon(Icons.Filled.Lock, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
    if (dialog) CustomColorDialog(selected, { dialog = false }) { value -> dialog = false; onSelect(value) }
}

@Composable
fun EmptyHint(text: String) {
    Box(Modifier.fillMaxWidth().padding(32.dp), contentAlignment = Alignment.Center) {
        Text(text, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
    }
}

@Composable
fun Gap(height: Int = 8) = Spacer(Modifier.height(height.dp))

/** Ein Eintrag der Verwalten-Seite. */
data class ManageItem(val id: String, val name: String, val subtitle: String?, val icon: String, val colorHex: String)

/** Was das „…“-Menü einer Zeile der Verwalten-Seite tut, wie in der iOS-App. */
class ManageActions(
    val edit: (String) -> Unit,
    val archive: (String) -> Unit,
    val delete: (String) -> Unit,
    /** Titel und Text der Rückfrage vor dem Löschen. */
    val deleteQuestion: (ManageItem) -> Pair<String, String>,
)

/** Verwalten wie in der iOS-App: Seite mit Abschnitten, Reihenfolge per Pfeilen, „Fertig“ sichert. */
@androidx.compose.runtime.Composable
fun ManagePage(
    title: String,
    sections: List<Pair<String?, List<ManageItem>>>,
    emptyTitle: String,
    emptyText: String,
    onSave: (List<String>) -> Unit,
    onClose: () -> Unit,
    actions: ManageActions,
) {
    val orders = androidx.compose.runtime.remember { sections.map { s -> androidx.compose.runtime.mutableStateListOf(*s.second.toTypedArray()) } }
    androidx.compose.ui.window.Dialog(
        onDismissRequest = onClose,
        properties = androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
    ) {
        val window = (androidx.compose.ui.platform.LocalView.current.parent as? androidx.compose.ui.window.DialogWindowProvider)?.window
        val dark = LocalDark.current
        androidx.compose.runtime.SideEffect {
            window?.let { androidx.core.view.WindowCompat.getInsetsController(it, it.decorView).isAppearanceLightStatusBars = !dark }
        }
        var menuFor by remember { mutableStateOf<String?>(null) }
        var deleting by remember { mutableStateOf<ManageItem?>(null) }
        fun remove(id: String) = orders.forEach { order -> order.removeAll { it.id == id } }
        deleting?.let { item ->
            val (question, text) = actions.deleteQuestion(item)
            androidx.compose.material3.AlertDialog(
                onDismissRequest = { deleting = null }, title = { Text(question) }, text = { Text(text) },
                confirmButton = {
                    androidx.compose.material3.TextButton(onClick = { deleting = null; remove(item.id); actions.delete(item.id) }) {
                        Text(stringResource(R.string.shell_delete), color = MaterialTheme.colorScheme.error)
                    }
                },
                dismissButton = { androidx.compose.material3.TextButton(onClick = { deleting = null }) { Text(stringResource(R.string.shell_cancel)) } },
            )
        }
        androidx.compose.material3.Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
            Column(Modifier.fillMaxSize().statusBarsPadding()) {
                Box(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), contentAlignment = Alignment.Center) {
                    Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                    BarPill(stringResource(R.string.shell_done), true, { onSave(orders.flatMap { o -> o.map { it.id } }) }, Modifier.align(Alignment.CenterEnd))
                }
                Column(
                    Modifier.weight(1f).fillMaxWidth().verticalScroll(androidx.compose.foundation.rememberScrollState()).padding(horizontal = 17.dp).padding(top = 18.dp, bottom = 44.dp),
                    verticalArrangement = Arrangement.spacedBy(26.dp),
                ) {
                    if (orders.all { it.isEmpty() }) {
                        FormCard {
                            Column(Modifier.fillMaxWidth().padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                Text(emptyTitle, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                                Text(emptyText, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                            }
                        }
                    }
                    sections.forEachIndexed { sectionIndex, section ->
                        val order = orders[sectionIndex]
                        if (order.isNotEmpty()) FormSection(section.first) {
                            order.forEachIndexed { i, item ->
                                Row(
                                    Modifier.fillMaxWidth().heightIn(min = 68.dp).padding(horizontal = 17.dp, vertical = 8.dp),
                                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    IconBadge(item.icon, item.colorHex, 38)
                                    Column(Modifier.weight(1f)) {
                                        Text(item.name, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 1)
                                        if (item.subtitle != null) Text(item.subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                    }
                                    androidx.compose.material3.IconButton(enabled = i > 0, onClick = { val t = order[i]; order[i] = order[i - 1]; order[i - 1] = t }) {
                                        Icon(androidx.compose.material.icons.Icons.Filled.KeyboardArrowUp, stringResource(R.string.shell_move_up))
                                    }
                                    androidx.compose.material3.IconButton(enabled = i < order.lastIndex, onClick = { val t = order[i]; order[i] = order[i + 1]; order[i + 1] = t }) {
                                        Icon(androidx.compose.material.icons.Icons.Filled.KeyboardArrowDown, stringResource(R.string.shell_move_down))
                                    }
                                    Box {
                                        androidx.compose.material3.IconButton(onClick = { menuFor = item.id }) {
                                            Icon(Icons.Filled.MoreHoriz, stringResource(R.string.shell_actions_for, item.name))
                                        }
                                        androidx.compose.material3.DropdownMenu(expanded = menuFor == item.id, onDismissRequest = { menuFor = null }) {
                                            androidx.compose.material3.DropdownMenuItem(
                                                text = { Text(stringResource(R.string.shell_edit)) }, leadingIcon = { Icon(Icons.Filled.Edit, null) },
                                                // Die Seite schließt zuerst und sichert die Reihenfolge.
                                                onClick = { menuFor = null; onSave(orders.flatMap { o -> o.map { it.id } }); actions.edit(item.id) },
                                            )
                                            androidx.compose.material3.DropdownMenuItem(
                                                text = { Text(stringResource(R.string.shell_archive_action)) }, leadingIcon = { Icon(Icons.Filled.Archive, null) },
                                                onClick = { menuFor = null; remove(item.id); actions.archive(item.id) },
                                            )
                                            androidx.compose.material3.HorizontalDivider()
                                            androidx.compose.material3.DropdownMenuItem(
                                                text = { Text(stringResource(R.string.shell_delete), color = MaterialTheme.colorScheme.error) },
                                                leadingIcon = { Icon(Icons.Filled.Delete, null, tint = MaterialTheme.colorScheme.error) },
                                                onClick = { menuFor = null; deleting = item },
                                            )
                                        }
                                    }
                                }
                                if (i < order.lastIndex) FormDivider()
                            }
                        }
                    }
                }
            }
        }
    }
}

@androidx.compose.runtime.Composable
private fun Modifier.androidxVerticalScroll(): Modifier =
    this.then(Modifier.verticalScroll(androidx.compose.foundation.rememberScrollState()))
