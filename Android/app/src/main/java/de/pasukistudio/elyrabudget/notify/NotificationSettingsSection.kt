package de.pasukistudio.elyrabudget.notify

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.content.pm.PackageManager
import android.provider.Settings
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.NotificationsActive
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.foundation.background
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.filled.NotificationsOff
import androidx.compose.material3.OutlinedButton
import androidx.compose.ui.draw.clip
import androidx.core.app.ActivityCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.compose.runtime.collectAsState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.ui.SwitchRow

/** Die Zeile "Benachrichtigungen" mit der Kurzfassung ("Aus" oder "N aktiv"). */
@Composable
fun NotificationSettingsRow(vm: AppViewModel, onClick: () -> Unit) {
    val config by vm.settings.notifications.values.collectAsState()
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 17.dp, vertical = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        androidx.compose.material3.Icon(Icons.Filled.NotificationsActive, null, tint = MaterialTheme.colorScheme.primary)
        Text("Benachrichtigungen", Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
        val signedIn by vm.session.collectAsState()
        Text(config.summaryFor(signedIn != null), color = MaterialTheme.colorScheme.onSurfaceVariant)
        androidx.compose.material3.Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f))
    }
}

/** Die Seite mit Titelleiste, erreichbar über `NotificationSettingsRow`. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun NotificationSettingsScreen(vm: AppViewModel, onBack: () -> Unit) {
    BackHandler(onBack = onBack)
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Benachrichtigungen") },
                navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Zurück") } },
            )
        },
    ) { padding ->
        Column(Modifier.padding(padding).fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp)) {
            NotificationSettingsSection(vm)
        }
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

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        permission.hint?.let { hint ->
            Column(
                Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp))
                    .background(MaterialTheme.colorScheme.surfaceContainer).padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Row(verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Icon(Icons.Filled.NotificationsOff, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    Text(hint, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
                }
                if (permission == NotificationPermission.DENIED) {
                    OutlinedButton(onClick = { openSystemSettings(context) }) { Text("Einstellungen öffnen") }
                } else {
                    OutlinedButton(onClick = ::askPermission) { Text("Benachrichtigungen erlauben") }
                }
            }
        }
        SwitchRow("Budgetwarnungen und Monatsstart", config.budget) { toggle(it) { v -> copy(budget = v) } }
        SwitchRow("Sparbeiträge", config.savingsContribution) { toggle(it) { v -> copy(savingsContribution = v) } }
        if (signedIn) SwitchRow("Abgleichfehler", config.syncError) { toggle(it) { v -> copy(syncError = v) } }
        SwitchRow("Sparziel erreicht", config.goalCompletion) { toggle(it) { v -> copy(goalCompletion = v) } }
        SwitchRow("Fehlgeschlagene automatische Buchungen", config.bookingFailure) { toggle(it) { v -> copy(bookingFailure = v) } }
        SwitchRow("Monatlicher Finanzüberblick", config.monthlySummary) { toggle(it) { v -> copy(monthlySummary = v) } }
        SwitchRow("Sparziel-Prognose (Pro)", config.forecastRisk) { toggle(it) { v -> copy(forecastRisk = v) } }
        SwitchRow("Überfällige Fixkosten", config.overdueFixedCost) { toggle(it) { v -> copy(overdueFixedCost = v) } }
        if (signedIn) SwitchRow("Abgleich wieder aktiv", config.syncRecovery) { toggle(it) { v -> copy(syncRecovery = v) } }
        SwitchRow("Ungewöhnlich hohe Ausgaben", config.unusualExpense) { toggle(it) { v -> copy(unusualExpense = v) } }
        SwitchRow("Tägliche Zusammenfassung", config.dailyDigest) { toggle(it) { v -> copy(dailyDigest = v) } }

        SwitchRow("Ruhezeiten", config.quietEnabled) { value -> prefs.update { copy(quietEnabled = value) } }
        if (config.quietEnabled) {
            HourStepper("Ab ${config.quietStart}:00 Uhr", config.quietStart) { value -> prefs.update { copy(quietStart = value) } }
            HourStepper("Bis ${config.quietEnd}:00 Uhr", config.quietEnd) { value -> prefs.update { copy(quietEnd = value) } }
        }

        Text(
            "Fixkosten-Erinnerungen werden direkt bei der jeweiligen Fixkostenregel gesteuert.",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

private const val PERMISSION_PREFS = "notify_permission"
private const val KEY_ASKED = "asked"

private fun markAsked(context: Context) {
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

private fun readPermission(context: Context): NotificationPermission {
    val sdk = Build.VERSION.SDK_INT
    val granted = sdk < 33 ||
        ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
    val asked = context.getSharedPreferences(PERMISSION_PREFS, Context.MODE_PRIVATE).getBoolean(KEY_ASKED, false)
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
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween) {
        Text(label, Modifier.weight(1f))
        IconButton(onClick = { onChange((value - 1).coerceIn(0, 23)) }, enabled = value > 0) { Icon(Icons.Filled.Remove, "Früher") }
        IconButton(onClick = { onChange((value + 1).coerceIn(0, 23)) }, enabled = value < 23) { Icon(Icons.Filled.Add, "Später") }
    }
}
