package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.data.InstallmentSchedule
import de.pasukistudio.elyrabudget.data.InstallmentText
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.monthlyAmount
import de.pasukistudio.elyrabudget.data.nextOpenDue
import de.pasukistudio.elyrabudget.data.plannedPayments
import de.pasukistudio.elyrabudget.data.yearlyAmount
import java.math.BigDecimal
import java.time.LocalDate

// MARK: - Fixkosten

@Composable
fun FixedCostsScreen(snapshot: Snapshot, repo: Repository, selected: String?, onEdit: (Editor) -> Unit, header: @Composable () -> Unit = {}) {
    val items = de.pasukistudio.elyrabudget.data.fixedCostsInDisplayOrder(snapshot.fixedCosts.filter { selected == null || it.householdId == selected })
    val today = LocalDate.now()
    val paidOff = items.filter { InstallmentSchedule.of(it, snapshot.transactions)?.isPaidOff == true }
    val active = items.filter { it !in paidOff && !it.isCurrentlyPaused(today) }
    val paused = items.filter { it !in paidOff && it.isCurrentlyPaused(today) }
    val monthly = active.fold(BigDecimal.ZERO) { sum, c -> sum + c.monthlyAmount(snapshot.transactions) }
    val yearly = active.fold(BigDecimal.ZERO) { sum, c -> sum + c.yearlyAmount(snapshot.transactions) }
    val pending = repo.pendingManualBookings().filter { (c, _) -> selected == null || c.householdId == selected }
    var menuFor by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<de.pasukistudio.elyrabudget.data.FixedCost?>(null) }
    var historyFor by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<de.pasukistudio.elyrabudget.data.FixedCost?>(null) }
    var deleting by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<de.pasukistudio.elyrabudget.data.FixedCost?>(null) }
    deleting?.let { cost ->
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { deleting = null }, title = { Text(stringResource(R.string.shell_delete_fixed_title)) },
            text = { Text(fixedCostDeletionText(cost.title)) },
            confirmButton = { TextButton(onClick = { repo.deleteFixedCost(cost.id); deleting = null }) { Text(stringResource(R.string.shell_delete), color = Ios.red()) } },
            dismissButton = { TextButton(onClick = { deleting = null }) { Text(stringResource(R.string.shell_cancel)) } },
        )
    }
    menuFor?.let { cost ->
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { menuFor = null },
            title = { Text(cost.title) },
            text = {
                Column {
                    TextButton(onClick = { menuFor = null; historyFor = cost }) { Text(stringResource(R.string.shell_show_history)) }
                    if (!cost.isInstallment) TextButton(onClick = { menuFor = null; onEdit(Editor.Saving(null, null, cost)) }) { Text(stringResource(R.string.shell_create_goal)) }
                }
            },
            confirmButton = { TextButton(onClick = { menuFor = null }) { Text(stringResource(R.string.shell_close)) } },
        )
    }
    var paying by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<de.pasukistudio.elyrabudget.data.FixedCost?>(null) }
    historyFor?.let { cost -> FixedCostHistoryDialog(snapshot, cost, onSpecialPayment = { paying = cost }) { historyFor = null } }
    paying?.let { SpecialPaymentEditor(it, snapshot, repo) { paying = null } }
    val accentColor = MaterialTheme.colorScheme.primary
    @Composable
    fun costRow(cost: de.pasukistudio.elyrabudget.data.FixedCost) {
        val budget = snapshot.budget(cost.budgetId)
        val plan = InstallmentSchedule.of(cost, snapshot.transactions)
        val next = cost.nextOpenDue(snapshot.transactions) // wie iOS: auch ein überfälliger, ungebuchter Termin
        val tint = budget?.let { hex(it.colorHex) } ?: accentColor
        val current by androidx.compose.runtime.rememberUpdatedState(cost)
        val dismiss = androidx.compose.material3.rememberSwipeToDismissBoxState(
            confirmValueChange = { value ->
                if (value == androidx.compose.material3.SwipeToDismissBoxValue.EndToStart) deleting = current
                false
            },
        )
        androidx.compose.material3.SwipeToDismissBox(
            state = dismiss, enableDismissFromStartToEnd = false,
            backgroundContent = {
                val swiping = dismiss.dismissDirection != androidx.compose.material3.SwipeToDismissBoxValue.Settled
                Row(Modifier.fillMaxWidth().background(if (swiping) Ios.red() else Color.Transparent).padding(horizontal = 20.dp), horizontalArrangement = Arrangement.End, verticalAlignment = Alignment.CenterVertically) {
                    if (swiping) Icon(Icons.Filled.Delete, stringResource(R.string.shell_delete), tint = Color.White)
                }
            },
        ) {
            Box(Modifier.background(MaterialTheme.colorScheme.surfaceContainer)) {
            Row(
                Modifier.fillMaxWidth().combinedClickable(onLongClick = { menuFor = cost }, onClick = { onEdit(Editor.Fixed(cost, null)) })
                    .padding(horizontal = 16.dp, vertical = 14.dp).let { if (cost.isCurrentlyPaused(LocalDate.now())) it.alpha(0.6f) else it },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Icon(Icons2.of(budget?.iconName ?: "calendar"), null, tint = tint, modifier = Modifier.size(28.dp))
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(cost.title, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                    if (plan != null) {
                        Text(InstallmentText.status(plan, ::money), style = MaterialTheme.typography.bodyMedium, color = if (plan.overpaid.signum() > 0) Ios.red() else MaterialTheme.colorScheme.onSurfaceVariant)
                        Bar(InstallmentText.progress(plan), accentColor, height = 4.dp)
                    } else {
                        Text(cost.frequency.title, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        Text(cost.schedule.title, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
                Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    // Abbezahlt steht der Gesamtbetrag da, bei der letzten Rate ihr Rest.
                    val shown = if (plan == null) cost.amount else plan.upcoming.firstOrNull()?.amount ?: if (plan.isPaidOff) plan.total else cost.amount
                    Text(money(shown), fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                    if (next != null) {
                        val (line, overdue) = dueLine(next)
                        Text(line, style = MaterialTheme.typography.bodySmall, color = if (overdue) Ios.red() else MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
            }
        }
    }
    @Composable
    fun costSection(title: String, list: List<de.pasukistudio.elyrabudget.data.FixedCost>) {
        FormSection(title) {
            list.forEachIndexed { i, c -> costRow(c); if (i < list.lastIndex) FormDivider() }
        }
    }
    if (items.isEmpty()) {
        Box(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) { header() }
        Column(Modifier.fillMaxSize().padding(horizontal = 32.dp).padding(bottom = barSpace), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            Icon(Icons2.of("calendar"), null, tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.7f), modifier = Modifier.size(48.dp))
            Text(stringResource(R.string.shell_no_fixed_yet), Modifier.padding(top = 12.dp), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
            Text(stringResource(R.string.shell_fixed_empty_text), Modifier.padding(top = 4.dp), color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
            androidx.compose.material3.Button(onClick = { onEdit(Editor.Fixed(null, selected)) }, modifier = Modifier.padding(top = 20.dp)) { Text(stringResource(R.string.shell_add_fixed)) }
        }
        return
    }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = androidx.compose.foundation.layout.PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = barSpace), verticalArrangement = Arrangement.spacedBy(22.dp)) {
        item(key = "header") { header() }
        item {
            FormCard {
                Column(Modifier.padding(horizontal = 17.dp, vertical = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(stringResource(R.string.shell_overview), fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text(stringResource(R.string.shell_monthly), color = MaterialTheme.colorScheme.onSurfaceVariant)
                            Text(money(monthly), fontSize = 19.sp, fontWeight = FontWeight.Bold)
                        }
                        Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text(stringResource(R.string.shell_yearly), color = MaterialTheme.colorScheme.onSurfaceVariant)
                            Text(money(yearly), fontSize = 19.sp, fontWeight = FontWeight.Bold)
                        }
                    }
                }
            }
        }
        if (pending.isNotEmpty()) item {
            FormSection(stringResource(R.string.shell_due)) {
                if (pending.size > 1) {
                    Text(
                        stringResource(R.string.shell_book_all_due),
                        Modifier.fillMaxWidth().clickable { repo.bookFixedCostsNow(pending) }.padding(horizontal = 17.dp, vertical = 16.dp),
                        color = MaterialTheme.colorScheme.primary,
                    )
                    FormDivider()
                }
                pending.forEachIndexed { index, (cost, due) ->
                    var skipMenu by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
                    Box {
                    Row(Modifier.fillMaxWidth().combinedClickable(onLongClick = { skipMenu = true }, onClick = {}).padding(horizontal = 17.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text(cost.title, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                            Text(day(due), color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        Button(onClick = { repo.bookFixedCostNow(cost, due) }) { Text(stringResource(R.string.shell_book_now)) }
                    }
                    androidx.compose.material3.DropdownMenu(expanded = skipMenu, onDismissRequest = { skipMenu = false }) {
                        androidx.compose.material3.DropdownMenuItem(text = { Text(stringResource(R.string.shell_skip)) }, onClick = { skipMenu = false; repo.skipFixedCost(cost, due) })
                    }
                    }
                    if (index < pending.lastIndex) FormDivider()
                }
            }
        }
        if (active.isNotEmpty()) item { costSection(stringResource(R.string.shell_active), active) }
        if (paused.isNotEmpty()) item { costSection(stringResource(R.string.shell_paused), paused) }
        if (paidOff.isNotEmpty()) item { costSection(stringResource(R.string.shell_paid_off), paidOff) }
    }
}

/**
 * Termine ohne Doppelte, neueste zuerst. Bewusst über `toList()`: `SortedSet.reversed()` gibt es erst ab Android 15,
 * die App läuft ab Android 8.
 */
internal fun historyDates(booked: Collection<LocalDate>, scheduled: Collection<LocalDate>): List<LocalDate> =
    (booked + scheduled).toSortedSet().toList().reversed()

/** Alle gebuchten und geplanten Termine einer Fixkost, neueste zuerst; bei einer Ratenzahlung mit ihrem Stand. */
@Composable
private fun FixedCostHistoryDialog(snapshot: Snapshot, cost: de.pasukistudio.elyrabudget.data.FixedCost, onSpecialPayment: () -> Unit, onDismiss: () -> Unit) {
    val today = LocalDate.now()
    val plan = InstallmentSchedule.of(cost, snapshot.transactions)
    val own = snapshot.transactions.filter { it.fixedCostId == cost.id }
    val booked = own.filter { it.fixedCostOccurrence != null }.associateBy { it.fixedCostOccurrence!! }
    // Eine Ratenzahlung hat nach der letzten Rate keinen Termin mehr.
    val next = if (plan != null) plan.upcoming.firstOrNull { it.date > today }?.date else cost.nextDue(today.plusDays(1), booked.keys)
    val scheduled = cost.plannedPayments(next ?: today, snapshot.transactions)
    val dates = historyDates(booked.keys, scheduled.map { it.date })
    val special = if (plan == null) emptyList() else own.filter { it.fixedCostOccurrence == null }.sortedByDescending { it.date }
    androidx.compose.material3.AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(cost.title) },
        text = {
            if (dates.isEmpty() && plan == null) Text(stringResource(R.string.shell_history_empty))
            else Column(Modifier.verticalScroll(androidx.compose.foundation.rememberScrollState())) {
                if (plan != null) InstallmentSummary(cost, plan, onSpecialPayment)
                if (special.isNotEmpty()) {
                    Text(stringResource(R.string.shell_special_payments), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    special.forEach { payment ->
                        Row(Modifier.fillMaxWidth().padding(vertical = 6.dp)) {
                            Text(day(payment.date), Modifier.weight(1f))
                            Text(money(payment.amount))
                        }
                    }
                }
                dates.forEach { date ->
                    val tx = booked[date]
                    val status = when {
                        tx != null -> when (tx.fixedCostAutomatic) { true -> stringResource(R.string.shell_booked_automatically); false -> stringResource(R.string.shell_booked_manually); null -> stringResource(R.string.shell_booked) }
                        date <= today && !cost.automatic -> stringResource(R.string.shell_due_manual_pending)
                        else -> stringResource(R.string.shell_scheduled)
                    }
                    Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text(day(date), fontWeight = FontWeight.SemiBold)
                            Text(status, style = MaterialTheme.typography.bodySmall, color = if (tx != null) Ios.green() else MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        Text(money(tx?.amount ?: scheduled.firstOrNull { it.date == date }?.amount ?: cost.amount), color = if (tx == null) MaterialTheme.colorScheme.onSurfaceVariant else Color.Unspecified)
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.shell_done)) } },
    )
}
