package de.pasukistudio.elyrabudget.ui

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animate
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableFloatState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.AreaScope
import de.pasukistudio.elyrabudget.data.Budget
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.Tx
import java.math.BigDecimal
import java.text.NumberFormat
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import kotlin.math.roundToInt
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.launch

// MARK: - Regeln

/**
 * Welche Buchungen eines Bereichs die Liste zeigt, wie `TransactionListFilter` in iOS. Eine Suche geht über alle
 * Monate; Monat und Tag zählen nur ohne Suche.
 */
internal data class TransactionListFilter(
    val month: YearMonth,
    val day: LocalDate? = null,
    /** Null für alle, [WITHOUT_BUDGET] für Buchungen ohne Budget, sonst die ID. */
    val budget: String? = null,
    val type: TransactionType? = null,
    val searchText: String = "",
) {
    private val needle = normalized(searchText)
    val isSearching: Boolean get() = needle.isNotEmpty()

    fun apply(transactions: List<Tx>, budgetName: (String?) -> String?): List<Tx> = transactions.filter { t ->
        val inPeriod = when {
            isSearching -> normalized(listOf(t.title, t.note, budgetName(t.budgetId).orEmpty(), t.type.title).joinToString(" ")).contains(needle)
            day != null -> t.date == day
            else -> YearMonth.from(t.date) == month
        }
        val inBudget = when (budget) {
            null -> true
            WITHOUT_BUDGET -> budgetName(t.budgetId) == null
            else -> t.budgetId == budget
        }
        inPeriod && inBudget && (type == null || t.type == type)
    }

    companion object {
        const val WITHOUT_BUDGET = "none"

        /** Groß- und Kleinschreibung, Akzente und Leerzeichen zählen nicht. */
        fun normalized(text: String): String = fold(text).filterNot { it.isWhitespace() }
    }
}

/** Die Buchungen eines Tages, die neueste zuerst. */
internal data class TransactionDayGroup(val date: LocalDate, val transactions: List<Tx>) {
    /** Was an diesem Tag herein- und hinausging. */
    val total: BigDecimal get() = transactions.fold(BigDecimal.ZERO) { sum, t -> sum + t.signed }

    companion object {
        // Ohne Zeitpunkt liegt die Buchung nur auf dem Gerät, ist also die jüngste.
        private val newestFirst = compareByDescending<Tx> { it.bookedAt }.thenByDescending { it.createdAt ?: Instant.MAX }.thenByDescending { it.id }

        fun of(transactions: List<Tx>): List<TransactionDayGroup> =
            transactions.groupBy { it.date }.map { (date, rows) -> TransactionDayGroup(date, rows.sortedWith(newestFirst)) }.sortedByDescending { it.date }
    }
}

internal object TransactionTexts {
    /** Mit Vorzeichen, damit eine Einnahme ein Plus zeigt; null bleibt ohne. */
    fun signed(value: BigDecimal): String = (if (value.signum() > 0) "+" else "") + money(value)

    /** „Heute“, „Gestern“ oder der Tag; das Jahr nur, wenn es nicht das laufende ist. */
    fun dayTitle(date: LocalDate, today: LocalDate = LocalDate.now()): String = when (date) {
        today -> Texts.s(R.string.shell_today)
        today.minusDays(1) -> Texts.s(R.string.shell_yesterday)
        else -> Texts.formatter(if (date.year == today.year) R.string.transactions_fmt_group else R.string.transactions_fmt_group_year).format(date)
    }

    /** Budget (oder Art) und Tag; eine aufgerundete Buchung nennt darunter den ursprünglichen Betrag. */
    fun subtitle(t: Tx, budgetName: String?, today: LocalDate = LocalDate.now()): String {
        val date = if (t.date.year == today.year) shortDay(t.date) else day(t.date)
        val line = "${budgetName ?: t.type.title} · $date"
        return t.roundUpOriginal?.let { line + "\n" + roundUpLine(it, t.amount, ::money) } ?: line
    }
}

private fun typeIcon(type: TransactionType) = when (type) {
    TransactionType.EXPENSE -> "arrow.up.right"
    TransactionType.INCOME -> "arrow.down.left"
    TransactionType.REFUND -> "arrow.uturn.backward"
}

// MARK: - Buchungen

