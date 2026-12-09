package de.pasukistudio.elyrabudget.ui

import android.content.Intent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.Logout
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.AccountCircle
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.BugReport
import androidx.compose.material.icons.filled.Code
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Email
import androidx.compose.material.icons.filled.PanTool
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.GroupAdd
import androidx.compose.material.icons.filled.Share
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.layout.height
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Palette
import androidx.compose.ui.unit.sp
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
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.AppViewModel
import java.text.DateFormat
import java.util.Date

@Composable
private fun AccountDetailScreen(vm: AppViewModel, onBack: () -> Unit, onEdit: (Editor) -> Unit) {
    val snapshot by vm.snapshot.collectAsState()
    val session by vm.session.collectAsState()
    val status by vm.status.collectAsState()
    val settings by vm.settings.values.collectAsState()
    val selected by vm.selectedHousehold.collectAsState()
    val context = LocalContext.current

    // Anmelden, Abmelden und Konto löschen beginnen ein leeres Formular: keine alte Adresse, kein benutzter Code.
    var email by remember(session?.userId) { mutableStateOf("") }
    var code by remember(session?.userId) { mutableStateOf("") }
    var codeSent by remember(session?.userId) { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var info by remember { mutableStateOf<String?>(null) }
    var sharingArea by remember { mutableStateOf<String?>(null) }
    var joining by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf(false) }
    var confirmSignOut by remember { mutableStateOf(false) }
    val authError by vm.authError.collectAsState()

    SettingsPage(stringResource(R.string.account_account), onBack) {
            // MARK: Konto
            val current = session
            if (current == null) {
                FormCard {
                    Text(
                        stringResource(R.string.account_signed_out_intro),
                        style = MaterialTheme.typography.bodyLarge, modifier = Modifier.padding(17.dp),
                    )
                }
                FormSection(
                    stringResource(R.string.account_with_email),
                    footer = stringResource(R.string.account_with_email_footer),
                ) {
                    if (!codeSent) {
                        FormTextField(email, { email = it }, stringResource(R.string.account_email_address), keyboardType = KeyboardType.Email)
                        FormDivider()
                        SettingsAction(Icons.Filled.Email, stringResource(R.string.account_send_code), tint = if (email.contains("@") && !busy) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.5f)) {
                            if (email.contains("@") && !busy) {
                                busy = true; error = null
                                vm.requestCode(email) { result ->
                                    busy = false
                                    result.onSuccess { codeSent = true }.onFailure { error = it.message }
                                }
                            }
                        }
                    } else {
                        FormTextField(code, { code = it.filter(Char::isDigit).take(10) }, stringResource(R.string.account_code_from_email), keyboardType = KeyboardType.NumberPassword)
                        FormDivider()
                        SettingsAction(Icons.Filled.Email, stringResource(R.string.account_sign_in), tint = if (code.length >= 6 && !busy) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.5f)) {
                            if (code.length >= 6 && !busy) {
                                busy = true; error = null
                                vm.verifyCode(email, code) { result ->
                                    busy = false
                                    result.onFailure { error = it.message }
                                }
                            }
                        }
                        FormDivider()
                        SettingsAction(Icons.Filled.Edit, stringResource(R.string.account_other_address)) { codeSent = false; code = "" }
                    }
                }
                (error ?: authError)?.let { Text(it, color = MaterialTheme.colorScheme.error, modifier = Modifier.padding(horizontal = 17.dp)) }
            }
            if (current != null) {
                val last = status.lastSuccess
                FormSection(stringResource(R.string.account_account)) {
                    // Die Adresse bekommt den Rest der Zeile und wird notfalls in der Mitte gekürzt; das Wort links bricht nicht um.
                    Row(
                        Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = 17.dp),
                        verticalAlignment = androidx.compose.ui.Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Text(stringResource(R.string.account_signed_in_as), style = MaterialTheme.typography.bodyLarge, maxLines = 1)
                        Text(
                            current.email ?: stringResource(R.string.account_signed_in), Modifier.weight(1f), color = MaterialTheme.colorScheme.onSurfaceVariant,
                            textAlign = androidx.compose.ui.text.style.TextAlign.End, maxLines = 1,
                            overflow = androidx.compose.ui.text.style.TextOverflow.MiddleEllipsis,
                        )
                    }
                }
                FormSection(
                    stringResource(R.string.account_sync),
                    footer = if (!vm.settings.autoSync) stringResource(R.string.account_sync_footer_manual) else null,
                ) {
                    FormRow(stringResource(R.string.account_last_synced)) {
                        if (status.running) androidx.compose.material3.CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                        else Text(
                            if (last != null) DateFormat.getTimeInstance(DateFormat.SHORT, Texts.locale).format(Date(last)) else stringResource(R.string.account_never),
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                    FormDivider()
                    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).clickable(enabled = !status.running) { vm.viewModelScopeSync() }.padding(horizontal = 17.dp), verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                        Text(stringResource(R.string.account_sync_now), color = if (status.running) MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.5f) else MaterialTheme.colorScheme.primary, style = MaterialTheme.typography.bodyLarge)
                    }
                    FormDivider()
                    FormRow(stringResource(R.string.account_sync_automatically)) {
                        androidx.compose.material3.Switch(checked = vm.settings.autoSync, onCheckedChange = { vm.settings.autoSync = it })
                    }
                    for (problem in status.problems) {
                        FormDivider()
                        Text(problem, color = MaterialTheme.colorScheme.error, modifier = Modifier.padding(17.dp))
                    }
                }
                if (status.heldDeletions.isNotEmpty()) FormCard {
                    Column(Modifier.padding(17.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) { HeldDeletionCards(vm) }
                }
                if (status.lostAreaList.isNotEmpty()) FormCard {
                    Column(Modifier.padding(17.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) { LostAreaCards(vm) }
                }
                FormSection(stringResource(R.string.account_sharing), footer = stringResource(R.string.account_sharing_footer)) {
                    val area = snapshot.household(selected)
                    if (area != null) {
                        SettingsAction(Icons.Filled.Share, stringResource(R.string.account_share_members_named, area.name)) { sharingArea = area.id }
                        FormDivider()
                    }
                    SettingsAction(Icons.Filled.GroupAdd, stringResource(R.string.account_join_area)) { joining = true }
                }
                FormCard {
                    SettingsAction(Icons.AutoMirrored.Filled.Logout, stringResource(R.string.account_sign_out)) { confirmSignOut = true }
                }
                FormSection(null, footer = stringResource(R.string.account_delete_footer)) {
                    SettingsAction(Icons.Filled.Delete, stringResource(R.string.account_delete_account), tint = MaterialTheme.colorScheme.error) { confirmDelete = true }
                }
                info?.let { Text(it, modifier = Modifier.padding(horizontal = 17.dp)) }
                error?.let { Text(it, color = MaterialTheme.colorScheme.error, modifier = Modifier.padding(horizontal = 17.dp)) }
                snapshot.household(selected)?.let { area ->
                    Box(Modifier.padding(horizontal = 17.dp)) { AreaRemovalSection(vm, area, isLast = snapshot.households.size <= 1) }
                }
            }

            // MARK: Bereiche
            // Wie iOS erst mit Konto: Ohne Anmeldung zeigt die Seite nur die Anmeldung (Bereiche gibt es im Menü oben links).
            if (current != null) Group(stringResource(R.string.account_areas), trailing = { TextButton(onClick = { onEdit(Editor.Area(null)) }) { Text(stringResource(R.string.account_new)) } }) {
                for (household in snapshot.households) {
                    ListRow(
                        household.iconName, household.colorHex, household.name,
                        subtitle = if (household.isArchived) stringResource(R.string.account_archived) else null,
                        onClick = { onEdit(Editor.Area(household)) },
                    )
                }
            }

    }

    snapshot.household(sharingArea)?.let { SharingSheet(vm, it, onClose = { sharingArea = null }, onLeft = { vm.selectedHousehold.value = null }) }
    if (joining) JoinSheet(vm) { joining = false }

    if (confirmSignOut) {
        AlertDialog(
            onDismissRequest = { confirmSignOut = false },
            title = { Text(stringResource(R.string.account_sign_out_title)) },
            text = { Text(stringResource(R.string.account_sign_out_message)) },
            confirmButton = {
                TextButton(onClick = { confirmSignOut = false; vm.signOut() }) { Text(stringResource(R.string.account_sign_out), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { confirmSignOut = false }) { Text(stringResource(R.string.account_cancel)) } },
        )
    }
    if (confirmDelete) {
        AlertDialog(
            onDismissRequest = { confirmDelete = false },
            title = { Text(stringResource(R.string.account_delete_title)) },
            text = { Text(stringResource(R.string.account_delete_message)) },
            confirmButton = {
                TextButton(onClick = {
                    confirmDelete = false
                    vm.deleteAccount { result -> result.onFailure { error = it.message } }
                }) { Text(stringResource(R.string.account_delete_account), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { confirmDelete = false }) { Text(stringResource(R.string.account_cancel)) } },
        )
    }
}

/** Ein Abschnitt in den Einstellungen: graue Überschrift, weiße Karte. */
@Composable
private fun Group(title: String, trailing: @Composable () -> Unit = {}, content: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (title.isNotEmpty()) Row(Modifier.fillMaxWidth().padding(horizontal = 17.dp), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
            Text(title, fontSize = 20.sp, fontWeight = androidx.compose.ui.text.font.FontWeight.Bold, color = MaterialTheme.colorScheme.onSurfaceVariant)
            trailing()
        }
        FormCard { Column(Modifier.padding(17.dp), verticalArrangement = Arrangement.spacedBy(12.dp), content = content) }
    }
}

