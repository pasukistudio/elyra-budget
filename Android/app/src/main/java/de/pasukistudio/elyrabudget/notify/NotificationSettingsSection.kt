package de.pasukistudio.elyrabudget.notify

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.Budget
import de.pasukistudio.elyrabudget.ui.DesignButton
import de.pasukistudio.elyrabudget.ui.DesignType
import de.pasukistudio.elyrabudget.ui.FormCard
import de.pasukistudio.elyrabudget.ui.FormDivider
import de.pasukistudio.elyrabudget.ui.FormSection
import de.pasukistudio.elyrabudget.ui.Icons2
import java.time.LocalTime

/** Die Seite mit rundem Zurück-Knopf und zentriertem Titel wie die übrigen Einstellungen, erreichbar über `NotificationSettingsRow`. */
@Composable
fun NotificationSettingsScreen(vm: AppViewModel, onBack: () -> Unit) {
    de.pasukistudio.elyrabudget.ui.SettingsPage(stringResource(R.string.system_settings_notifications), onBack) {
        NotificationSettingsSection(vm)
    }
}

/** Die Liste der Schalter, wie `NotificationSettingsSection` der iOS-App. */
@Composable
fun NotificationSettingsSection(vm: AppViewModel) {
    val prefs = vm.settings.notifications
    val config by prefs.values.collectAsState()
    val signedIn = vm.session.collectAsState().value != null
    val context = LocalContext.current
    var permission by remember { mutableStateOf(readPermission(context)) }
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { permission = readPermission(context) }

    fun askPermission() {
        markAsked(context)
        launcher.launch(Manifest.permission.POST_NOTIFICATIONS)
    }

    // Beim Öffnen und bei der Rückkehr in die App neu lesen, etwa aus den Systemeinstellungen.
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(lifecycle) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                NotificationScheduler.onForeground()
                permission = readPermission(context)
            }
        }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer) }
    }

    // Beim Einschalten die Berechtigung erfragen (ab Android 13), wie `requestPermission` auf iOS.
    fun toggle(value: Boolean, change: NotifyConfig.(Boolean) -> NotifyConfig) {
        prefs.update { change(value) }
        if (value) {
            NotificationScheduler.ensureChannels(context)
            if (Build.VERSION.SDK_INT >= 33 &&
                ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
            ) {
                askPermission()
            }
        }
    }

    permission.hint?.let { hint ->
        FormCard {
            Column(Modifier.padding(17.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Icon(Icons2.of("bell.slash.fill"), null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    Text(hint, Modifier.weight(1f), style = DesignType.subheadline, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                val denied = permission == NotificationPermission.DENIED
                DesignButton(
                    stringResource(if (denied) R.string.system_permission_open_settings else R.string.system_permission_allow),
                    { if (denied) openSystemSettings(context) else askPermission() }, Modifier.fillMaxWidth(), prominent = !denied, onCard = true,
                )
            }
        }
    }
    val rows = buildList {
        add(ToggleRow(R.string.system_switch_budget, config.budget) { copy(budget = it) })
        add(ToggleRow(R.string.system_switch_contributions, config.savingsContribution) { copy(savingsContribution = it) })
        if (signedIn) add(ToggleRow(R.string.system_switch_sync_error, config.syncError) { copy(syncError = it) })
        add(ToggleRow(R.string.system_switch_goal, config.goalCompletion) { copy(goalCompletion = it) })
        add(ToggleRow(R.string.system_switch_booking_failure, config.bookingFailure) { copy(bookingFailure = it) })
        add(ToggleRow(R.string.system_switch_monthly, config.monthlySummary) { copy(monthlySummary = it) })
        add(ToggleRow(R.string.system_switch_forecast, config.forecastRisk) { copy(forecastRisk = it) })
        add(ToggleRow(R.string.system_switch_overdue, config.overdueFixedCost) { copy(overdueFixedCost = it) })
        if (signedIn) add(ToggleRow(R.string.system_switch_sync_recovery, config.syncRecovery) { copy(syncRecovery = it) })
        add(ToggleRow(R.string.system_switch_unusual, config.unusualExpense) { copy(unusualExpense = it) })
        add(ToggleRow(R.string.system_switch_digest, config.dailyDigest) { copy(dailyDigest = it) })
    }
    FormCard {
        rows.forEachIndexed { index, row ->
            if (index > 0) FormDivider()
            Toggle(stringResource(row.title), row.on) { toggle(it, row.change) }
        }
    }
    FormSection(null, footer = stringResource(R.string.system_fixed_cost_note)) {
        Toggle(stringResource(R.string.system_switch_quiet), config.quietEnabled) { value -> prefs.update { copy(quietEnabled = value) } }
        if (config.quietEnabled) {
            FormDivider()
            HourStepper(stringResource(R.string.system_quiet_from, hourText(config.quietStart)), config.quietStart) { value -> prefs.update { copy(quietStart = value) } }
            FormDivider()
            HourStepper(stringResource(R.string.system_quiet_until, hourText(config.quietEnd)), config.quietEnd) { value -> prefs.update { copy(quietEnd = value) } }
        }
    }
}

private class ToggleRow(@StringRes val title: Int, val on: Boolean, val change: NotifyConfig.(Boolean) -> NotifyConfig)

/** Eine Zeile mit Schalter; die ganze Zeile schaltet. */
@Composable
private fun Toggle(label: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 56.dp).toggleable(checked, role = Role.Switch, onValueChange = onChange).padding(horizontal = 17.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(label, Modifier.weight(1f), style = DesignType.body)
        Switch(checked, null)
    }
}

/**
 * Fragt nach der Erlaubnis für Mitteilungen, sobald ein Budget mit Limit gespeichert ist (iOS `askForWarnings`).
 * Ob gespeichert wurde, zeigt der Vergleich der Budgets vor und nach dem Editor; Abbrechen ändert nichts.
 */
@Composable
fun AskAfterSavingBudget(vm: AppViewModel, editing: Boolean) {
    val context = LocalContext.current
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { NotificationScheduler.onForeground() }
    var before by remember { mutableStateOf<List<Budget>?>(null) }
    LaunchedEffect(editing) {
        if (editing) {
            before = vm.repo.snapshot().budgets
            return@LaunchedEffect
        }
        val old = before ?: return@LaunchedEffect
        before = null
        val limit = NotificationPermission.savedLimit(old, vm.repo.snapshot().budgets)
        if (!NotificationPermission.asksAfterSavingBudget(vm.settings.notifications.values.value.budget, limit, readPermission(context))) return@LaunchedEffect
        NotificationScheduler.ensureChannels(context)
        markAsked(context)
        launcher.launch(Manifest.permission.POST_NOTIFICATIONS)
    }
}

private const val PERMISSION_PREFS = "notify_permission"
private const val KEY_ASKED = "asked"

internal fun wasAsked(context: Context) =
    context.getSharedPreferences(PERMISSION_PREFS, Context.MODE_PRIVATE).getBoolean(KEY_ASKED, false)

internal fun markAsked(context: Context) {
    context.getSharedPreferences(PERMISSION_PREFS, Context.MODE_PRIVATE).edit().putBoolean(KEY_ASKED, true).apply()
}

private fun Context.findActivity(): Activity? {
    var current: Context? = this
    while (current is ContextWrapper) {
        if (current is Activity) return current
        current = current.baseContext
    }
    return null
}

internal fun readPermission(context: Context): NotificationPermission {
    val sdk = Build.VERSION.SDK_INT
    val granted = sdk < 33 ||
        ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
    val asked = wasAsked(context)
    val rationale = sdk >= 33 && context.findActivity()?.let {
        ActivityCompat.shouldShowRequestPermissionRationale(it, Manifest.permission.POST_NOTIFICATIONS)
    } == true
    return NotificationPermission.resolve(NotificationScheduler.canPost(context), sdk, granted, asked, rationale)
}

private fun openSystemSettings(context: Context) {
    val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
        .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    try {
        context.startActivity(intent)
    } catch (_: ActivityNotFoundException) {
    }
}

@Composable
private fun HourStepper(label: String, value: Int, onChange: (Int) -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(start = 17.dp, end = 5.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f), style = DesignType.body)
        IconButton(onClick = { onChange((value - 1).coerceIn(0, 23)) }, enabled = value > 0) { Icon(Icons.Filled.Remove, stringResource(R.string.system_earlier)) }
        IconButton(onClick = { onChange((value + 1).coerceIn(0, 23)) }, enabled = value < 23) { Icon(Icons.Filled.Add, stringResource(R.string.system_later)) }
    }
}

/** Die volle Stunde in der Schreibweise der Sprache, etwa „7:00“ (de) und „7 AM“ (en). */
internal fun hourText(hour: Int): String = LocalTime.of(hour.coerceIn(0, 23), 0).format(Texts.formatter(R.string.fmt_notify_hour))
