package de.pasukistudio.elyrabudget.ui

import androidx.activity.compose.BackHandler
import androidx.annotation.StringRes
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Currencies
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.TransactionType
import java.math.BigDecimal
import java.time.LocalDate
import kotlinx.coroutines.launch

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
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun OnboardingScreen(vm: AppViewModel, onDone: () -> Unit) {
    val pager = rememberPagerState { PAGES }
    val scope = rememberCoroutineScope()
    val focus = LocalFocusManager.current
    var name by rememberSaveable { mutableStateOf(vm.settings.values.value.name) }
    var monthly by rememberSaveable { mutableStateOf(OnboardingTexts.DEFAULT_MONTHLY) }
    var chosen by rememberSaveable { mutableStateOf(listOf<String>()) }
    var exampleTx by rememberSaveable { mutableStateOf(false) }
    var savings by rememberSaveable { mutableStateOf(listOf<String>()) }
    var fixed by rememberSaveable { mutableStateOf(listOf<String>()) }
    var failed by remember { mutableStateOf(false) }

    fun finish() {
        val saved = runCatching {
            // Alles oder nichts: Nach einem Fehler legt der zweite Versuch nichts doppelt an.
            vm.store.transaction { saveStart(vm, parseAmount(monthly), chosen, exampleTx, savings, fixed) }
        }
        if (saved.isFailure) {
            failed = true
            return
        }
        if (name.isNotBlank()) vm.settings.update { copy(name = name.trim()) }
        vm.settings.whatsNewSeen = WhatsNew.VERSION
        vm.settings.onboardingDone = true
        onDone()
    }

    val step = pager.currentPage
    fun go(page: Int) { focus.clearFocus(); scope.launch { pager.animateScrollToPage(page) } }
    // Nach dem Wischen gehört die Tastatur nicht mehr zur Seite.
    LaunchedEffect(step) { focus.clearFocus() }
    BackHandler(enabled = step > 0) { go(step - 1) }

    Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).statusBarsPadding().navigationBarsPadding().imePadding()) {
        ShrinkingText(
            stringResource(R.string.settings_onboarding_welcome), DesignType.headline,
            Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp).semantics { heading() }, textAlign = TextAlign.Center,
        )
        val progress by animateFloatAsState((step + 1f) / PAGES, label = "progress")
        val spoken = stringResource(R.string.settings_onboarding_step, step + 1, PAGES)
        Column(
            Modifier.fillMaxWidth().padding(horizontal = 16.dp).clearAndSetSemantics { contentDescription = spoken },
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            LinearProgressIndicator({ progress }, Modifier.fillMaxWidth(), gapSize = 0.dp, drawStopIndicator = {})
            PageDots(PAGES, step, MaterialTheme.colorScheme.primary)
        }
        HorizontalPager(pager, Modifier.weight(1f), beyondViewportPageCount = 1) { page ->
            when (page) {
                0 -> CenteredPage(
                    "chart.pie.fill", stringResource(R.string.system_onboarding_welcome_title), stringResource(R.string.system_onboarding_welcome_text),
                ) {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        FormCard { FormTextField(name, { name = it }, stringResource(R.string.system_onboarding_name)) }
                        Hint(stringResource(R.string.settings_onboarding_name_hint))
                    }
                }
                1 -> ListPage {
                    PageHeader("square.grid.2x2.fill", stringResource(R.string.settings_onboarding_budget_title), stringResource(R.string.settings_onboarding_budget_text))
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(stringResource(R.string.settings_onboarding_monthly_budget), style = DesignType.headline)
                        AmountField(stringResource(R.string.system_onboarding_amount_example, Currencies.formatWhole(BigDecimal(1800), LocalCurrency.current)), monthly, { monthly = it })
                        Hint(stringResource(R.string.system_onboarding_amount_hint))
                    }
                    Text(stringResource(R.string.system_onboarding_starter_budgets), style = DesignType.title3.copy(fontWeight = FontWeight.Bold))
                    for (t in templates) Choice(t.icon, t.color, stringResource(t.name), money(BigDecimal(t.limit)), t.id in chosen) { chosen = chosen.toggled(t.id) }
                    Hint(stringResource(R.string.system_onboarding_settings_hint))
                }
                2 -> ListPage {
                    PageHeader("sparkles", stringResource(R.string.system_onboarding_try_title), stringResource(R.string.system_onboarding_try_text))
                    ExampleSwitch(
                        "cart.fill", DesignColor.warn, stringResource(R.string.system_onboarding_sample_transaction),
                        "${stringResource(R.string.system_example_supermarket)} · ${money(BigDecimal("48.60"))}", exampleTx,
                    ) { exampleTx = it }
                    Examples(R.string.system_onboarding_goals, R.string.system_onboarding_goals_hint, savingsExamples, savings) { savings = savings.toggled(it) }
                    Examples(R.string.system_onboarding_fixed, R.string.system_onboarding_fixed_hint, fixedExamples, fixed) { fixed = fixed.toggled(it) }
                }
                else -> CenteredPage(
                    "checkmark", stringResource(R.string.system_onboarding_ready_title), stringResource(R.string.system_onboarding_ready_text),
                ) {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Info("plus", MaterialTheme.colorScheme.primary, stringResource(R.string.settings_onboarding_plus), stringResource(R.string.system_onboarding_top_right_text))
                        Info("person.crop.circle", hex("#30B0C7"), stringResource(R.string.settings_onboarding_top), stringResource(R.string.settings_onboarding_top_text))
                        Info("hand.tap.fill", DesignColor.warn, stringResource(R.string.system_onboarding_hold), stringResource(R.string.system_onboarding_hold_text))
                    }
                }
            }
        }
        Row(Modifier.fillMaxWidth().padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
            if (step > 0) DesignButton(stringResource(R.string.system_back), { go(step - 1) })
            Spacer(Modifier.weight(1f))
            val last = step == PAGES - 1
            DesignButton(stringResource(if (last) R.string.system_lets_go else R.string.system_continue), { if (last) finish() else go(step + 1) }, prominent = true)
        }
    }
    if (failed) AlertDialog(
        onDismissRequest = { failed = false }, text = { Text(stringResource(R.string.settings_onboarding_failed)) },
        confirmButton = { TextButton(onClick = { failed = false }) { Text(stringResource(R.string.account_ok)) } },
    )
}

