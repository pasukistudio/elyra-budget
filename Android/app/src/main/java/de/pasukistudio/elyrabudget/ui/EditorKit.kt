package de.pasukistudio.elyrabudget.ui

import java.math.BigDecimal
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.ui.res.stringResource
import de.pasukistudio.elyrabudget.R
import androidx.compose.ui.focus.focusRequester
import de.pasukistudio.elyrabudget.data.AmountInputText
import de.pasukistudio.elyrabudget.data.SymbolStyle
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.UnfoldMore
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset

// MARK: - Editor-Bausteine wie in der iOS-App (Karten mit Radius 27, Kopfzeile mit X und Haken)

/** Die Seite eines Editors: oben der Blattkopf, darunter die Karten. */
@Composable
fun EditorPage(
    title: String,
    onClose: () -> Unit,
    onSave: () -> Unit,
    saveEnabled: Boolean,
    onDelete: (() -> Unit)? = null,
    deleteTitle: String = stringResource(R.string.editors_delete),
    deleteText: String = stringResource(R.string.editors_confirm_delete),
    busy: Boolean = false,
    saveTitle: String = stringResource(R.string.editors_save),
    /** Die Währung der Beträge im Editor: die des Bereichs, in dem er gerade steht. Ohne Angabe gilt die der Anzeige. */
    currency: String? = null,
    /** Eine Meldung, wenn Speichern nicht geht (etwa ein anderer Währungsbereich); der Editor bleibt offen. */
    problem: String? = null,
    onProblemDismissed: () -> Unit = {},
    /** Die Felder des Editors. Weichen sie von denen beim Öffnen ab, fragt Schließen erst nach (X und Zurück). */
    values: EditorValues? = null,
    content: @Composable () -> Unit,
) {
    var confirm by remember { mutableStateOf(false) }
    val opened = remember { values }
    var discarding by remember { mutableStateOf(false) }
    // Während gespeichert wird, schließt der Editor sich selbst.
    val captureBack = LocalCaptureBack.current
    val leave = captureBack ?: onClose
    val close = { if (!busy) { if (opened != values) discarding = true else leave() } }
    if (problem != null) {
        AlertDialog(
            onDismissRequest = onProblemDismissed,
            title = { Text(stringResource(R.string.editors_not_possible)) },
            text = { Text(problem) },
            confirmButton = { TextButton(onClick = onProblemDismissed) { Text(stringResource(R.string.editors_ok)) } },
        )
    }
    Dialog(onDismissRequest = close, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        val window = (androidx.compose.ui.platform.LocalView.current.parent as? androidx.compose.ui.window.DialogWindowProvider)?.window
        val dark = LocalDark.current
        androidx.compose.runtime.SideEffect {
            window?.let { androidx.core.view.WindowCompat.getInsetsController(it, it.decorView).isAppearanceLightStatusBars = !dark }
        }
        Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
            Column(Modifier.fillMaxSize().statusBarsPadding()) {
                SheetHeader(title, close, back = captureBack != null, onConfirm = onSave, confirmTitle = saveTitle, confirmEnabled = saveEnabled, busy = busy)
                Column(
                    Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 17.dp).padding(top = 18.dp, bottom = 44.dp),
                    verticalArrangement = Arrangement.spacedBy(26.dp),
                ) {
                    androidx.compose.runtime.CompositionLocalProvider(LocalCurrency provides (currency ?: LocalCurrency.current)) { content() }
                    if (onDelete != null) {
                        FormCard {
                            Text(deleteTitle, Modifier.fillMaxWidth().clickable { confirm = true }.padding(17.dp), color = Ios.red())
                        }
                    }
                }
            }
        }
    }
    if (discarding) DiscardDialog(onDiscard = { discarding = false; leave() }, onKeep = { discarding = false })
    if (confirm && onDelete != null) {
        AlertDialog(
            onDismissRequest = { confirm = false },
            title = { Text("$deleteTitle?") },
            text = { Text(deleteText) },
            confirmButton = { TextButton(onClick = { confirm = false; onDelete() }) { Text(stringResource(R.string.editors_delete), color = Ios.red()) } },
            dismissButton = { TextButton(onClick = { confirm = false }) { Text(stringResource(R.string.editors_cancel)) } },
        )
    }
}

