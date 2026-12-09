package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.RadioButtonUnchecked
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.AppViewModel
import androidx.annotation.StringRes
import de.pasukistudio.elyrabudget.BuildConfigInfo
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.Currencies
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.TransactionType
import java.math.BigDecimal
import java.time.LocalDate

private data class Template(val id: String, @StringRes val name: Int, val icon: String, val color: String, val limit: Int)
private data class Starter(val id: String, @StringRes val title: Int, @StringRes val text: Int, val icon: String, val color: String, val amount: Int)

private val templates = listOf(
    Template("food", R.string.system_template_food, "cart.fill", "#FF9500", 400),
    Template("home", R.string.system_template_home, "house.fill", "#007AFF", 1000),
    Template("mobility", R.string.system_template_mobility, "car.fill", "#FF2D55", 250),
    Template("fun", R.string.system_template_fun, "gamecontroller.fill", "#AF52DE", 150),
    Template("subs", R.string.system_template_subs, "repeat", "#34C759", 75),
)
private val savingsExamples = listOf(
    Starter("notgroschen", R.string.system_example_emergency, R.string.system_example_emergency_text, "shield.fill", "#34C759", 100),
    Starter("urlaub", R.string.system_example_vacation, R.string.system_example_vacation_text, "airplane.departure", "#007AFF", 75),
)
private val fixedExamples = listOf(
    Starter("miete", R.string.system_example_rent, R.string.system_example_rent_text, "house.fill", "#5856D6", 850),
    Starter("streaming", R.string.system_example_streaming, R.string.system_example_streaming_text, "play.tv.fill", "#FF2D55", 15),
)

private const val PAGES = 4

/** Die Einführung beim ersten Start, in denselben vier Schritten wie auf dem iPhone. */
@Composable
fun OnboardingScreen(vm: AppViewModel, onDone: () -> Unit) {
    var step by remember { mutableStateOf(0) }
    var name by remember { mutableStateOf(vm.settings.values.value.name) }
    var monthly by remember { mutableStateOf(OnboardingTexts.DEFAULT_MONTHLY) }
    var chosen by remember { mutableStateOf(setOf<String>()) }
    var exampleTx by remember { mutableStateOf(false) }
    var savings by remember { mutableStateOf(setOf<String>()) }
    var fixed by remember { mutableStateOf(setOf<String>()) }

    fun finish() {
        val repo = vm.repo
        repo.ensureDefaultHousehold()
        val area = repo.snapshot().households.firstOrNull { !it.isArchived }
        if (area != null) {
            if (name.isNotBlank()) vm.settings.update { copy(name = name.trim()) }
            val amount = parseAmount(monthly)
            if (amount != null && amount.signum() > 0) repo.saveHousehold(area, area.name, area.iconName, area.colorHex, amount)
            // Angelegte Namen bleiben in der Sprache, in der sie entstanden sind.
            val budgets = templates.filter { it.id in chosen }.associate { t ->
                val budgetName = Texts.s(t.name)
                repo.saveBudget(null, area.id, budgetName, t.icon, t.color, BigDecimal(t.limit), false)
                t.id to budgetName
            }
            if (exampleTx) {
                val foodName = budgets["food"]
                val food = vm.repo.snapshot().budgets.firstOrNull { it.householdId == area.id && it.name == foodName }
                repo.saveTransaction(
                    null, area.id, food?.id, Texts.s(R.string.system_example_supermarket), BigDecimal("48.60"), LocalDate.now(),
                    Texts.s(R.string.system_example_transaction_note), TransactionType.EXPENSE,
                )
            }
            for (example in savingsExamples.filter { it.id in savings }) {
                val target = if (example.id == "notgroschen") 3000 else 1200
                repo.saveGoal(
                    null, area.id, Texts.s(example.title), false, BigDecimal(target), null, BigDecimal(example.amount),
                    example.icon, example.color, false, LocalDate.now(), Frequency.MONTHLY, Schedule.FIXED_DAY,
                )
            }
            for (example in fixedExamples.filter { it.id in fixed }) {
                repo.saveFixedCost(
                    null, area.id, null, Texts.s(example.title), BigDecimal(example.amount), Frequency.MONTHLY,
                    Schedule.FIRST, LocalDate.now(), true, "",
                )
            }
            budgets.size
        }
        vm.settings.whatsNewSeen = BuildConfigInfo.VERSION
        vm.settings.onboardingDone = true
        onDone()
    }

    Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).padding(top = 48.dp)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 24.dp), horizontalArrangement = Arrangement.Center) {
            PageDots(PAGES, step, MaterialTheme.colorScheme.primary)
        }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            when (step) {
                0 -> {
                    Header("chart.pie.fill", stringResource(R.string.system_onboarding_welcome_title), stringResource(R.string.system_onboarding_welcome_text))
                    OutlinedTextField(name, { name = it }, label = { Text(stringResource(R.string.system_onboarding_name)) }, singleLine = true, modifier = Modifier.fillMaxWidth())
                    Hint(stringResource(R.string.system_onboarding_name_hint))
                }
                1 -> {
                    Header("square.grid.2x2.fill", stringResource(R.string.system_onboarding_frame_title), stringResource(R.string.system_onboarding_frame_text))
                    Text(stringResource(R.string.system_onboarding_total_budget), style = MaterialTheme.typography.titleMedium)
                    AmountField(stringResource(R.string.system_onboarding_amount_example, Currencies.formatWhole(BigDecimal(1800), LocalCurrency.current)), monthly, { monthly = it })
                    Hint(stringResource(R.string.system_onboarding_amount_hint))
                    Text(stringResource(R.string.system_onboarding_starter_budgets), style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    for (t in templates) {
                        Choice(t.icon, t.color, stringResource(t.name), money(BigDecimal(t.limit)), t.id in chosen) {
                            chosen = if (t.id in chosen) chosen - t.id else chosen + t.id
                        }
                    }
                    Hint(stringResource(R.string.system_onboarding_settings_hint))
                }
                2 -> {
                    Header("sparkles", stringResource(R.string.system_onboarding_try_title), stringResource(R.string.system_onboarding_try_text))
                    Choice("cart.fill", "#FF9500", stringResource(R.string.system_onboarding_sample_transaction), "${stringResource(R.string.system_example_supermarket)} · ${money(BigDecimal("48.60"))}", exampleTx) { exampleTx = !exampleTx }
                    Text(stringResource(R.string.system_onboarding_goals), style = MaterialTheme.typography.titleMedium)
                    Hint(stringResource(R.string.system_onboarding_goals_hint))
                    for (e in savingsExamples) Choice(e.icon, e.color, stringResource(e.title), exampleText(e), e.id in savings) { savings = if (e.id in savings) savings - e.id else savings + e.id }
                    Text(stringResource(R.string.system_onboarding_fixed), style = MaterialTheme.typography.titleMedium)
                    Hint(stringResource(R.string.system_onboarding_fixed_hint))
                    for (e in fixedExamples) Choice(e.icon, e.color, stringResource(e.title), exampleText(e), e.id in fixed) { fixed = if (e.id in fixed) fixed - e.id else fixed + e.id }
                }
                else -> {
                    Header("checkmark", stringResource(R.string.system_onboarding_ready_title), stringResource(R.string.system_onboarding_ready_text))
                    Info("plus", stringResource(R.string.system_onboarding_top_right), stringResource(R.string.system_onboarding_top_right_text))
                    Info("square.grid.2x2.fill", stringResource(R.string.system_onboarding_top_left), stringResource(R.string.system_onboarding_top_left_text))
                    Info("hand.tap.fill", stringResource(R.string.system_onboarding_hold), stringResource(R.string.system_onboarding_hold_text))
                }
            }
        }
        Row(Modifier.fillMaxWidth().padding(24.dp), verticalAlignment = Alignment.CenterVertically) {
            if (step > 0) OutlinedButton(onClick = { step-- }) { Text(stringResource(R.string.system_back)) }
            Spacer(Modifier.weight(1f))
            Button(onClick = { if (step == PAGES - 1) finish() else step++ }) { Text(stringResource(if (step == PAGES - 1) R.string.system_lets_go else R.string.system_continue)) }
        }
    }
}