/** Seite mit rundem Zurück-Knopf und Titel in der Mitte, darunter die Abschnitte. */
@Composable
fun SettingsPage(title: String, onBack: () -> Unit, content: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit) {
    androidx.activity.compose.BackHandler(onBack = onBack)
    Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).statusBarsPadding()) {
        androidx.compose.foundation.layout.Box(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), contentAlignment = androidx.compose.ui.Alignment.Center) {
            androidx.compose.foundation.layout.Box(Modifier.align(androidx.compose.ui.Alignment.CenterStart)) {
                RoundBarButton(stringResource(R.string.account_back), onBack) { Icon(Icons.AutoMirrored.Filled.KeyboardArrowLeft, null, tint = MaterialTheme.colorScheme.primary) }
            }
            Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold)
        }
        Column(
            Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 17.dp).padding(top = 18.dp, bottom = 44.dp),
            verticalArrangement = Arrangement.spacedBy(26.dp), content = content,
        )
    }
}

/** Zeile mit Symbol und Text in der Akzentfarbe, wie ein Button in einem iOS-Formular. */
@Composable
fun SettingsAction(icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, tint: androidx.compose.ui.graphics.Color = androidx.compose.ui.graphics.Color.Unspecified, onClick: () -> Unit) {
    val color = if (tint == androidx.compose.ui.graphics.Color.Unspecified) MaterialTheme.colorScheme.primary else tint
    Row(
        Modifier.fillMaxWidth().heightIn(min = 56.dp).clickable(onClick = onClick).padding(horizontal = 17.dp),
        verticalAlignment = androidx.compose.ui.Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Icon(icon, null, tint = color)
        Text(title, color = color, style = MaterialTheme.typography.bodyLarge)
    }
}

