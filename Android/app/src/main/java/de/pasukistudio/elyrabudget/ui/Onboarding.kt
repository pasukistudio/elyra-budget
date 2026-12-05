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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.BuildConfigInfo
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.TransactionType
import java.math.BigDecimal
import java.time.LocalDate

private data class Template(val id: String, val name: String, val icon: String, val color: String, val limit: Int)
private data class Starter(val id: String, val title: String, val text: String, val icon: String, val color: String, val amount: Int)

private val templates = listOf(
    Template("food", "Lebensmittel", "cart.fill", "#FF9500", 400),
    Template("home", "Wohnen", "house.fill", "#007AFF", 1000),
    Template("mobility", "Mobilität", "car.fill", "#FF2D55", 250),
    Template("fun", "Freizeit", "gamecontroller.fill", "#AF52DE", 150),
    Template("subs", "Abonnements", "repeat", "#34C759", 75),
)
private val savingsExamples = listOf(
    Starter("notgroschen", "Notgroschen", "monatlich für unerwartete Ausgaben", "shield.fill", "#34C759", 100),
    Starter("urlaub", "Urlaub", "monatlich für dein nächstes Reiseziel", "airplane.departure", "#007AFF", 75),
)
private val fixedExamples = listOf(
    Starter("miete", "Miete", "monatlich am 1. des Monats", "house.fill", "#5856D6", 850),
    Starter("streaming", "Streaming", "monatlich für ein Abonnement", "play.tv.fill", "#FF2D55", 15),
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
            val budgets = templates.filter { it.id in chosen }.associate { t ->
                repo.saveBudget(null, area.id, t.name, t.icon, t.color, BigDecimal(t.limit), false)
                t.id to t.name
            }
            if (exampleTx) {
                val food = vm.repo.snapshot().budgets.firstOrNull { it.householdId == area.id && it.name == "Lebensmittel" }
                repo.saveTransaction(null, area.id, food?.id, "Supermarkt", BigDecimal("48.60"), LocalDate.now(), "Beispielbuchung zum Ausprobieren", TransactionType.EXPENSE)
            }
            for (example in savingsExamples.filter { it.id in savings }) {
                val target = if (example.id == "notgroschen") 3000 else 1200
                repo.saveGoal(
                    null, area.id, example.title, false, BigDecimal(target), null, BigDecimal(example.amount),
                    example.icon, example.color, false, LocalDate.now(), Frequency.MONTHLY, Schedule.FIXED_DAY,
                )
            }
            for (example in fixedExamples.filter { it.id in fixed }) {
                repo.saveFixedCost(
                    null, area.id, null, example.title, BigDecimal(example.amount), Frequency.MONTHLY,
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
                    Header("chart.pie.fill", "Deine Finanzen, einfach im Blick", "Budgets, Buchungen, Fixkosten und Sparziele an einem Ort.")
                    OutlinedTextField(name, { name = it }, label = { Text("Dein Name (freiwillig)") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                    Hint("Er erscheint in der Begrüßung.")
                }
                1 -> {
                    Header("square.grid.2x2.fill", "Dein Monatsrahmen", "Das Gesamtbudget ist dein monatlicher Rahmen. Budgets zeigen dir, wofür du ihn ausgibst.")
                    Text("Gesamtbudget pro Monat", style = MaterialTheme.typography.titleMedium)
                    AmountField(OnboardingTexts.placeholder(LocalCurrency.current), monthly, { monthly = it })
                    Hint("Du kannst den Betrag später für jeden Monat anpassen.")
                    Text("Budgets zum Start (freiwillig)", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    for (t in templates) {
                        Choice(t.icon, t.color, t.name, money(BigDecimal(t.limit)), t.id in chosen) {
                            chosen = if (t.id in chosen) chosen - t.id else chosen + t.id
                        }
                    }
                    Hint("Du kannst Budgets, Währung und weitere Einstellungen später jederzeit ändern.")
                }
                2 -> {
                    Header("sparkles", "Zum Ausprobieren", "Alles hier ist freiwillig. Beispiele kannst du später ändern oder löschen.")
                    Choice("cart.fill", "#FF9500", "Beispielbuchung", "Supermarkt · 48,60 €", exampleTx) { exampleTx = !exampleTx }
                    Text("Sparziele", style = MaterialTheme.typography.titleMedium)
                    Hint("Wofür du regelmäßig Geld zurücklegst.")
                    for (e in savingsExamples) Choice(e.icon, e.color, e.title, OnboardingTexts.example(e.amount, e.text, LocalCurrency.current), e.id in savings) { savings = if (e.id in savings) savings - e.id else savings + e.id }
                    Text("Fixkosten", style = MaterialTheme.typography.titleMedium)
                    Hint("Was jeden Monat wiederkehrt.")
                    for (e in fixedExamples) Choice(e.icon, e.color, e.title, OnboardingTexts.example(e.amount, e.text, LocalCurrency.current), e.id in fixed) { fixed = if (e.id in fixed) fixed - e.id else fixed + e.id }
                }
                else -> {
                    Header("checkmark", "Alles bereit", "Drei Dinge, die dir den Start leichter machen.\n\nMehrere Geräte? Mit einem Konto (Einstellungen › Konto) gleichen sie sich ab, auch mit der iPhone-App. Ohne Konto bleibt alles auf diesem Gerät.")
                    Info("plus", "Oben rechts", "Neue Buchung, Budget, Fixkosten oder Sparziel.")
                    Info("square.grid.2x2.fill", "Oben links", "Budgetbereiche und Einstellungen.")
                    Info("hand.tap.fill", "Gedrückt halten", "Einträge bearbeiten, archivieren oder löschen.")
                }
            }
        }
        Row(Modifier.fillMaxWidth().padding(24.dp), verticalAlignment = Alignment.CenterVertically) {
            if (step > 0) OutlinedButton(onClick = { step-- }) { Text("Zurück") }
            Spacer(Modifier.weight(1f))
            Button(onClick = { if (step == PAGES - 1) finish() else step++ }) { Text(if (step == PAGES - 1) "Los geht's" else "Weiter") }
        }
    }
}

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

private data class NewItem(val icon: String, val title: String, val text: String)

private val newItems = listOf(
    NewItem("person.crop.circle.fill", "Elyra Budget für Android", "Mit einem Konto gleichen sich Android und iPhone ab. Ohne Konto bleibt alles auf diesem Gerät."),
    NewItem("person.2.fill", "Bereiche gemeinsam nutzen", "Lade andere mit einem Code in einen Bereich ein und verwalte die Mitglieder."),
    NewItem("bell.fill", "Erinnerungen", "Budgetwarnungen, fällige Fixkosten und Sparbeiträge melden sich rechtzeitig."),
)

/** Wer die App schon eingerichtet hat und diese Version noch nicht kennt, sieht einmal, was neu ist. */
@Composable
fun WhatsNewSheet(onClose: () -> Unit) {
    androidx.compose.material3.AlertDialog(
        onDismissRequest = onClose,
        title = { Text("Neu in Elyra Budget") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                for (item in newItems) {
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        SquareBadge(item.icon, "#1D5C43", 36)
                        Column {
                            Text(item.title, fontWeight = FontWeight.SemiBold)
                            Text(item.text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = onClose) { Text("Weiter") } },
    )
}