/** Alle Buchungen des Bereichs, je Tag eine Karte. Die Chips rollen mit, das Suchfeld liegt darüber. */
@Composable
fun TransactionsScreen(
    snapshot: Snapshot, selected: String?, month: YearMonth, selectedDay: LocalDate?,
    onMonth: (YearMonth) -> Unit, onDay: (LocalDate?) -> Unit, onEdit: (Editor) -> Unit, onDelete: (String) -> Unit = {},
) {
    var budgetFilter by rememberSaveable { mutableStateOf<String?>(null) }
    var typeFilter by rememberSaveable { mutableStateOf<TransactionType?>(null) }
    var query by rememberSaveable { mutableStateOf("") }
    var choosingDay by rememberSaveable { mutableStateOf(false) }
    var deleting by remember { mutableStateOf<Tx?>(null) }
    /** Die Zeile, deren Knöpfe gerade offen liegen; höchstens eine. */
    var opened by remember { mutableStateOf<String?>(null) }
    val list = rememberLazyListState()
    val search = rememberSearchReveal()
    val focus = LocalFocusManager.current
    fun endSearch() {
        if (query.isNotEmpty()) list.requestScrollToItem(0)
        query = ""
        focus.clearFocus()
    }

    // Ein anderer Monat oder Tag beendet die Suche, ein anderer Bereich hebt das Budget auf, auch wenn die Wahl
    // in einem anderen Tab fiel.
    var period by rememberSaveable { mutableStateOf("$month/$selectedDay") }
    var area by rememberSaveable { mutableStateOf(selected) }
    LaunchedEffect(month, selectedDay, selected) {
        val now = "$month/$selectedDay"
        if (area != selected) budgetFilter = null
        if (period != now) endSearch()
        if (period != now || area != selected) { search.hide(); list.scrollToItem(0) }
        period = now
        area = selected
    }

    val currency = LocalCurrency.current
    val areaTransactions = remember(snapshot, selected, currency) {
        snapshot.transactions.filter { AreaScope.contains(snapshot.household(it.householdId), selected, currency) }
    }
    val budgets = remember(snapshot, selected, currency) {
        snapshot.budgets.filter { AreaScope.contains(snapshot.household(it.householdId), selected, currency) }
            .sortedWith(compareBy(java.text.Collator.getInstance(Texts.locale)) { it.name })
    }
    val filter = TransactionListFilter(month, selectedDay, budgetFilter, typeFilter, query)
    val nameOf = { id: String? -> snapshot.budget(id)?.name }
    val shown = remember(areaTransactions, filter) { filter.apply(areaTransactions, nameOf) }
    val groups = remember(shown) { TransactionDayGroup.of(shown) }
    val filtered = budgetFilter != null || typeFilter != null
    val resetFilters = { budgetFilter = null; typeFilter = null }
    // Der gewählte Tag, außer eine Suche geht gerade über alle Monate.
    val day = selectedDay.takeIf { !filter.isSearching }
    val dayHasBookings = remember(areaTransactions, day) { day != null && areaTransactions.any { it.date == day } }
    val addOnDay = { onEdit(Editor.Transaction(null, selected, day = selectedDay)) }

    BackHandler(enabled = query.isNotEmpty()) { endSearch() }
    LaunchedEffect(list) {
        snapshotFlow { list.isScrollInProgress }.drop(1).collect { moving ->
            if (moving) { opened = null; focus.clearFocus() }
        }
    }

    val side = Modifier.padding(horizontal = 16.dp).designContentWidth()
    Column(Modifier.fillMaxSize().nestedScroll(search.connection)) {
        // Das Feld steht über der Liste und bleibt bei einer Suche stehen.
        search.pinned = query.isNotEmpty()
        Box(search.modifier) { SearchField(query, { query = it; list.requestScrollToItem(0) }, ::endSearch, side.padding(vertical = 6.dp)) }
        LazyColumn(Modifier.weight(1f).fillMaxWidth(), state = list, contentPadding = PaddingValues(bottom = barSpace)) {
            if (filter.isSearching) item(key = "results") {
                SectionTitle(
                    stringResource(R.string.transactions_results), side.padding(top = 8.dp, bottom = 4.dp),
                    trailing = NumberFormat.getIntegerInstance(Texts.locale).format(shown.size),
                )
            }
            item(key = "chips") {
                Row(
                    Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (!filter.isSearching) FilterChip(
                        selectedDay?.let(::shortDay) ?: stringResource(R.string.shell_days), selectedDay != null, { choosingDay = true }, symbol = "calendar",
                    )
                    FilterChip(stringResource(R.string.transactions_all), !filtered, resetFilters)
                    for (type in TransactionType.entries) FilterChip(type.title, typeFilter == type, { typeFilter = type.takeIf { it != typeFilter } })
                    BudgetChip(budgets, budgetFilter) { budgetFilter = it }
                }
            }
            if (shown.isEmpty()) item(key = "empty") {
                Box(Modifier.fillParentMaxHeight(0.6f).fillMaxWidth().padding(horizontal = 32.dp), contentAlignment = Alignment.Center) {
                    when {
                        filter.isSearching || filtered -> EmptyState(
                            "magnifyingglass", stringResource(R.string.shell_no_matching_transactions), stringResource(R.string.shell_change_search),
                        ) { if (filtered) DesignButton(stringResource(R.string.shell_reset_filters), resetFilters) }
                        day != null -> EmptyState(
                            "calendar", stringResource(R.string.transactions_nothing_booked),
                            stringResource(R.string.transactions_nothing_booked_text, Texts.formatter(R.string.transactions_fmt_day_long).format(day)),
                        ) { DesignButton(stringResource(R.string.shell_add_transaction), addOnDay, symbol = "plus", prominent = true) }
                        else -> EmptyState(
                            "list.bullet.rectangle", stringResource(R.string.shell_no_transactions_yet), stringResource(R.string.shell_transactions_appear_here),
                        )
                    }
                }
            }
            items(groups, key = { "day-${it.date}" }) { group ->
                Column(side.padding(top = 12.dp)) {
                    SectionTitle(
                        // Der gewählte Tag steht schon im Chip: Dafür die Zahl der Buchungen.
                        if (day == null) TransactionTexts.dayTitle(group.date)
                        else pluralStringResource(R.plurals.system_bookings_count, group.transactions.size, group.transactions.size),
                        Modifier.padding(bottom = 6.dp), trailing = TransactionTexts.signed(group.total),
                    )
                    DesignCard(padding = 0.dp) {
                        group.transactions.forEachIndexed { index, t ->
                            key(t.id) {
                                if (index > 0) HorizontalDivider(Modifier.padding(start = 66.dp), color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))
                                TransactionRow(
                                    t, snapshot.budget(t.budgetId), opened == t.id, { opened = if (it) t.id else opened.takeIf { id -> id != t.id } },
                                    onEdit = { opened = null; onEdit(Editor.Transaction(t, null)) }, onDelete = { opened = null; deleting = t },
                                )
                            }
                        }
                    }
                }
            }
            if (day != null && dayHasBookings) item(key = "add") {
                DesignButton(stringResource(R.string.transactions_add_on, shortDay(day)), addOnDay, side.padding(top = 16.dp), symbol = "plus")
            }
        }
    }

    if (choosingDay) CalendarSheet(snapshot, selected, month, selectedDay, onDay, onMonth) { choosingDay = false }
    deleting?.let { t ->
        AlertDialog(
            onDismissRequest = { deleting = null },
            title = { Text(stringResource(R.string.shell_delete_transaction_title)) },
            text = { Text(transactionDeletionText(t.title, t.hasReceipt, t.hasLinkedContribution)) },
            confirmButton = {
                TextButton(onClick = { deleting = null; onDelete(t.id) }) { Text(stringResource(R.string.shell_delete), color = DesignColor.over.readable()) }
            },
            dismissButton = { TextButton(onClick = { deleting = null }) { Text(stringResource(R.string.shell_cancel)) } },
        )
    }
}

