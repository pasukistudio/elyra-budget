package de.pasukistudio.elyrabudget.ui

import android.content.Intent
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.AppViewModel
import java.text.DateFormat
import java.util.Date

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AccountScreen(vm: AppViewModel, onBack: () -> Unit, onEdit: (Editor) -> Unit) {
    val snapshot by vm.snapshot.collectAsState()
    val session by vm.session.collectAsState()
    val status by vm.status.collectAsState()
    val settings by vm.settings.values.collectAsState()
    val selected by vm.selectedHousehold.collectAsState()
    val context = LocalContext.current

    var email by remember { mutableStateOf("") }
    var code by remember { mutableStateOf("") }
    var codeSent by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var info by remember { mutableStateOf<String?>(null) }
    var sharingArea by remember { mutableStateOf<String?>(null) }
    var joining by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf(false) }
    val authError by vm.authError.collectAsState()
    var showNotifications by remember { mutableStateOf(false) }
    var showWhatsNew by remember { mutableStateOf(false) }
    if (showNotifications) {
        de.pasukistudio.elyrabudget.notify.NotificationSettingsScreen(vm) { showNotifications = false }
        return
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Konto und Einstellungen") },
                navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Zurück") } },
            )
        },
    ) { padding ->
        Column(
            Modifier.padding(padding).fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            // MARK: Konto
            val current = session
            Group("Konto") {
                if (current == null) {
                    Text(
                        "Ohne Konto bleiben deine Daten auf diesem Gerät. Mit Konto gleicht die App sie mit deinen anderen Geräten ab, auch mit der iPhone-App.",
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    OutlinedTextField(
                        email, { email = it }, label = { Text("E-Mail-Adresse") }, singleLine = true, enabled = !codeSent,
                        keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(keyboardType = KeyboardType.Email),
                        modifier = Modifier.fillMaxWidth(),
                    )
                    Text(
                        "Mit Apple angelegt? Gib dieselbe E-Mail-Adresse ein. Hast du bei Apple „E-Mail verbergen“ gewählt, " +
                            "gib die Relay-Adresse aus den Apple-Einstellungen ein.",
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    if (!codeSent) {
                        Button(
                            enabled = email.contains("@") && !busy,
                            onClick = {
                                busy = true; error = null
                                vm.requestCode(email) { result ->
                                    busy = false
                                    result.onSuccess { codeSent = true }.onFailure { error = it.message }
                                }
                            },
                            modifier = Modifier.fillMaxWidth(),
                        ) { Text("Code per E-Mail senden") }
                    } else {
                        OutlinedTextField(
                            code, { code = it.filter(Char::isDigit).take(10) }, label = { Text("Code aus der E-Mail") }, singleLine = true,
                            keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(keyboardType = KeyboardType.NumberPassword),
                            modifier = Modifier.fillMaxWidth(),
                        )
                        Button(
                            enabled = code.length >= 6 && !busy,
                            onClick = {
                                busy = true; error = null
                                vm.verifyCode(email, code) { result ->
                                    busy = false
                                    result.onFailure { error = it.message }
                                }
                            },
                            modifier = Modifier.fillMaxWidth(),
                        ) { Text("Anmelden") }
                        TextButton(onClick = { codeSent = false; code = "" }) { Text("Andere Adresse") }
                    }
                    OutlinedButton(
                        onClick = {
                            // Die Anmeldung läuft im Browser, danach kehrt die App über den Link zurück.
                            CustomTabsIntent.Builder().build().launchUrl(context, vm.oauthUri("apple"))
                        },
                        modifier = Modifier.fillMaxWidth(),
                    ) { Text("Mit Apple anmelden") }
                    (error ?: authError)?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                } else {
                    Text(current.email ?: "Angemeldet")
                    val last = status.lastSuccess
                    Text(
                        when {
                            status.running -> "Gleicht ab …"
                            last != null -> "Zuletzt abgeglichen: " + DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(last))
                            else -> "Noch nicht abgeglichen"
                        },
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    for (problem in status.problems) Text(problem, color = MaterialTheme.colorScheme.error)
                    LostAreaCards(vm)
                    Button(onClick = { vm.viewModelScopeSync() }, enabled = !status.running, modifier = Modifier.fillMaxWidth()) { Text("Jetzt abgleichen") }
                    SwitchRow("Automatisch abgleichen", vm.settings.autoSync) { vm.settings.autoSync = it }
                    OutlinedButton(onClick = { vm.signOut() }, modifier = Modifier.fillMaxWidth()) { Text("Abmelden") }
                    TextButton(onClick = { confirmDelete = true }) { Text("Konto löschen", color = MaterialTheme.colorScheme.error) }
                    info?.let { Text(it) }
                    error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                }
            }

            // MARK: Teilen
            if (current != null) {
                Group("Teilen") {
                    val area = snapshot.household(selected)
                    if (area != null) {
                        OutlinedButton(onClick = { sharingArea = area.id }, modifier = Modifier.fillMaxWidth()) {
                            Text("Teilen & Mitglieder: „${area.name}“")
                        }
                    } else {
                        Text("Wähle oben einen Bereich, um ihn zu teilen.", color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    Button(onClick = { joining = true }, modifier = Modifier.fillMaxWidth()) { Text("Bereich beitreten") }
                    if (area != null) AreaRemovalSection(vm, area, isLast = snapshot.households.size <= 1)
                }
            }

            // MARK: Bereiche
            Group("Bereiche", trailing = { TextButton(onClick = { onEdit(Editor.Area(null)) }) { Text("Neu") } }) {
                for (household in snapshot.households) {
                    ListRow(
                        household.iconName, household.colorHex, household.name,
                        subtitle = if (household.isArchived) "archiviert" else null,
                        onClick = { onEdit(Editor.Area(household)) },
                    )
                }
            }

            // MARK: Darstellung
            Group("Darstellung") {
                OutlinedTextField(
                    settings.name, { value -> vm.settings.update { copy(name = value) } },
                    label = { Text("Dein Name") }, singleLine = true, modifier = Modifier.fillMaxWidth(),
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    for ((raw, title) in listOf("system" to "System", "light" to "Hell", "dark" to "Dunkel")) {
                        FilterChip(selected = settings.appearance == raw, onClick = { vm.settings.update { copy(appearance = raw) } }, label = { Text(title) })
                    }
                }
            }

            // MARK: Währung
            Group("Währung") {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    for ((code, title) in listOf("EUR" to "€", "USD" to "$", "GBP" to "£", "CHF" to "CHF")) {
                        FilterChip(selected = settings.currency == code, onClick = { vm.settings.update { copy(currency = code) } }, label = { Text(title) })
                    }
                }
                Text(
                    "Die Währung gilt für alle Beträge in der App.",
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }

            // MARK: Benachrichtigungen
            Group("") {
                de.pasukistudio.elyrabudget.notify.NotificationSettingsRow(vm) { showNotifications = true }
            }

            // MARK: Akzentfarbe
            Group("Akzentfarbe") {
                ColorPicker(
                    selected = when (settings.accent) {
                        "custom" -> settings.customHex
                        "blue" -> Presets.BRAND_LIGHT
                        else -> Presets.all.firstOrNull { it.first == settings.accent }?.second ?: Presets.BRAND_LIGHT
                    },
                    onSelect = { value ->
                        vm.settings.update {
                            if (value.equals(Presets.BRAND_LIGHT, ignoreCase = true)) copy(accent = "blue")
                            else copy(accent = "custom", customHex = value)
                        }
                    },
                )
            }

            // MARK: Pro
            Group("") { ProSettingsSection(vm) }

            // MARK: Hilfe & Support
            Group("Hilfe & Support") {
                LinkRow("Support per E-Mail", "mailto:support@pasukistudio.de?subject=Elyra%20Budget%20Support")
            }

            // MARK: Daten übertragen
            Group("Daten übertragen") { DataTransferSection(vm) }

            // MARK: Rechtliches
            Group("Rechtliches") {
                LinkRow("Datenschutz", "https://pasukistudio.de/datenschutz/")
                Divider()
                LinkRow("Nutzungsbedingungen", "https://play.google.com/about/play-terms/")
            }

            // MARK: Über
            Group("Über Elyra Budget") {
                ValueRow("Version", de.pasukistudio.elyrabudget.BuildConfigInfo.VERSION)
                Divider()
                ValueRow("Was ist neu", "") { showWhatsNew = true }
            }
        }
    }

    if (showWhatsNew) WhatsNewSheet { showWhatsNew = false }
    snapshot.household(sharingArea)?.let { SharingSheet(vm, it, onClose = { sharingArea = null }, onLeft = { vm.selectedHousehold.value = null }) }
    if (joining) JoinSheet(vm) { joining = false }

    if (confirmDelete) {
        AlertDialog(
            onDismissRequest = { confirmDelete = false },
            title = { Text("Konto löschen?") },
            text = { Text("Dein Konto und alle Bereiche, die nur dir gehören, werden auf dem Server unwiderruflich gelöscht. Geteilte Bereiche gehen an das dienstälteste Mitglied. Die Daten auf diesem Gerät werden ebenfalls entfernt. Wer sich mit Apple angemeldet hat, beendet die Verbindung zusätzlich in den Apple-ID-Einstellungen.") },
            confirmButton = {
                TextButton(onClick = {
                    confirmDelete = false
                    vm.deleteAccount { result -> result.onFailure { error = it.message } }
                }) { Text("Endgültig löschen", color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { confirmDelete = false }) { Text("Abbrechen") } },
        )
    }
}

/** Ein Abschnitt in den Einstellungen: Überschrift und eine Karte. */
@Composable
private fun Group(title: String, trailing: @Composable () -> Unit = {}, content: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().padding(top = 8.dp)) {
        if (title.isNotEmpty()) Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
            Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold)
            trailing()
        }
        Card(Modifier.padding(top = 6.dp)) { Column(verticalArrangement = Arrangement.spacedBy(10.dp), content = content) }
    }
}

@Composable
private fun LinkRow(title: String, url: String) {
    val context = LocalContext.current
    ValueRow(title, "›") {
        runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, android.net.Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
    }
}
