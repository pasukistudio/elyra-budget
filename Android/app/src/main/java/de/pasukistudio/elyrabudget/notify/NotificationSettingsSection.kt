package de.pasukistudio.elyrabudget.notify

import android.Manifest
import android.content.pm.PackageManager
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
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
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
        Text(config.summary, color = MaterialTheme.colorScheme.onSurfaceVariant)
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
    val context = LocalContext.current
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { }

    // Beim Einschalten die Berechtigung erfragen (ab Android 13), wie `requestPermission` auf iOS.
    fun toggle(value: Boolean, change: NotifyConfig.(Boolean) -> NotifyConfig) {
        prefs.update { change(value) }
        if (value) {
            NotificationScheduler.ensureChannels(context)
            if (Build.VERSION.SDK_INT >= 33 &&
                ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
            ) {
                launcher.launch(Manifest.permission.POST_NOTIFICATIONS)
            }
        }
    }

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        SwitchRow("Budgetwarnungen und Monatsstart", config.budget) { toggle(it) { v -> copy(budget = v) } }
        SwitchRow("Sparbeiträge", config.savingsContribution) { toggle(it) { v -> copy(savingsContribution = v) } }
        SwitchRow("Abgleichfehler", config.syncError) { toggle(it) { v -> copy(syncError = v) } }
        SwitchRow("Sparziel erreicht", config.goalCompletion) { toggle(it) { v -> copy(goalCompletion = v) } }
        SwitchRow("Fehlgeschlagene automatische Buchungen", config.bookingFailure) { toggle(it) { v -> copy(bookingFailure = v) } }
        SwitchRow("Monatlicher Finanzüberblick", config.monthlySummary) { toggle(it) { v -> copy(monthlySummary = v) } }
        SwitchRow("Sparziel-Prognose (Pro)", config.forecastRisk) { toggle(it) { v -> copy(forecastRisk = v) } }
        SwitchRow("Überfällige Fixkosten", config.overdueFixedCost) { toggle(it) { v -> copy(overdueFixedCost = v) } }
        SwitchRow("Abgleich wieder aktiv", config.syncRecovery) { toggle(it) { v -> copy(syncRecovery = v) } }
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

@Composable
private fun HourStepper(label: String, value: Int, onChange: (Int) -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween) {
        Text(label, Modifier.weight(1f))
        IconButton(onClick = { onChange((value - 1).coerceIn(0, 23)) }, enabled = value > 0) { Icon(Icons.Filled.Remove, "Früher") }
        IconButton(onClick = { onChange((value + 1).coerceIn(0, 23)) }, enabled = value < 23) { Icon(Icons.Filled.Add, "Später") }
    }
}