@Composable
private fun LinkRow(icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, url: String) {
    val context = LocalContext.current
    SettingsAction(icon, title) {
        runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, android.net.Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
    }
}

/** Die Einstellungen in der Reihenfolge der iOS-App; „Konto“ öffnet die eigene Kontoseite. */
@Composable
fun AccountScreen(vm: AppViewModel, onBack: () -> Unit, onEdit: (Editor) -> Unit) {
    val session by vm.session.collectAsState()
    val settings by vm.settings.values.collectAsState()
    var showAccount by remember { mutableStateOf(false) }
    var showNotifications by remember { mutableStateOf(false) }
    var showWhatsNew by remember { mutableStateOf(false) }
    if (showAccount) { AccountDetailScreen(vm, { showAccount = false }, onEdit); return }
    if (showNotifications) { de.pasukistudio.elyrabudget.notify.NotificationSettingsScreen(vm) { showNotifications = false }; return }
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    SettingsPage(stringResource(R.string.account_settings), onBack) {
        FormSection(stringResource(R.string.account_profile)) {
            FormTextField(settings.name, { value -> vm.settings.update { copy(name = value) } }, stringResource(R.string.account_your_name))
        }
        FormCard {
            Row(
                Modifier.fillMaxWidth().clickable { showAccount = true }.padding(horizontal = 17.dp, vertical = 14.dp),
                verticalAlignment = androidx.compose.ui.Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                Icon(Icons.Filled.AccountCircle, null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(30.dp))
                Column(Modifier.weight(1f)) {
                    Text(stringResource(R.string.account_account), style = MaterialTheme.typography.bodyLarge)
                    Text(session?.let { it.email ?: stringResource(R.string.account_signed_in) } ?: stringResource(R.string.account_not_signed_in), style = MaterialTheme.typography.bodyMedium, color = grey)
                }
                Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = grey.copy(alpha = 0.6f))
            }
        }
        FormSection(stringResource(R.string.account_appearance)) {
            Box(Modifier.padding(17.dp)) {
                Segmented(listOf("system" to stringResource(R.string.account_appearance_system), "light" to stringResource(R.string.account_appearance_light), "dark" to stringResource(R.string.account_appearance_dark)), settings.appearance, onSelect = { raw -> vm.settings.update { copy(appearance = raw) } })
            }
        }
        FormSection(stringResource(R.string.account_currency)) {
            val currencyNames = listOf(
                "EUR" to stringResource(R.string.account_currency_eur), "USD" to stringResource(R.string.account_currency_usd),
                "GBP" to stringResource(R.string.account_currency_gbp), "CHF" to stringResource(R.string.account_currency_chf),
            )
            FormRow(stringResource(R.string.account_main_currency)) {
                MenuValue(
                    currencyNames
                        .map { Triple<String, String, @Composable (() -> Unit)?>(it.first, it.second, null) },
                    settings.currency,
                    valueContent = { Text((currencyNames.firstOrNull { it.first == settings.currency } ?: currencyNames.first()).second, color = MaterialTheme.colorScheme.primary) },
                    onSelect = { code -> vm.settings.update { copy(currency = code) } },
                )
            }
        }
        FormSection(stringResource(R.string.account_notifications)) {
            de.pasukistudio.elyrabudget.notify.NotificationSettingsRow(vm) { showNotifications = true }
        }
        FormSection(stringResource(R.string.account_accent_color), footer = stringResource(R.string.account_accent_footer)) {
            val pro by vm.isPro.collectAsState()
            var customDialog by remember { mutableStateOf(false) }
            Column {
                Box(Modifier.padding(17.dp)) {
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
                FormDivider()
                Row(
                    Modifier.fillMaxWidth().heightIn(min = 56.dp).clickable { vm.requirePro(Texts.s(R.string.pro_benefit_colors)) { customDialog = true } }.padding(horizontal = 17.dp),
                    verticalAlignment = androidx.compose.ui.Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp),
                ) {
                    Icon(Icons.Filled.Palette, null, tint = MaterialTheme.colorScheme.primary)
                    Text(stringResource(R.string.account_custom_color), Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
                    if (pro) {
                        Box(Modifier.size(28.dp).clip(androidx.compose.foundation.shape.CircleShape).background(if (settings.accent == "custom") hex(settings.customHex) else grey.copy(alpha = 0.3f)))
                    } else {
                        Text(
                            stringResource(R.string.account_pro_badge), fontSize = 12.sp, fontWeight = androidx.compose.ui.text.font.FontWeight.Bold, color = MaterialTheme.colorScheme.primary,
                            modifier = Modifier.clip(androidx.compose.foundation.shape.CircleShape).background(MaterialTheme.colorScheme.primary.copy(alpha = 0.15f)).padding(horizontal = 8.dp, vertical = 4.dp),
                        )
                        Icon(Icons.Filled.Lock, null, tint = grey)
                    }
                }
            }
            if (customDialog) CustomColorDialog(settings.customHex, { customDialog = false }) { value ->
                customDialog = false
                vm.settings.update { copy(accent = "custom", customHex = value) }
            }
        }
        FormSection("Elyra Budget Pro") { ProSettingsSection(vm) }
        FormSection(stringResource(R.string.account_help_support)) {
            LinkRow(Icons.Filled.Email, stringResource(R.string.account_support_email), "mailto:support@pasukistudio.de?subject=Elyra%20Budget%20Support")
        }
        FormSection(stringResource(R.string.account_transfer_data), footer = stringResource(R.string.account_transfer_data_footer)) { DataTransferSection(vm) }
        FormSection(stringResource(R.string.account_legal)) {
            LinkRow(Icons.Filled.PanTool, stringResource(R.string.account_privacy), "https://pasukistudio.de/datenschutz/")
            FormDivider()
            LinkRow(Icons.Filled.Description, stringResource(R.string.account_terms), "https://play.google.com/about/play-terms/")
        }
        FormSection(stringResource(R.string.account_about)) {
            val appContext = androidx.compose.ui.platform.LocalContext.current
            val build = remember { runCatching { appContext.packageManager.getPackageInfo(appContext.packageName, 0).let { if (android.os.Build.VERSION.SDK_INT >= 28) it.longVersionCode else @Suppress("DEPRECATION") it.versionCode.toLong() } }.getOrDefault(0L) }
            FormRow(stringResource(R.string.account_version)) { Text(ScreenTexts.versionLine(de.pasukistudio.elyrabudget.BuildConfigInfo.VERSION, build), color = grey) }
            FormDivider()
            SettingsAction(Icons.Filled.AutoAwesome, stringResource(R.string.account_whats_new)) { showWhatsNew = true }
            FormDivider()
            LinkRow(Icons.Filled.Code, stringResource(R.string.account_project_github), "https://github.com/pasukistudio/elyra-budget")
            FormDivider()
            LinkRow(Icons.Filled.BugReport, stringResource(R.string.account_report_bug), "https://github.com/pasukistudio/elyra-budget/issues")
        }
    }
    if (showWhatsNew) WhatsNewSheet { showWhatsNew = false }
}