/**
 * Kopf eines Blatts: X links, Titel in der Mitte, Haken rechts. Die Zeichen tragen ihre Wörter für die
 * Sprachausgabe; ohne `onConfirm` gibt es keinen Haken, ohne `onClose` kein X. Mit `back` steht links ein Pfeil
 * zurück statt des X, etwa für einen Editor aus „Erfassen“.
 */
@Composable
fun SheetHeader(
    title: String,
    onClose: (() -> Unit)?,
    modifier: Modifier = Modifier,
    closeTitle: String = stringResource(R.string.editors_cancel),
    back: Boolean = false,
    onConfirm: (() -> Unit)? = null,
    confirmTitle: String = stringResource(R.string.editors_save),
    confirmEnabled: Boolean = true,
    busy: Boolean = false,
    horizontal: Dp = 16.dp,
) {
    Row(
        modifier.fillMaxWidth().padding(horizontal = horizontal, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        when {
            onClose == null -> Spacer(Modifier.size(48.dp))
            back -> HeaderButton("chevron.backward", stringResource(R.string.shell_back), enabled = !busy, onClick = onClose)
            else -> HeaderButton("xmark", closeTitle, enabled = !busy, onClick = onClose)
        }
        ShrinkingText(
            title, DesignType.headline, Modifier.weight(1f).semantics { heading() }, textAlign = TextAlign.Center,
        )
        when {
            onConfirm == null -> Spacer(Modifier.size(48.dp))
            busy -> {
                val saving = stringResource(R.string.editors_saving)
                Box(Modifier.size(48.dp).semantics { contentDescription = saving }, contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 3.dp)
                }
            }
            else -> HeaderButton("checkmark", confirmTitle, enabled = confirmEnabled, prominent = true, onClick = onConfirm)
        }
    }
}

@Composable
private fun HeaderButton(symbol: String, title: String, enabled: Boolean, prominent: Boolean = false, onClick: () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val filled = prominent && enabled
    Surface(
        onClick = onClick, enabled = enabled, shape = CircleShape, color = if (filled) scheme.primary else scheme.surfaceContainer,
        shadowElevation = if (enabled) 2.dp else 0.dp, modifier = Modifier.size(48.dp).padding(2.dp),
    ) {
        Box(contentAlignment = Alignment.Center) {
            Icon(
                Icons2.of(symbol), title, modifier = Modifier.size(22.dp),
                tint = if (filled) scheme.onPrimary else scheme.onSurface.copy(alpha = if (enabled) 1f else 0.35f),
            )
        }
    }
}

/** Die Frage vor dem Schließen eines Editors mit Änderungen. */
@Composable
fun DiscardDialog(onDiscard: () -> Unit, onKeep: () -> Unit) {
    AlertDialog(
        onDismissRequest = onKeep,
        title = { Text(stringResource(R.string.design_discard_title)) },
        confirmButton = { TextButton(onClick = onDiscard) { Text(stringResource(R.string.design_discard), color = DesignColor.over.readable()) } },
        dismissButton = { TextButton(onClick = onKeep) { Text(stringResource(R.string.design_keep_editing)) } },
    )
}

/**
 * Die Felder eines Editors in einem Moment. Leerzeichen um einen Text werden nicht gespeichert, und ein leerer
 * Betrag ist so gut wie 0: Beides gilt nicht als Änderung.
 */
class EditorValues(vararg fields: Any?) {
    private val fields: List<Any> = fields.map { field ->
        when (field) {
            null -> ""
            is String -> field.trim()
            is BigDecimal -> if (field.signum() == 0) "" else field.stripTrailingZeros()
            else -> field
        }
    }

    override fun equals(other: Any?) = other is EditorValues && other.fields == fields
    override fun hashCode() = fields.hashCode()

