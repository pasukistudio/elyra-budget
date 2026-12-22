package de.pasukistudio.elyrabudget.ui

import java.math.BigDecimal
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.selection.toggleable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import de.pasukistudio.elyrabudget.data.Budget
import de.pasukistudio.elyrabudget.data.Household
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

// MARK: - Editor-Bausteine wie in der iOS-App (Karten mit Radius 24, Kopfzeile mit X und Haken)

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
    /** Was die Sprachausgabe zum X sagt. */
    closeTitle: String = stringResource(R.string.editors_cancel),
    /** Ein Hinweis fest unter dem Kopf. */
    banner: (@Composable () -> Unit)? = null,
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
            title = { Text(stringResource(R.string.sheets_save_failed)) },
            text = { Text(problem) },
            confirmButton = { TextButton(onClick = onProblemDismissed) { Text(stringResource(R.string.editors_ok)) } },
        )
    }
    Dialog(onDismissRequest = close, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        SheetWindow()
        Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
            Column(Modifier.fillMaxSize().statusBarsPadding().imePadding()) {
                SheetHeader(title, close, closeTitle = closeTitle, back = captureBack != null, onConfirm = onSave, confirmTitle = saveTitle, confirmEnabled = saveEnabled, busy = busy)
                banner?.invoke()
                Column(
                    Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding().designContentWidth()
                        .padding(horizontal = 16.dp).padding(top = 8.dp, bottom = 44.dp),
                    verticalArrangement = Arrangement.spacedBy(22.dp),
                ) {
                    androidx.compose.runtime.CompositionLocalProvider(LocalCurrency provides (currency ?: LocalCurrency.current)) { content() }
                    if (onDelete != null) {
                        FormCard {
                            Row(
                                Modifier.fillMaxWidth().heightIn(min = 52.dp).clickable(role = Role.Button) { confirm = true }.padding(horizontal = 16.dp, vertical = 8.dp),
                                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
                            ) {
                                val red = DesignColor.over.readable()
                                Icon(Icons2.of("trash"), null, Modifier.size(20.dp), tint = red)
                                Text(deleteTitle, style = DesignType.body, color = red)
                            }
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

/** Richtet das Fenster eines Blatts über den ganzen Schirm ein: Symbole der Systemleisten passend zum Aussehen, Platz für die Tastatur. */
@Composable
internal fun SheetWindow() {
    val window = (androidx.compose.ui.platform.LocalView.current.parent as? androidx.compose.ui.window.DialogWindowProvider)?.window ?: return
    SheetBars()
    androidx.compose.runtime.SideEffect {
        // Ohne das schiebt sich die Tastatur auf älteren Geräten über die unteren Felder.
        @Suppress("DEPRECATION")
        window.setSoftInputMode(android.view.WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
    }
}

/** Symbole der Systemleisten passend zum Aussehen, auch wenn es bei offenem Blatt wechselt. */
@Composable
internal fun SheetBars() {
    val window = (androidx.compose.ui.platform.LocalView.current.parent as? androidx.compose.ui.window.DialogWindowProvider)?.window ?: return
    val dark = LocalDark.current
    androidx.compose.runtime.SideEffect {
        val bars = androidx.core.view.WindowCompat.getInsetsController(window, window.decorView)
        bars.isAppearanceLightStatusBars = !dark
        bars.isAppearanceLightNavigationBars = !dark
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
    Text(title, Modifier.padding(horizontal = 16.dp).semantics { heading() }, style = DesignType.headline, color = MaterialTheme.colorScheme.onSurfaceVariant)

@Composable
fun FormFooter(text: String) =
    Text(text, Modifier.padding(horizontal = 16.dp), style = DesignType.footnote, color = MaterialTheme.colorScheme.onSurfaceVariant)

@Composable
fun FormCard(modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    Surface(shape = RoundedCornerShape(24.dp), color = MaterialTheme.colorScheme.surfaceContainer, modifier = modifier.fillMaxWidth()) {
        Column { content() }
    }
}

@Composable
fun FormDivider() = HorizontalDivider(Modifier.padding(horizontal = 16.dp), color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))

/** Zeile mit Beschriftung links und einem Wert rechts. */
@Composable
fun FormRow(label: String, onClick: (() -> Unit)? = null, value: @Composable () -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 52.dp).let { if (onClick != null) it.clickable(onClick = onClick) else it }.padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(label, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
        value()
    }
}

/** Setzt den Fokus beim Öffnen und holt die Tastatur. */
@Composable
private fun FocusOnOpen(focus: FocusRequester) {
    val keyboard = LocalSoftwareKeyboardController.current
    LaunchedEffect(Unit) {
        // Ein Blatt, das sich noch öffnet, lehnt den Fokus manchmal ab.
        repeat(5) {
            if (runCatching { focus.requestFocus(androidx.compose.ui.focus.FocusDirection.Enter) }.getOrDefault(false)) { keyboard?.show(); return@LaunchedEffect }
            kotlinx.coroutines.delay(100)
        }
    }
}

/** Textfeld ohne Rand in einer Karte. */
@Composable
fun FormTextField(
    value: String, onChange: (String) -> Unit, placeholder: String, modifier: Modifier = Modifier, singleLine: Boolean = true, minHeight: Int = 52,
    keyboardType: KeyboardType = KeyboardType.Text, autoCorrect: Boolean = true, autoFocus: Boolean = false, minLines: Int = 1, maxLines: Int = if (singleLine) 1 else 8,
    /** Name des Felds für die Sprachausgabe; der Platzhalter ist nach der Eingabe weg. */
    label: String = placeholder, capitalization: KeyboardCapitalization = KeyboardCapitalization.Sentences, atEnd: Boolean = false,
) {
    val focus = remember { FocusRequester() }
    if (autoFocus) FocusOnOpen(focus)
    val style = DesignType.body.copy(color = MaterialTheme.colorScheme.onSurface, textAlign = if (atEnd) TextAlign.End else TextAlign.Start)
    BasicTextField(
        value, onChange, modifier.fillMaxWidth().focusRequester(focus).semantics { contentDescription = label }, textStyle = style, singleLine = singleLine,
        minLines = minLines, maxLines = maxLines, cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
        keyboardOptions = KeyboardOptions(keyboardType = keyboardType, autoCorrectEnabled = autoCorrect, capitalization = capitalization),
        decorationBox = { field ->
            Box(
                Modifier.fillMaxWidth().heightIn(min = minHeight.dp).padding(horizontal = 16.dp, vertical = if (singleLine) 0.dp else 15.dp),
                contentAlignment = if (atEnd) Alignment.CenterEnd else if (singleLine) Alignment.CenterStart else Alignment.TopStart,
            ) {
                if (value.isEmpty()) Text(placeholder, Modifier.clearAndSetSemantics {}, style = style, color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f))
                field()
            }
        },
    )
}

/** Auswahl mit mehreren Teilen wie das segmentierte Feld in iOS; bei großer Schrift stehen drei Teile untereinander. */
@Composable
fun <T> Segmented(options: List<Pair<T, String>>, selected: T, onSelect: (T) -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true) {
    val part: @Composable (T, String, Modifier) -> Unit = { value, title, size ->
        val on = value == selected
        Box(
            size.heightIn(min = 32.dp).clip(RoundedCornerShape(16.dp))
                .let { if (on) it.shadow(2.dp, RoundedCornerShape(16.dp)).background(MaterialTheme.colorScheme.surfaceContainer) else it }
                .selectable(on, enabled = enabled, role = Role.RadioButton) { onSelect(value) },
            contentAlignment = Alignment.Center,
        ) {
            ShrinkingText(
                title, DesignType.subheadline.copy(fontWeight = if (on) FontWeight.SemiBold else FontWeight.Medium), Modifier.padding(horizontal = 4.dp),
                color = MaterialTheme.colorScheme.onSurface.copy(alpha = if (enabled) 1f else 0.4f),
            )
        }
    }
    val field = modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(MaterialTheme.colorScheme.surfaceVariant).selectableGroup().padding(3.dp)
    if (options.size > 2 && isLargeType()) Column(field) { for ((value, title) in options) part(value, title, Modifier.fillMaxWidth().heightIn(min = 44.dp)) }
    else Row(field) { for ((value, title) in options) part(value, title, Modifier.weight(1f)) }
}

/** Ziffern mit höchstens einem Trennzeichen, zwei Nachkommastellen und zwölf Stellen davor (iOS `AmountLimit`). */
internal fun isAmountInput(text: String): Boolean {
    if (!text.all { it.isDigit() || it == ',' || it == '.' }) return false
    val parts = text.split(',', '.')
    return parts.size <= 2 && parts[0].length <= 12 && (parts.getOrNull(1)?.length ?: 0) <= 2
}

/** Was in ein Betragsfeld der Ratenzahlung darf, auch „1.234,56“; was es bedeutet, sagt `parseTypedAmount`. */
internal fun isTypedAmount(text: String) = text.length <= 15 && text.all { it.isDigit() || it == '.' || it == ',' || it == ' ' }

/** Die Schriftgröße des großen Betrags: Lange Beträge werden kleiner, damit sie in eine Zeile passen (iOS `AmountEditorField`). */
internal fun bigAmountSize(text: String): Int = (34 - maxOf(0, text.count { it.isDigit() } - 5) * 5).coerceIn(22, 34)

/** Der Betrag, groß und rechtsbündig wie in iOS; ein Tipp irgendwo in die Zeile öffnet das Feld. */
@Composable
fun BigAmount(
    text: String, autoFocus: Boolean = false, keepSeparators: Boolean = false, label: String = stringResource(R.string.editors_amount), onChange: (String) -> Unit,
) = AmountLine(
    text, DesignType.body.copy(fontSize = bigAmountSize(text).sp, lineHeight = 41.sp, fontWeight = FontWeight.Bold), AmountInputText.placeholder(), label,
    Modifier.fillMaxWidth().heightIn(min = 56.dp), autoFocus, keepSeparators, onChange = onChange,
)

/** Beschriftung links, der Betrag rechts. */
@Composable
fun AmountFormRow(
    label: String, value: String, onChange: (String) -> Unit, placeholder: String = AmountInputText.placeholder(), keepSeparators: Boolean = false,
) {
    val focus = remember { FocusRequester() }
    AdaptiveStack(
        Modifier.clickable(remember { MutableInteractionSource() }, null) { focus.requestFocus() }.heightIn(min = 52.dp).padding(horizontal = 16.dp), spacing = 8.dp,
    ) {
        Text(label, Modifier.clearAndSetSemantics {}, style = DesignType.body)
        AmountLine(value, DesignType.body, placeholder, label, Modifier.fill(), keepSeparators = keepSeparators, focus = focus, onChange = onChange)
    }
}

@Composable
private fun AmountLine(
    text: String, type: TextStyle, placeholder: String, label: String, modifier: Modifier, autoFocus: Boolean = false, keepSeparators: Boolean = false,
    focus: FocusRequester = remember { FocusRequester() }, onChange: (String) -> Unit,
) {
    if (autoFocus) FocusOnOpen(focus)
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    val style = type.mono.copy(textAlign = TextAlign.End, color = MaterialTheme.colorScheme.onSurface)
    val symbol = rememberSymbolStyle()
    val mark: @Composable () -> Unit = { Text(symbol.text, Modifier.clearAndSetSemantics {}, style = type, color = grey) }
    val shown = text.ifEmpty { placeholder }
    val measurer = rememberTextMeasurer()
    val density = LocalDensity.current
    val width = remember(shown, style, density) { with(density) { measurer.measure(shown, style, maxLines = 1).size.width.toDp() } + 4.dp }
    Row(
        modifier.clickable(remember { MutableInteractionSource() }, null) { focus.requestFocus() },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End),
    ) {
        // Das Zeichen steht vorn, wo die Sprache „$12.50“ schreibt, sonst hinten („12,50 €“).
        if (symbol.leads) mark()
        BasicTextField(
            text, { t -> if (if (keepSeparators) isTypedAmount(t) else isAmountInput(t)) onChange(if (keepSeparators) t else normalizeAmountInput(t)) },
            Modifier.weight(1f, fill = !symbol.leads).let { if (symbol.leads) it.width(width) else it }.focusRequester(focus).semantics { contentDescription = label },
            textStyle = style, singleLine = true, cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
            decorationBox = { field ->
                Box(contentAlignment = Alignment.CenterEnd) {
                    if (text.isEmpty()) Text(placeholder, Modifier.clearAndSetSemantics {}, style = style, color = grey.copy(alpha = 0.6f), maxLines = 1)
                    field()
                }
            },
        )
        if (!symbol.leads) mark()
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

/** Eine ganze Zeile als Menü: Beschriftung links, der gewählte Wert mit Auf-Ab-Pfeil rechts. */
@Composable
fun <T> MenuFormRow(
    label: String, options: List<MenuOption<T>>, selected: T, onSelect: (T) -> Unit,
    /** Werte, die zu sehen, aber nicht wählbar sind (abgeblendet). */
    disabled: Set<T> = emptySet(),
    value: @Composable () -> Unit = {
        // Wie iOS: Der gewählte Wert steht in der Akzentfarbe.
        Text(options.firstOrNull { it.value == selected }?.title.orEmpty(), style = DesignType.body, color = MaterialTheme.colorScheme.primary.readable())
    },
) {
    var open by remember { mutableStateOf(false) }
    val focus = LocalFocusManager.current
    AdaptiveStack(
        Modifier.clickable(role = Role.DropdownList) { focus.clearFocus(); open = true }.heightIn(min = 52.dp).padding(horizontal = 16.dp, vertical = 8.dp),
        spacing = 8.dp,
    ) {
        Text(label, Modifier.fill(), style = DesignType.body)
        Box {
            Row(Modifier.widthIn(max = 230.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Row(
                    Modifier.weight(1f, fill = false), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp),
                ) { value() }
                Icon(Icons.Filled.UnfoldMore, null, tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f), modifier = Modifier.size(16.dp))
            }
            androidx.compose.material3.DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
                for (option in options) {
                    androidx.compose.material3.DropdownMenuItem(
                        text = { Text(option.title) },
                        leadingIcon = option.symbol?.let { { Icon(Icons2.of(it), null, tint = option.color ?: MaterialTheme.colorScheme.primary, modifier = Modifier.size(20.dp)) } },
                        trailingIcon = if (option.value == selected) { { Icon(Icons.Filled.Check, null, modifier = Modifier.size(18.dp)) } } else null,
                        enabled = option.value !in disabled,
                        onClick = { open = false; onSelect(option.value) },
                    )
                }
            }
        }
    }
}

class MenuOption<T>(val value: T, val title: String, val symbol: String? = null, val color: androidx.compose.ui.graphics.Color? = null)

/** Das Budget einer Buchung, Fixkoste oder eines Sparplans (iOS `BudgetPickerRow`). */
@Composable
fun BudgetFormRow(budgets: List<Budget>, selected: String?, label: String = stringResource(R.string.editors_budget), onSelect: (String?) -> Unit) {
    val none = stringResource(R.string.editors_no_budget)
    val chosen = budgets.firstOrNull { it.id == selected }
    MenuFormRow(
        label, listOf(MenuOption<String?>(null, none)) + budgets.map { MenuOption<String?>(it.id, it.name, it.iconName, itemColor(it.colorHex)) },
        chosen?.id, onSelect,
    ) {
        if (chosen != null) {
            Icon(Icons2.of(chosen.iconName), null, tint = itemColor(chosen.colorHex), modifier = Modifier.size(18.dp))
            Text(chosen.name, style = DesignType.body, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 2, overflow = TextOverflow.Ellipsis)
        } else Text(none, style = DesignType.body, color = MaterialTheme.colorScheme.primary.readable())
    }
}

/** Zeile „Bereich“ wie in iOS: „Name · EUR“, wo er sich wählen lässt als Menü (`BudgetGroupContextRow`, `BudgetGroupPickerRow`). */
@Composable
fun AreaFormRow(
    areas: List<Household>, current: Household?, locked: Boolean = false,
    /** Bereiche, in die nichts verschoben werden darf (andere Währung): abgeblendet. */
    blocked: Set<String> = emptySet(),
    onSelect: (String) -> Unit = {},
) {
    val label = stringResource(R.string.editors_area)
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    val value: @Composable () -> Unit = {
        Text(current?.let { "${it.name} · ${it.currency}" } ?: stringResource(R.string.editors_no_area), style = DesignType.body, color = grey)
    }
    if (locked || areas.size < 2 || current == null) {
        AdaptiveStack(Modifier.heightIn(min = 52.dp).padding(horizontal = 16.dp, vertical = 8.dp).semantics(mergeDescendants = true) {}) {
            Text(label, Modifier.fill(), style = DesignType.body)
            value()
        }
    } else MenuFormRow(
        label, areas.map { MenuOption(it.id, it.name, it.iconName, itemColor(it.colorHex)) }, current.id, onSelect, blocked, value,
    )
}

/** Kleingedrucktes innerhalb einer Karte. */
@Composable
fun FormNote(text: String) = Text(
    text, Modifier.padding(horizontal = 16.dp).padding(bottom = 14.dp), style = DesignType.footnote, color = MaterialTheme.colorScheme.onSurfaceVariant,
)

@Composable
fun SwitchFormRow(label: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    val focus = LocalFocusManager.current
    Row(
        Modifier.fillMaxWidth().toggleable(checked, role = Role.Switch) { focus.clearFocus(); onChange(it) }.heightIn(min = 52.dp).padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(label, Modifier.weight(1f), style = DesignType.body)
        androidx.compose.material3.Switch(checked = checked, onCheckedChange = null)
    }
}

/** Abschnitt wie in einem iOS-Formular: kleine graue Überschrift, Karte, Fußnote. */
@Composable
fun FormSection(title: String?, footer: String? = null, content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (title != null) FormHeader(title)
        FormCard { content() }
        if (footer != null) FormFooter(footer)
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