// MARK: - Suche und Filter

/**
 * Das Suchfeld erscheint, wenn man die Liste an ihrem Anfang herunterzieht, und verschwindet beim Rollen nach unten.
 * Solange [pinned] gilt oder TalkBack läuft (dort lässt sich nicht ziehen), ist es immer zu sehen.
 */
private class SearchReveal(private val shown: MutableFloatState, private val always: Boolean) {
    private var height = 0f
    var pinned by mutableStateOf(false)
    private val fixed get() = pinned || always
    private val visible get() = if (fixed) height else shown.floatValue.coerceIn(0f, height)

    fun hide() { shown.floatValue = 0f }

    private fun move(by: Float): Offset {
        val before = visible
        shown.floatValue = (before + by).coerceIn(0f, height)
        return Offset(0f, shown.floatValue - before)
    }

    val connection = object : NestedScrollConnection {
        override fun onPreScroll(available: Offset, source: NestedScrollSource) =
            if (available.y < 0 && !fixed) move(available.y) else Offset.Zero

        // Nur gezogen, nicht mit Schwung vom Ende der Liste.
        override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource) =
            if (available.y > 0 && !fixed && source == NestedScrollSource.UserInput) move(available.y) else Offset.Zero

        // Kein halbes Feld nach dem Loslassen.
        override suspend fun onPreFling(available: Velocity): Velocity {
            val from = visible
            if (!fixed && from > 0f && from < height) animate(from, if (from < height / 2) 0f else height) { value, _ -> shown.floatValue = value }
            return Velocity.Zero
        }
    }

    val modifier = Modifier.clipToBounds().layout { measurable, constraints ->
        val field = measurable.measure(constraints)
        height = field.height.toFloat()
        val part = (if (fixed) height else shown.floatValue.coerceIn(0f, height)).roundToInt()
        layout(field.width, part) { if (part > 0) field.place(0, part - field.height) }
    }
}