    companion object {
        /** Ein getippter Betrag: als Zahl, wenn er lesbar ist, sonst so, wie er dasteht. */
        fun amount(text: String, value: BigDecimal? = parseAmount(text)): Any = value ?: text
    }
}

@Composable
fun BarPill(text: String, enabled: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier) {
    Surface(
        onClick = onClick, enabled = enabled, shape = CircleShape, color = MaterialTheme.colorScheme.surfaceContainer,
        shadowElevation = 3.dp, modifier = modifier.heightIn(min = 44.dp),
    ) {
        Box(Modifier.padding(horizontal = 20.dp), contentAlignment = Alignment.Center) {
            Text(
                text, style = MaterialTheme.typography.bodyLarge,
                color = if (enabled) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f),
            )
        }
    }
}

/** Überschrift eines Abschnitts wie in iOS-Formularen: klein, halbfett, grau. */
@Composable
fun FormHeader(title: String) =
    Text(title, Modifier.padding(horizontal = 4.dp), fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurfaceVariant)

@Composable
fun FormFooter(text: String) =
    Text(text, Modifier.padding(horizontal = 4.dp), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)

@Composable
fun FormCard(modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    Surface(shape = RoundedCornerShape(27.dp), color = MaterialTheme.colorScheme.surfaceContainer, modifier = modifier.fillMaxWidth()) {
        Column { content() }
    }
}

@Composable
fun FormDivider() = HorizontalDivider(Modifier.padding(horizontal = 17.dp), color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))

/** Zeile mit Beschriftung links und einem Wert rechts. */
@Composable
fun FormRow(label: String, onClick: (() -> Unit)? = null, value: @Composable () -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 56.dp).let { if (onClick != null) it.clickable(onClick = onClick) else it }.padding(horizontal = 17.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(label, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
        value()
    }
}

/** Textfeld ohne Rand in einer Karte. */
@Composable
fun FormTextField(value: String, onChange: (String) -> Unit, placeholder: String, modifier: Modifier = Modifier, singleLine: Boolean = true, minHeight: Int = 56, keyboardType: KeyboardType = KeyboardType.Text, autoCorrect: Boolean = true, autoFocus: Boolean = false) {
    val focus = remember { androidx.compose.ui.focus.FocusRequester() }
    if (autoFocus) androidx.compose.runtime.LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
    val style = MaterialTheme.typography.bodyLarge.copy(color = MaterialTheme.colorScheme.onSurface)
    Box(modifier.fillMaxWidth().heightIn(min = minHeight.dp).padding(horizontal = 17.dp, vertical = if (singleLine) 0.dp else 15.dp), contentAlignment = if (singleLine) Alignment.CenterStart else Alignment.TopStart) {
        if (value.isEmpty()) Text(placeholder, style = style, color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.5f))
        BasicTextField(value, onChange, Modifier.fillMaxWidth().focusRequester(focus), textStyle = style, singleLine = singleLine, keyboardOptions = KeyboardOptions(keyboardType = keyboardType, autoCorrectEnabled = autoCorrect), cursorBrush = SolidColor(MaterialTheme.colorScheme.primary))
    }
}

/** Auswahl mit drei Teilen wie das segmentierte Feld in iOS. */
@Composable
fun <T> Segmented(options: List<Pair<T, String>>, selected: T, onSelect: (T) -> Unit, modifier: Modifier = Modifier) {
    Row(modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(MaterialTheme.colorScheme.surfaceVariant).selectableGroup().padding(3.dp)) {
        for ((value, title) in options) {
            val on = value == selected
            Box(
                Modifier.weight(1f).heightIn(min = 32.dp).clip(RoundedCornerShape(16.dp))
                    .let { if (on) it.shadow(2.dp, RoundedCornerShape(16.dp)).background(MaterialTheme.colorScheme.surfaceContainer) else it }
                    .selectable(on, role = androidx.compose.ui.semantics.Role.RadioButton) { onSelect(value) },
                contentAlignment = Alignment.Center,
            ) { Text(title, style = MaterialTheme.typography.labelLarge, fontWeight = if (on) FontWeight.SemiBold else FontWeight.Medium, maxLines = 1) }
        }
    }
}