/** Eigene Akzentfarbe (Pro): Regler für Rot, Grün und Blau mit Vorschau. */
@Composable
internal fun CustomColorDialog(start: String, onDismiss: () -> Unit, onPick: (String) -> Unit) {
    val initial = hex(start)
    var r by remember { mutableStateOf(initial.red) }
    var g by remember { mutableStateOf(initial.green) }
    var b by remember { mutableStateOf(initial.blue) }
    val color = androidx.compose.ui.graphics.Color(r, g, b)
    fun code() = "#%02X%02X%02X".format((r * 255).toInt(), (g * 255).toInt(), (b * 255).toInt())
    androidx.compose.material3.AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.account_custom_color)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Box(Modifier.fillMaxWidth().height(48.dp).clip(androidx.compose.foundation.shape.RoundedCornerShape(14.dp)).background(color))
                Text(code(), color = MaterialTheme.colorScheme.onSurfaceVariant)
                androidx.compose.material3.Slider(r, { r = it })
                androidx.compose.material3.Slider(g, { g = it })
                androidx.compose.material3.Slider(b, { b = it })
            }
        },
        confirmButton = { androidx.compose.material3.TextButton(onClick = { onPick(code()) }) { Text(stringResource(R.string.account_apply)) } },
        dismissButton = { androidx.compose.material3.TextButton(onClick = onDismiss) { Text(stringResource(R.string.account_cancel)) } },
    )
}