/** Betrag und Beschreibung eines Beispiels, mit der Währung der Einstellungen (ohne Nachkommastellen). */
@Composable
private fun exampleText(e: Starter): String =
    "${Currencies.formatWhole(BigDecimal(e.amount), LocalCurrency.current)} ${stringResource(e.text)}"

@Composable
private fun Header(icon: String, title: String, text: String) {
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Box(Modifier.size(64.dp).clip(RoundedCornerShape(17.dp)).background(MaterialTheme.colorScheme.primary.copy(alpha = 0.15f)), contentAlignment = Alignment.Center) {
            Icon(Icons2.of(icon), null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(32.dp))
        }
        Text(title, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
        Text(text, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun Hint(text: String) = Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)

@Composable
private fun Choice(icon: String, color: String, title: String, text: String, selected: Boolean, onClick: () -> Unit) {
    Card(onClick = onClick, outline = selected) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            SquareBadge(icon, color)
            Column(Modifier.weight(1f)) {
                Text(title, fontWeight = FontWeight.Medium)
                Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Icon(
                if (selected) Icons.Filled.CheckCircle else Icons.Filled.RadioButtonUnchecked, null,
                tint = if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

@Composable
private fun Info(icon: String, title: String, text: String) {
    Card {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            SquareBadge(icon, "#1D5C43")
            Column {
                Text(title, fontWeight = FontWeight.Medium)
                Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

// MARK: - Was ist neu

private data class NewItem(val icon: String, @StringRes val title: Int, @StringRes val text: Int)

private val newItems = listOf(
    NewItem("person.crop.circle.fill", R.string.system_whatsnew_android_title, R.string.system_whatsnew_android_text),
    NewItem("person.2.fill", R.string.system_whatsnew_sharing_title, R.string.system_whatsnew_sharing_text),
    NewItem("bell.fill", R.string.system_whatsnew_reminders_title, R.string.system_whatsnew_reminders_text),
)

/** Wer die App schon eingerichtet hat und diese Version noch nicht kennt, sieht einmal, was neu ist. */
@Composable
fun WhatsNewSheet(onClose: () -> Unit) {
    androidx.compose.material3.AlertDialog(
        onDismissRequest = onClose,
        title = { Text(stringResource(R.string.system_whatsnew_title)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                for (item in newItems) {
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        SquareBadge(item.icon, "#1D5C43", 36)
                        Column {
                            Text(stringResource(item.title), fontWeight = FontWeight.SemiBold)
                            Text(stringResource(item.text), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = onClose) { Text(stringResource(R.string.system_continue)) } },
    )
}