/** Betrag in der Mitte, groß, mit Währungszeichen. */
@Composable
fun BigAmount(text: String, autoFocus: Boolean = false, keepSeparators: Boolean = false, onChange: (String) -> Unit) {
    val focus = remember { androidx.compose.ui.focus.FocusRequester() }
    if (autoFocus) androidx.compose.runtime.LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
    val size = (36 - (maxOf(0, text.count { it.isDigit() } - 5)) * 4).coerceIn(22, 36).sp
    val style = TextStyle(fontSize = size, fontWeight = FontWeight.SemiBold, fontFamily = FontFamily.SansSerif, textAlign = TextAlign.End, color = MaterialTheme.colorScheme.onSurface)
    val symbol = rememberSymbolStyle()
    val symbolText: @Composable () -> Unit = {
        Text(symbol.text, fontSize = size, fontWeight = FontWeight.SemiBold, color = if (text.isEmpty()) MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.65f) else MaterialTheme.colorScheme.onSurface)
    }
    Row(Modifier.fillMaxWidth().heightIn(min = 84.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center) {
        // Das Zeichen steht vorn, wo die Sprache „$12.50“ schreibt, sonst hinten („12,50 €“).
        if (symbol.leads) { symbolText(); Spacer(Modifier.width(4.dp)) }
        Box(contentAlignment = Alignment.CenterEnd, modifier = Modifier.padding(end = if (symbol.leads) 0.dp else 4.dp)) {
            if (text.isEmpty()) Text(AmountInputText.placeholder(), style = style, color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.35f))
            BasicTextField(
                text, { t -> if (t.all { it.isDigit() || it == ',' || it == '.' }) onChange(if (keepSeparators) t else normalizeAmountInput(t)) }, textStyle = style, singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal), cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
                modifier = Modifier.width((maxOf(text.length, 1) * size.value * 0.58f + 18f).coerceIn(82f, 300f).dp).focusRequester(focus),
            )
        }
        if (!symbol.leads) symbolText()
    }
}

/** Das Zeichen der Währung des Bereichs und seine Seite für die Sprache der App. */
@Composable
fun rememberSymbolStyle(): SymbolStyle {
    val code = LocalCurrency.current
    val locale = de.pasukistudio.elyrabudget.Texts.locale
    return remember(code, locale) { AmountInputText.symbol(code, locale) }
}

/** Datum als graue Pille, tippen öffnet die Auswahl. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DatePill(date: LocalDate, earliest: LocalDate? = null, latest: LocalDate? = null, onChange: (LocalDate) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Text(
        de.pasukistudio.elyrabudget.Texts.formatter(R.string.fmt_editors_date).format(date),
        Modifier.clip(CircleShape).background(MaterialTheme.colorScheme.surfaceVariant).clickable { open = true }.padding(horizontal = 14.dp, vertical = 8.dp),
        style = MaterialTheme.typography.bodyLarge,
    )
    if (open) {
        val state = rememberDatePickerState(
            initialSelectedDateMillis = date.atStartOfDay().toInstant(ZoneOffset.UTC).toEpochMilli(),
            selectableDates = object : androidx.compose.material3.SelectableDates {
                override fun isSelectableDate(utcTimeMillis: Long): Boolean {
                    val day = Instant.ofEpochMilli(utcTimeMillis).atZone(ZoneOffset.UTC).toLocalDate()
                    return (earliest == null || day >= earliest) && (latest == null || day <= latest)
                }
            },
        )
        DatePickerDialog(
            onDismissRequest = { open = false },
            confirmButton = {
                TextButton(onClick = {
                    state.selectedDateMillis?.let { onChange(Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate()) }
                    open = false
                }) { Text(stringResource(R.string.editors_ok)) }
            },
            dismissButton = { TextButton(onClick = { open = false }) { Text(stringResource(R.string.editors_cancel)) } },
        ) { DatePicker(state = state) }
    }
}

/** Auswahl in einer Zeile: Wert und Auf-Ab-Pfeil, tippen öffnet ein Menü. */
@Composable
fun <T> MenuValue(
    options: List<Triple<T, String, @Composable (() -> Unit)?>>, selected: T, valueContent: @Composable () -> Unit,
    /** Werte, die zu sehen, aber nicht wählbar sind (abgeblendet). */
    disabled: Set<T> = emptySet(),
    onSelect: (T) -> Unit,
) {
    var open by remember { mutableStateOf(false) }
    Box {
        Row(Modifier.clickable { open = true }, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            valueContent()
            Icon(Icons.Filled.UnfoldMore, null, tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f), modifier = Modifier.size(16.dp))
        }
        androidx.compose.material3.DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            for ((value, title, icon) in options) {
                androidx.compose.material3.DropdownMenuItem(
                    text = { Text(title) },
                    leadingIcon = icon?.let { { it() } },
                    trailingIcon = if (value == selected) { { Icon(Icons.Filled.Check, null, modifier = Modifier.size(18.dp)) } } else null,
                    enabled = value !in disabled,
                    onClick = { open = false; onSelect(value) },
                )
            }
        }
    }
}