@Composable
private fun rememberSearchReveal(): SearchReveal {
    val shown = rememberSaveable { mutableFloatStateOf(0f) }
    val context = LocalContext.current
    return remember {
        val manager = context.getSystemService(android.view.accessibility.AccessibilityManager::class.java)
        SearchReveal(shown, manager?.isTouchExplorationEnabled == true)
    }
}

@Composable
private fun SearchField(query: String, onChange: (String) -> Unit, onClear: () -> Unit, modifier: Modifier) {
    val scheme = MaterialTheme.colorScheme
    val focus = LocalFocusManager.current
    val prompt = stringResource(R.string.transactions_search_all_months)
    BasicTextField(
        query, onChange, modifier.semantics { contentDescription = prompt }, singleLine = true,
        textStyle = DesignType.body.copy(color = scheme.onSurface), cursorBrush = SolidColor(scheme.primary),
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search), keyboardActions = KeyboardActions(onSearch = { focus.clearFocus() }),
    ) { input ->
        Row(
            Modifier.clip(CircleShape).background(scheme.surfaceContainer).heightIn(min = 48.dp).padding(start = 14.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Icon(Icons2.of("magnifyingglass"), null, Modifier.size(22.dp), tint = scheme.onSurfaceVariant)
            Box(Modifier.weight(1f)) {
                if (query.isEmpty()) Text(prompt, Modifier.clearAndSetSemantics {}, style = DesignType.body, color = scheme.onSurfaceVariant, maxLines = 1)
                input()
            }
            if (query.isNotEmpty()) Box(
                Modifier.size(48.dp).clip(CircleShape).clickable(role = Role.Button, onClick = onClear), contentAlignment = Alignment.Center,
            ) { Icon(Icons2.of("xmark"), stringResource(R.string.transactions_clear_search), Modifier.size(20.dp), tint = scheme.onSurfaceVariant) }
        }
    }
}

@Composable
private fun BudgetChip(budgets: List<Budget>, chosen: String?, onChoose: (String?) -> Unit) {
    var open by remember { mutableStateOf(false) }
    val title = when (chosen) {
        null -> stringResource(R.string.shell_budget)
        TransactionListFilter.WITHOUT_BUDGET -> stringResource(R.string.shell_no_budget)
        else -> budgets.firstOrNull { it.id == chosen }?.name ?: stringResource(R.string.shell_budget)
    }
    @Composable
    fun Choice(label: String, symbol: String, value: String?) = DropdownMenuItem(
        text = { Text(label) }, leadingIcon = { Icon(Icons2.of(symbol), null) },
        trailingIcon = if (chosen == value) { { Icon(Icons2.of("checkmark"), null, tint = MaterialTheme.colorScheme.primary) } } else null,
        onClick = { open = false; onChoose(value) },
        modifier = Modifier.semantics { this[androidx.compose.ui.semantics.SemanticsProperties.Selected] = chosen == value },
    )
    Box {
        FilterChip(title, chosen != null, { open = true }, symbol = "chevron.down")
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            Choice(stringResource(R.string.shell_all_budgets), "square.grid.2x2", null)
            Choice(stringResource(R.string.shell_no_budget), "tray", TransactionListFilter.WITHOUT_BUDGET)
            for (budget in budgets) Choice(budget.name, budget.iconName, budget.id)
        }
    }
}