/**
 * Nach der Anmeldung mit einem anderen Konto: Auf dem Gerät liegt Ungesendetes des
 * bisherigen Kontos. Der Abgleich wartet, bis die Person entschieden hat. Nichts
 * wird ohne Sicherung entfernt, und nichts wird ohne Zustimmung ins neue Konto kopiert.
 */
@Composable
fun AccountSwitchDialog(vm: AppViewModel) {
    val question by vm.switchQuestion.collectAsState()
    var saved by remember { mutableStateOf<String?>(null) }
    var failure by remember { mutableStateOf<String?>(null) }

    question?.let { open ->
        AlertDialog(
            onDismissRequest = {},
            title = { Text(stringResource(R.string.account_switch_title)) },
            text = {
                val unsent = pluralStringResource(R.plurals.account_switch_unsent, open.unsent, open.unsent)
                Text(stringResource(R.string.account_switch_message, unsent))
            },
            confirmButton = {
                TextButton(onClick = {
                    vm.keepDataForSwitch { result ->
                        result.onFailure { failure = it.message ?: Texts.s(R.string.account_switch_keep_failed) }
                    }
                }) { Text(stringResource(R.string.account_switch_keep)) }
            },
            dismissButton = {
                androidx.compose.foundation.layout.Row {
                    TextButton(onClick = { vm.cancelSwitch() }) { Text(stringResource(R.string.account_cancel)) }
                    TextButton(onClick = {
                        vm.resetDeviceForSwitch { result ->
                            result.onSuccess { saved = it }.onFailure { failure = it.message ?: Texts.s(R.string.account_switch_backup_failed) }
                        }
                    }) { Text(stringResource(R.string.account_switch_reset), color = MaterialTheme.colorScheme.error) }
                }
            },
        )
    }
    val taken by vm.takeoverResult.collectAsState()
    taken?.let { outcome ->
        AlertDialog(
            onDismissRequest = { vm.takeoverResult.value = null },
            title = { Text(stringResource(R.string.account_switch_kept_title)) },
            text = { Text(takeoverSummary(outcome)) },
            confirmButton = { TextButton(onClick = { vm.takeoverResult.value = null }) { Text(stringResource(R.string.account_ok)) } },
        )
    }
    saved?.let { path ->
        val context = androidx.compose.ui.platform.LocalContext.current
        AlertDialog(
            onDismissRequest = { saved = null },
            title = { Text(stringResource(R.string.account_switch_saved_title)) },
            text = { Text(stringResource(R.string.account_switch_saved_message, de.pasukistudio.elyrabudget.sync.AccountSwitch.BACKUPS_KEPT)) },
            confirmButton = {
                TextButton(onClick = { shareBackup(context, java.io.File(path)) }) { Text(stringResource(R.string.account_switch_save_backup)) }
            },
            dismissButton = { TextButton(onClick = { saved = null }) { Text(stringResource(R.string.account_switch_done)) } },
        )
    }
    failure?.let { text ->
        AlertDialog(
            onDismissRequest = { failure = null },
            title = { Text(stringResource(R.string.account_switch_failed_title)) },
            text = { Text(stringResource(R.string.account_switch_failed_message, text)) },
            confirmButton = { TextButton(onClick = { failure = null }) { Text(stringResource(R.string.account_ok)) } },
        )
    }
}

/** Was die Übernahme getan hat, in Worten für die Person. */
internal fun takeoverSummary(outcome: de.pasukistudio.elyrabudget.sync.AccountTakeover.Result): String = buildString {
    val areas = outcome.areasCopied + outcome.areasKept
    val others = outcome.rows - outcome.transactions
    append(
        Texts.s(
            R.string.account_takeover_summary,
            Texts.n(R.plurals.account_takeover_areas, areas),
            Texts.n(R.plurals.account_takeover_transactions, outcome.transactions),
            Texts.n(R.plurals.account_takeover_others, others),
        ),
    )
    if (outcome.areasSkipped > 0) append("\n" + Texts.n(R.plurals.account_takeover_skipped, outcome.areasSkipped))
    if (outcome.receiptsCopied > 0) append("\n" + Texts.n(R.plurals.account_takeover_receipts_copied, outcome.receiptsCopied))
    if (outcome.receiptsMissing > 0) append("\n" + Texts.n(R.plurals.account_takeover_receipts_missing, outcome.receiptsMissing))
}
