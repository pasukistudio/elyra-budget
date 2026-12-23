package de.pasukistudio.elyrabudget.ui

import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.takeOrElse
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.BuildConfig
import de.pasukistudio.elyrabudget.BuildConfigInfo
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.Currencies
import de.pasukistudio.elyrabudget.data.CurrencyFeature
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.notify.NotificationSettingsScreen
import de.pasukistudio.elyrabudget.sync.AccountSwitch

/** Eine Seite im Blatt der Einstellungen: oben „Fertig“ (`root`) oder der Pfeil zurück, darunter die Abschnitte. */
@Composable
fun SettingsPage(title: String, onBack: () -> Unit, root: Boolean = false, scroll: ScrollState = rememberScrollState(), content: @Composable ColumnScope.() -> Unit) {
    // Auf der ersten Seite schließt „Zurück“ das Blatt selbst.
    androidx.activity.compose.BackHandler(enabled = !root, onBack = onBack)
    Column(Modifier.fillMaxSize()) {
        if (root) SheetHeader(title, null, onConfirm = onBack, confirmTitle = stringResource(R.string.shell_done))
        else SheetHeader(title, onBack, back = true)
        Column(
            Modifier.weight(1f).fillMaxWidth().imePadding().verticalScroll(scroll).navigationBarsPadding().padding(horizontal = 17.dp).padding(top = 18.dp, bottom = 44.dp),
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

/** Zeile mit Symbol in der Akzentfarbe, Titel, Wert und Pfeil (iOS `SettingsRowLabel`). */
@Composable
fun SettingsRow(
    symbol: String, title: String, value: String? = null, valueColor: Color = Color.Unspecified, chevron: Boolean = true, onClick: () -> Unit,
) {
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    Row(
        Modifier.fillMaxWidth().heightIn(min = 56.dp).clickable(role = Role.Button, onClick = onClick).padding(horizontal = 17.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        AdaptiveStack(Modifier.weight(1f), spacing = 8.dp) {
            Row(Modifier.fill(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                Icon(Icons2.of(symbol), null, tint = MaterialTheme.colorScheme.primary)
                Text(title, style = DesignType.body)
            }
            if (value != null) Text(
                value, if (stacked) Modifier else Modifier.widthIn(max = 180.dp), style = DesignType.subheadline,
                color = valueColor.takeOrElse { grey }.readable(), textAlign = if (stacked) TextAlign.Start else TextAlign.End,
                maxLines = 2, overflow = TextOverflow.Ellipsis,
            )
        }
        if (chevron) Chevron()
    }
}

@Composable
private fun LinkRow(symbol: String, title: String, url: String) {
    val context = LocalContext.current
    SettingsRow(symbol, title) {
        runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
    }
}

private enum class SettingsSubpage { ACCOUNT, SHARED_AREAS, NOTIFICATIONS, QUICK_CAPTURE }

/** Die Einstellungen in der Reihenfolge der iOS-App. */
@Composable
fun AccountScreen(vm: AppViewModel, onBack: () -> Unit, onEdit: (Editor) -> Unit) {
    var page by rememberSaveable { mutableStateOf<SettingsSubpage?>(null) }
    // Der Rollstand der ersten Seite übersteht die Unterseiten.
    val scroll = rememberScrollState()
    val back = { page = null }
    when (page) {
        SettingsSubpage.ACCOUNT -> AccountPage(vm, back)
        SettingsSubpage.SHARED_AREAS -> SharedAreasPage(vm, back)
        SettingsSubpage.NOTIFICATIONS -> NotificationSettingsScreen(vm, back)
        SettingsSubpage.QUICK_CAPTURE -> QuickCaptureScreen(back)
        null -> SettingsHome(vm, scroll, onBack, onEdit) { page = it }
    }
}

@Composable
private fun SettingsHome(vm: AppViewModel, scroll: ScrollState, onBack: () -> Unit, onEdit: (Editor) -> Unit, open: (SettingsSubpage) -> Unit) {
    val snapshot by vm.snapshot.collectAsState()
    val settings by vm.settings.values.collectAsState()
    val selected by vm.selectedHousehold.collectAsState()
    var showAreas by remember { mutableStateOf(false) }
    var showWhatsNew by remember { mutableStateOf(false) }
    var archive by remember { mutableStateOf<Boolean?>(null) }
    // Nur gelesen: welche Bereiche geteilt sind, für die Zahl in der Zeile.
    LaunchedEffect(Unit) { vm.sharing.refresh() }

    SettingsPage(stringResource(R.string.account_settings), onBack, root = true, scroll = scroll) {
        ProfileSection(vm, open) { showAreas = true }
        CurrencySection(vm, snapshot.households.filter { !it.isArchived }.sortedBy { it.sortOrder })
        FormSection(stringResource(R.string.account_appearance)) {
            Box(Modifier.padding(17.dp)) {
                Segmented(
                    listOf(
                        "system" to stringResource(R.string.account_appearance_system), "light" to stringResource(R.string.account_appearance_light),
                        "dark" to stringResource(R.string.account_appearance_dark),
                    ),
                    settings.appearance, onSelect = { raw -> vm.settings.update { copy(appearance = raw) } },
                )
            }
        }
        AccentSection(vm)
        FormSection(stringResource(R.string.account_notifications)) {
            val config by vm.settings.notifications.values.collectAsState()
            SettingsRow("bell.badge.fill", stringResource(R.string.account_notifications), config.summary) { open(SettingsSubpage.NOTIFICATIONS) }
        }
        FormSection(stringResource(R.string.settings_data), footer = stringResource(R.string.account_transfer_data_footer)) {
            DataTransferSection(vm) { budgetsOnly -> archive = budgetsOnly }
        }
        FormSection(stringResource(R.string.settings_help_and_legal)) {
            LinkRow("envelope.fill", stringResource(R.string.account_support_email), "mailto:support@pasukistudio.de?subject=Elyra%20Budget%20Support")
            FormDivider()
            SettingsRow("bolt.fill", stringResource(R.string.capture_settings)) { open(SettingsSubpage.QUICK_CAPTURE) }
            FormDivider()
            SettingsRow("gift.fill", stringResource(R.string.account_whats_new)) { showWhatsNew = true }
            FormDivider()
            LinkRow("hand.raised.fill", stringResource(R.string.account_privacy), "https://pasukistudio.de/datenschutz/")
            FormDivider()
            LinkRow("doc.text.fill", stringResource(R.string.account_terms), "https://play.google.com/about/play-terms/")
        }
        AboutSection()
        if (BuildConfig.DEBUG) DeveloperSection(vm)
    }
    if (showAreas) AreaManagementSheet(vm, snapshot, onEdit = { onEdit(Editor.Area(it)) }, onNew = { onEdit(Editor.Area(null)) }, onClose = { showAreas = false })
    archive?.let { ArchiveScreen(snapshot, vm.repo, { archive = null }, budgetsOnly = it, household = selected) }
    if (showWhatsNew) WhatsNewSheet { showWhatsNew = false }
}

/** Name, Konto, Bereiche und Pro in einer Karte. */
@Composable
private fun ProfileSection(vm: AppViewModel, open: (SettingsSubpage) -> Unit, onAreas: () -> Unit) {
    val snapshot by vm.snapshot.collectAsState()
    val session by vm.session.collectAsState()
    val known by vm.sharing.known.collectAsState()
    val hasPro by vm.isPro.collectAsState()
    val active = snapshot.households.filter { !it.isArchived }
    val state = AccountPageState.of(session != null, vm.settings.dataOwner != null)
    val hasLocalData = remember(snapshot) { AccountSwitch.hasLocalData(vm.store) }
    FormSection(null, footer = if (session == null && hasLocalData) stringResource(R.string.settings_local_only_hint) else null) {
        Row(
            Modifier.fillMaxWidth().padding(start = 17.dp, top = 8.dp, bottom = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons2.of("person.crop.circle.fill"), null, Modifier.size(48.dp), tint = MaterialTheme.colorScheme.primary)
            NameField(vm, Modifier.weight(1f).padding(horizontal = 14.dp))
        }
        FormDivider()
        SettingsRow(
            "person.badge.key.fill", stringResource(R.string.account_account),
            when (state) {
                AccountPageState.SYNCING -> session?.email ?: stringResource(R.string.account_signed_in)
                AccountPageState.SIGNED_OUT_AGAIN -> stringResource(R.string.settings_signed_out_no_sync)
                AccountPageState.SIGNED_OUT -> stringResource(R.string.account_not_signed_in)
            },
            valueColor = if (state == AccountPageState.SIGNED_OUT_AGAIN) DesignColor.warn else Color.Unspecified,
        ) { open(SettingsSubpage.ACCOUNT) }
        FormDivider()
        SettingsRow("square.stack.fill", stringResource(R.string.settings_manage_areas), active.size.toString(), onClick = onAreas)
        FormDivider()
        val shared = active.count { known.statuses[it.id]?.shared == true }
        SettingsRow(
            "person.2.fill", stringResource(R.string.settings_shared_areas),
            if (shared == 0) stringResource(R.string.settings_shared_none) else pluralStringResource(R.plurals.settings_shared_count, shared, shared),
        ) { open(SettingsSubpage.SHARED_AREAS) }
        FormDivider()
        SettingsRow(
            if (hasPro) "checkmark.seal.fill" else "sparkles", "Elyra Budget Pro",
            stringResource(if (hasPro) R.string.settings_pro_active else R.string.settings_pro_discover), chevron = !hasPro,
        ) { vm.paywallFeature.value = Texts.s(R.string.pro_more_features) }
    }
}

/** Der Name als Entwurf: Er wird ohne Leerzeichen am Rand gespeichert, bei „Fertig“ und beim Verlassen der Seite. */
@Composable
private fun NameField(vm: AppViewModel, modifier: Modifier) {
    val saved = vm.settings.values.collectAsState().value.name
    var draft by remember { mutableStateOf(saved) }
    var edited by remember { mutableStateOf(false) }
    // Ein Name vom Abgleich ersetzt keinen, der gerade getippt wird.
    LaunchedEffect(saved) { if (!edited) draft = saved }
    val save = {
        if (edited) {
            edited = false
            draft = draft.trim()
            vm.settings.update { copy(name = draft) }
        }
    }
    val focus = LocalFocusManager.current
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { save() }
    DisposableEffect(Unit) { onDispose { save() } }
    val style = DesignType.title3.copy(fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurface)
    val label = stringResource(R.string.account_your_name)
    BasicTextField(
        draft, { draft = it; edited = true }, modifier.heightIn(min = 48.dp).semantics { contentDescription = label },
        textStyle = style, singleLine = true, cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words, imeAction = ImeAction.Done),
        keyboardActions = KeyboardActions(onDone = { save(); focus.clearFocus() }),
        decorationBox = { field ->
            Box(contentAlignment = Alignment.CenterStart) {
                if (draft.isEmpty()) Text(label, style = style, color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f))
                field()
            }
        },
    )
}

/** Die Währung neuer Bereiche zum Wählen, darunter die der vorhandenen zum Nachsehen. */
@Composable
private fun CurrencySection(vm: AppViewModel, areas: List<Household>) {
    val settings by vm.settings.values.collectAsState()
    FormSection(stringResource(R.string.account_currency), footer = stringResource(R.string.settings_currency_footer)) {
        FormRow(stringResource(R.string.settings_for_new_areas)) {
            MenuValue(
                CurrencyFeature.choicesForOwn(settings.currency).map { Triple<String, String, @Composable (() -> Unit)?>(it, Currencies.title(it), null) },
                settings.currency,
                valueContent = { Text(settings.currency, style = DesignType.body, color = MaterialTheme.colorScheme.onSurfaceVariant) },
                onSelect = { code -> vm.settings.update { copy(currency = code) } },
            )
        }
        for (area in areas) {
            FormDivider()
            Row(
                Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = 17.dp, vertical = 10.dp).semantics(mergeDescendants = true) {},
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                Icon(Icons2.of(area.iconName), null, tint = MaterialTheme.colorScheme.primary)
                Text(area.name, Modifier.weight(1f), style = DesignType.body)
                Text(area.currency, style = DesignType.body, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

@Composable
private fun AccentSection(vm: AppViewModel) {
    val settings by vm.settings.values.collectAsState()
    val pro by vm.isPro.collectAsState()
    var customDialog by remember { mutableStateOf(false) }
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    FormSection(stringResource(R.string.account_accent_color), footer = stringResource(R.string.account_accent_footer)) {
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
            Modifier.fillMaxWidth().heightIn(min = 56.dp).clickable(role = Role.Button) { vm.requirePro(Texts.s(R.string.pro_benefit_colors)) { customDialog = true } }
                .padding(horizontal = 17.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Icon(Icons2.of("paintpalette"), null, tint = MaterialTheme.colorScheme.primary)
            Text(stringResource(R.string.account_custom_color), Modifier.weight(1f), style = DesignType.body)
            if (pro) {
                Box(Modifier.size(28.dp).clip(CircleShape).background(if (settings.accent == "custom") hex(settings.customHex) else grey.copy(alpha = 0.3f)))
            } else {
                ProBadge()
                Icon(Icons2.of("lock.fill"), null, tint = grey)
            }
        }
    }
    if (customDialog) CustomColorDialog(settings.customHex, { customDialog = false }) { value ->
        customDialog = false
        vm.settings.update { copy(accent = "custom", customHex = value) }
    }
}

@Composable
private fun AboutSection() {
    val context = LocalContext.current
    val build = remember {
        runCatching {
            context.packageManager.getPackageInfo(context.packageName, 0)
                .let { if (Build.VERSION.SDK_INT >= 28) it.longVersionCode else @Suppress("DEPRECATION") it.versionCode.toLong() }
        }.getOrDefault(0L)
    }
    FormSection(stringResource(R.string.account_about)) {
        FormRow(stringResource(R.string.account_version)) {
            Text(ScreenTexts.versionLine(BuildConfigInfo.VERSION, build), style = DesignType.body, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        FormDivider()
        LinkRow("chevron.left.forwardslash.chevron.right", stringResource(R.string.account_project_github), "https://github.com/pasukistudio/elyra-budget")
        FormDivider()
        LinkRow("ladybug.fill", stringResource(R.string.account_report_bug), "https://github.com/pasukistudio/elyra-budget/issues")
    }
}

/** Nur in Debug-Builds: Pro zum Testen. */
@Composable
private fun DeveloperSection(vm: AppViewModel) {
    val debugPro by vm.billing.debugPro.collectAsState()
    FormSection(stringResource(R.string.pro_development)) {
        FormRow(stringResource(R.string.pro_for_testing)) { Switch(debugPro, { vm.billing.setDebugPro(it) }) }
    }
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