@Composable
private fun EmptyState(symbol: String, title: String, text: String, action: @Composable () -> Unit = {}) {
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(Icons2.of(symbol), null, Modifier.size(48.dp), tint = grey)
        Text(title, style = DesignType.title2.copy(fontWeight = FontWeight.Bold), textAlign = TextAlign.Center)
        Text(text, Modifier.padding(bottom = 8.dp), style = DesignType.subheadline, color = grey, textAlign = TextAlign.Center)
        action()
    }
}

// MARK: - Zeile

private val swipeButtonWidth = 76.dp

/**
 * Tippen bearbeitet, langes Drücken öffnet das Menü. Nach links gewischt liegen rechts „Bearbeiten“ und „Löschen“ frei;
 * ganz durchwischen löst nichts aus.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun TransactionRow(t: Tx, budget: Budget?, open: Boolean, onOpen: (Boolean) -> Unit, onEdit: () -> Unit, onDelete: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val width = with(LocalDensity.current) { (swipeButtonWidth * 2).toPx() }
    val shift = remember { Animatable(0f) }
    LaunchedEffect(open) { shift.animateTo(if (open) -width else 0f) }
    val editLabel = stringResource(R.string.shell_edit)
    val deleteLabel = stringResource(R.string.shell_delete)
    val amountColor = when (t.type) {
        TransactionType.EXPENSE -> Color.Unspecified
        TransactionType.INCOME -> DesignColor.income
        TransactionType.REFUND -> DesignColor.refund
    }
    Box(Modifier.fillMaxWidth().clipToBounds()) {
        // TalkBack bekommt beides als Aktion der Zeile.
        if (shift.value < 0f) Row(Modifier.matchParentSize().clearAndSetSemantics {}, horizontalArrangement = Arrangement.End) {
            SwipeButton("pencil", editLabel, DesignColor.refund, onEdit)
            SwipeButton("trash", deleteLabel, DesignColor.over, onDelete)
        }
        Box(
            Modifier.offset { IntOffset(shift.value.roundToInt(), 0) }.background(MaterialTheme.colorScheme.surfaceContainer)
                .draggable(
                    rememberDraggableState { by -> scope.launch { shift.snapTo((shift.value + by).coerceIn(-width, 0f)) } }, Orientation.Horizontal,
                    onDragStopped = { velocity ->
                        val opens = if (velocity < -600f) true else if (velocity > 600f) false else shift.value < -width / 2
                        onOpen(opens)
                        shift.animateTo(if (opens) -width else 0f)
                    },
                )
                .combinedClickable(
                    onClickLabel = stringResource(R.string.transactions_edit_hint), onLongClick = { menu = true },
                    onClick = { if (open) onOpen(false) else onEdit() },
                )
                .semantics {
                    customActions = listOf(CustomAccessibilityAction(editLabel) { onEdit(); true }, CustomAccessibilityAction(deleteLabel) { onDelete(); true })
                },
        ) {
            MoneyRow(
                symbol = budget?.iconName ?: typeIcon(t.type),
                color = budget?.let { hex(it.colorHex) } ?: if (t.type == TransactionType.EXPENSE) Color(0xFF8E8E93) else amountColor,
                title = t.title, subtitle = TransactionTexts.subtitle(t, budget?.name), amount = TransactionTexts.signed(t.signed),
                modifier = Modifier.padding(horizontal = 20.dp, vertical = 11.dp), amountColor = amountColor,
                mark = if (t.hasReceipt) { {
                    Icon(Icons2.of("paperclip"), stringResource(R.string.shell_receipt), Modifier.size(15.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                } } else null,
            )
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                MenuAction(editLabel, "pencil") { menu = false; onEdit() }
                DropdownMenuItem(
                    text = { Text(deleteLabel, color = DesignColor.over.readable()) },
                    leadingIcon = { Icon(Icons2.of("trash"), null, tint = DesignColor.over.readable()) }, onClick = { menu = false; onDelete() },
                )
            }
        }
    }
}

@Composable
private fun SwipeButton(symbol: String, label: String, color: Color, onClick: () -> Unit) {
    Column(
        Modifier.width(swipeButtonWidth).fillMaxHeight().background(color).clickable(onClick = onClick).padding(horizontal = 4.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center,
    ) {
        Icon(Icons2.of(symbol), null, Modifier.size(22.dp), tint = Color.White)
        ShrinkingText(label, DesignType.caption, color = Color.White)
    }
}