private fun List<String>.toggled(id: String) = if (id in this) this - id else this + id

/** Legt an, was in der Einführung gewählt wurde. */
private fun saveStart(vm: AppViewModel, monthly: BigDecimal?, chosen: List<String>, exampleTx: Boolean, savings: List<String>, fixed: List<String>) {
    val repo = vm.repo
    repo.ensureDefaultHousehold()
    val area = repo.snapshot().households.firstOrNull { !it.isArchived } ?: return
    if (monthly != null && monthly.signum() > 0) repo.saveHousehold(area, area.name, area.iconName, area.colorHex, monthly)
    // Angelegte Namen bleiben in der Sprache, in der sie entstanden sind.
    for (t in templates.filter { it.id in chosen }) repo.addTemplateBudget(area.id, Texts.s(t.name), t.icon, t.color, BigDecimal(t.limit))
    if (exampleTx) {
        val food = if ("food" in chosen) repo.snapshot().budgets.firstOrNull { it.householdId == area.id && it.name == Texts.s(R.string.system_template_food) } else null
        repo.saveTransaction(
            null, area.id, food?.id, Texts.s(R.string.system_example_supermarket), BigDecimal("48.60"), LocalDate.now(),
            Texts.s(R.string.system_example_transaction_note), TransactionType.EXPENSE,
        )
    }
    for (example in savingsExamples.filter { it.id in savings }) {
        val target = if (example.id == "notgroschen") 3000 else 1200
        saveExampleGoal(repo, area.id, Texts.s(example.title), BigDecimal(target), BigDecimal(example.amount), example.icon, example.color)
    }
    for (example in fixedExamples.filter { it.id in fixed }) {
        repo.saveFixedCost(
            null, area.id, null, Texts.s(example.title), BigDecimal(example.amount), Frequency.MONTHLY,
            Schedule.FIRST, LocalDate.now(), true, "",
        )
    }
}

/** Automatisch, denn nur so hat das Sparziel eine Rate. Erste Buchung am Ersten des nächsten Monats, nie sofort (#491). */
internal fun saveExampleGoal(
    repo: Repository, area: String, name: String, target: BigDecimal, amount: BigDecimal, icon: String, color: String,
    today: LocalDate = LocalDate.now(),
) {
    repo.saveGoal(null, area, name, false, target, null, amount, icon, color, true, today.plusMonths(1).withDayOfMonth(1), Frequency.MONTHLY, Schedule.FIRST)
}