/** Zeile „Budgetbereich“ wie in iOS: Symbol und Name, bei mehreren Bereichen als Menü mit Auf-Ab-Pfeil. */
@Composable
fun AreaRow(
    areas: List<de.pasukistudio.elyrabudget.data.Household>, selected: String, locked: Boolean = false,
    /** Bereiche, in die nichts verschoben werden darf (andere Währung): abgeblendet, mit Hinweis. */
    blocked: Set<String> = emptySet(),
    onSelect: (String) -> Unit,
) {
    val current = areas.firstOrNull { it.id == selected }
    val value: @Composable () -> Unit = {
        if (current != null) {
            Icon(Icons2.of(current.iconName), null, tint = hex(current.colorHex), modifier = Modifier.size(18.dp))
            Text(current.name, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
        } else Text(stringResource(R.string.editors_no_area), color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
    Column(Modifier.padding(horizontal = 4.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Icon(Icons2.of("person.2"), null, modifier = Modifier.size(22.dp))
            Text(stringResource(R.string.editors_area), Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
            if (locked || areas.size < 2) Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) { value() }
            else MenuValue(
                areas.map { a -> Triple<String, String, @Composable (() -> Unit)?>(a.id, a.name) { Icon(Icons2.of(a.iconName), null, tint = hex(a.colorHex), modifier = Modifier.size(20.dp)) } },
                selected, valueContent = value, disabled = blocked, onSelect = onSelect,
            )
        }
        if (locked && areas.size > 1) FormFooter(stringResource(R.string.editors_area_locked))
        else if (blocked.isNotEmpty()) FormFooter(stringResource(R.string.currencyui_blocked_areas))
    }
}

/** Abschnitt wie in einem iOS-Formular: kleine graue Überschrift, Karte, Fußnote. */
@Composable
fun FormSection(title: String?, footer: String? = null, content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (title != null) Text(title, Modifier.padding(horizontal = 17.dp), fontSize = 15.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
        FormCard { content() }
        if (footer != null) Text(footer, Modifier.padding(horizontal = 17.dp), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** Listenzeile mit Symbol links wie „Archivieren“ und „Bereich löschen“ in iOS. */
@Composable
fun RemovalRow(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, enabled: Boolean = true, onClick: () -> Unit) {
    val color = MaterialTheme.colorScheme.onSurface.copy(alpha = if (enabled) 1f else 0.38f)
    Row(
        Modifier.fillMaxWidth().heightIn(min = 56.dp).clickable(enabled = enabled, onClick = onClick).padding(horizontal = 17.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Icon(icon, null, tint = color)
        Text(label, color = color, style = MaterialTheme.typography.bodyLarge)
    }
}