/** Betrag und Beschreibung eines Beispiels, mit der Währung der Einstellungen (ohne Nachkommastellen). */
@Composable
private fun exampleText(e: Starter): String =
    "${Currencies.formatWhole(BigDecimal(e.amount), LocalCurrency.current)} ${stringResource(e.text)}"

/** Eine Seite mit großem Zeichen: mittig, solange sie passt, bei großer Schrift zum Rollen. */
@Composable
private fun CenteredPage(symbol: String, title: String, text: String, content: @Composable () -> Unit) {
    BoxWithConstraints(Modifier.fillMaxSize()) {
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).heightIn(min = maxHeight).designContentWidth().padding(16.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(22.dp, Alignment.CenterVertically),
        ) {
            val accent = MaterialTheme.colorScheme.primary
            Box(
                Modifier.size(104.dp).shadow(12.dp, RoundedCornerShape(28.dp), ambientColor = accent, spotColor = accent)
                    .background(Brush.linearGradient(listOf(accent, lerp(accent, Color.White, 0.3f))), RoundedCornerShape(28.dp)),
                contentAlignment = Alignment.Center,
            ) { Icon(Icons2.of(symbol), null, Modifier.size(56.dp), tint = Color.White) }
            Text(title, Modifier.semantics { heading() }, style = DesignType.title2.copy(fontWeight = FontWeight.Bold), textAlign = TextAlign.Center)
            Text(text, Modifier.padding(horizontal = 16.dp), style = DesignType.body, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
            content()
        }
    }
}

@Composable
private fun ListPage(content: @Composable ColumnScope.() -> Unit) {
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).designContentWidth().padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(18.dp), content = content,
    )
}

@Composable
private fun PageHeader(symbol: String, title: String, text: String) {
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Icon(Icons2.of(symbol), null, Modifier.size(26.dp))
            Text(title, Modifier.semantics { heading() }, style = DesignType.title2.copy(fontWeight = FontWeight.Bold))
        }
        Text(text, style = DesignType.body, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun Hint(text: String) = Text(text, style = DesignType.caption, color = MaterialTheme.colorScheme.onSurfaceVariant)

@Composable
private fun Examples(@StringRes title: Int, @StringRes text: Int, examples: List<Starter>, selected: List<String>, onToggle: (String) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
        Text(stringResource(title), style = DesignType.subheadline.copy(fontWeight = FontWeight.Bold))
        Hint(stringResource(text))
        for (e in examples) Choice(e.icon, e.color, stringResource(e.title), exampleText(e), e.id in selected) { onToggle(e.id) }
    }
}

/** Eine Vorlage zum An- und Abwählen; gewählt mit Rand in der Akzentfarbe. */
@Composable
private fun Choice(icon: String, color: String, title: String, text: String, selected: Boolean, onClick: () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    Surface(
        shape = RoundedCornerShape(16.dp), color = scheme.surfaceContainer, border = if (selected) BorderStroke(2.dp, scheme.primary) else null,
        modifier = Modifier.fillMaxWidth(),
    ) {
        Row(
            Modifier.toggleable(selected, role = Role.Checkbox) { onClick() }.padding(12.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            IconTile(icon, hex(color), size = 38.dp)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(title, style = DesignType.headline)
                Hint(text)
            }
            Icon(Icons2.of(if (selected) "checkmark.circle.fill" else "circle"), null, tint = if (selected) scheme.primary else scheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun ExampleSwitch(symbol: String, color: Color, title: String, text: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Surface(shape = RoundedCornerShape(14.dp), color = MaterialTheme.colorScheme.surfaceContainer, modifier = Modifier.fillMaxWidth()) {
        Row(
            Modifier.toggleable(checked, role = Role.Switch, onValueChange = onChange).padding(12.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            InfoText(symbol, color, title, text, Modifier.weight(1f))
            Switch(checked, null)
        }
    }
}

@Composable
private fun Info(symbol: String, color: Color, title: String, text: String) {
    Surface(shape = RoundedCornerShape(14.dp), color = MaterialTheme.colorScheme.surfaceContainer, modifier = Modifier.fillMaxWidth()) {
        InfoText(symbol, color, title, text, Modifier.padding(12.dp))
    }
}

@Composable
private fun InfoText(symbol: String, color: Color, title: String, text: String, modifier: Modifier) {
    Row(modifier.semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Icon(Icons2.of(symbol), null, tint = color)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(title, style = DesignType.subheadline.copy(fontWeight = FontWeight.SemiBold))
            Hint(text)
        }
    }
}
