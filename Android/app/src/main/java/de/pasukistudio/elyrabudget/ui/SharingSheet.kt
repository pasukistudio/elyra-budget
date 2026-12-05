package de.pasukistudio.elyrabudget.ui

import android.content.Intent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Block
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.viewModelScope
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.sync.AccountAreaStatus
import de.pasukistudio.elyrabudget.sync.AccountRemovalText
import de.pasukistudio.elyrabudget.sync.AreaMember
import de.pasukistudio.elyrabudget.sync.Invitation
import de.pasukistudio.elyrabudget.sync.SharingText
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

private val orange = Color(0xFFFF9500)

/** Ein Vollbild-Fenster mit Titelleiste, wie ein Sheet in der iOS-App. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun FullScreenSheet(title: String, close: String, closeIsAction: Boolean, onClose: () -> Unit, content: @Composable () -> Unit) {
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
            Scaffold(
                containerColor = MaterialTheme.colorScheme.background,
                topBar = {
                    TopAppBar(
                        title = { Text(title) },
                        navigationIcon = { if (!closeIsAction) TextButton(onClick = onClose) { Text(close) } },
                        actions = { if (closeIsAction) TextButton(onClick = onClose) { Text(close) } },
                    )
                },
            ) { padding ->
                Column(
                    Modifier.padding(padding).fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) { content() }
            }
        }
    }
}

@Composable
private fun Problem(message: String?) {
    if (message == null) return
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(Icons.Filled.Warning, null, tint = orange)
        Text(SharingText.problem(message), color = orange)
    }
}

@Composable
private fun Footer(text: String) =
    Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)

/**
 * „Teilen & Mitglieder“ (`AccountSharingView`): wer den Bereich teilt, Einladen, Übergeben,
 * Entfernen und Verlassen. [onLeft] folgt, wenn die Person den Bereich verlassen hat und er
 * vom Gerät genommen wurde.
 */
@Composable
fun SharingSheet(vm: AppViewModel, household: Household, onClose: () -> Unit, onLeft: () -> Unit = {}) {
    val session by vm.session.collectAsState()
    val signedIn = session != null
    val context = LocalContext.current
    var members by remember { mutableStateOf<List<AreaMember>>(emptyList()) }
    var code by remember { mutableStateOf<String?>(null) }
    var problem by remember { mutableStateOf<String?>(null) }
    var working by remember { mutableStateOf(false) }
    var removing by remember { mutableStateOf<AreaMember?>(null) }
    var handingOver by remember { mutableStateOf<AreaMember?>(null) }
    var confirmingLeave by remember { mutableStateOf(false) }

    val me = members.firstOrNull { it.isMe }
    // Ein Bereich, den das Konto noch nicht hat, gehört dem, der ihn teilt.
    val isOwner = me?.isOwner ?: true

    suspend fun load() {
        if (!signedIn) return
        try {
            // Der Abgleich sendet den Namen, den die anderen hier sehen.
            vm.syncNow()
            members = vm.areas.members(household.id)
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            problem = vm.areas.message(error)
        }
    }

    fun work(block: suspend () -> Unit) {
        working = true
        problem = null
        vm.viewModelScope.launch {
            try {
                block()
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                problem = vm.areas.message(error)
            } finally {
                working = false
            }
        }
    }

    LaunchedEffect(signedIn) { load() }

    // „Persönlich“ lässt sich nicht teilen, außer es ist schon im Konto geteilt.
    val staysPrivate = household.isPersonal && members.size <= 1

    FullScreenSheet("Teilen & Mitglieder", "Fertig", closeIsAction = true, onClose = onClose) {
        when {
            !signedIn -> Text("Melde dich unter „Konto“ an, um Bereiche zu teilen.", color = MaterialTheme.colorScheme.onSurfaceVariant)
            staysPrivate -> {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(Icons.Filled.Lock, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    Text("Nur für dich", color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                Footer("„Persönlich“ lässt sich nicht teilen. Zum gemeinsamen Nutzen lege einen eigenen Bereich an.")
            }
            else -> {
                if (members.isNotEmpty()) {
                    Text("Mitglieder", style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    for (member in members) MemberRow(member, isOwner, onHandOver = { handingOver = member }, onRemove = { removing = member })
                    HorizontalDivider()
                }
                if (isOwner) {
                    val shown = code
                    if (shown != null) {
                        SelectionContainer {
                            Text(
                                shown, Modifier.fillMaxWidth(), style = MaterialTheme.typography.headlineSmall,
                                fontFamily = FontFamily.Monospace, textAlign = TextAlign.Center,
                            )
                        }
                        Button(
                            onClick = {
                                val send = Intent(Intent.ACTION_SEND).setType("text/plain")
                                    .putExtra(Intent.EXTRA_TEXT, SharingText.invitation(household.name, shown))
                                context.startActivity(Intent.createChooser(send, null))
                            },
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Icon(Icons.Filled.Share, null, Modifier.size(18.dp))
                            Text("  Einladung verschicken")
                        }
                        OutlinedButton(
                            onClick = { work { vm.areas.revokeInvitations(household.id); code = null } },
                            enabled = !working, modifier = Modifier.fillMaxWidth(),
                        ) { Text("Code zurückziehen", color = MaterialTheme.colorScheme.error) }
                        Footer("Der Code gilt sieben Tage und für eine Person. Zurückziehen macht alle noch nicht benutzten Codes dieses Bereichs ungültig.")
                    } else {
                        Text("Wer mit deinem Code beitritt, sieht alles in „${household.name}“ – Buchungen, Notizen und Belege – und kann es ändern. Alle im Bereich sehen deinen Namen aus den Einstellungen.")
                        Button(
                            enabled = !working,
                            onClick = {
                                // Einladen braucht Pro; Beitreten und Verlassen sind frei.
                                vm.requirePro("Haushalt teilen") {
                                    work {
                                        code = vm.areas.invite(household.id)
                                        load()
                                    }
                                }
                            },
                            modifier = Modifier.fillMaxWidth(),
                        ) { Text(if (working) "Wird erstellt …" else "Einladungscode erstellen") }
                    }
                } else {
                    OutlinedButton(
                        onClick = { confirmingLeave = true }, enabled = !working, modifier = Modifier.fillMaxWidth(),
                    ) { Text("Bereich verlassen", color = MaterialTheme.colorScheme.error) }
                    Footer("Der Bereich verschwindet von diesem Gerät. Die anderen behalten alles.")
                }
            }
        }
        if (working) Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { CircularProgressIndicator(Modifier.size(24.dp)) }
        Problem(problem)
    }

    removing?.let { member ->
        AlertDialog(
            onDismissRequest = { removing = null },
            title = { Text("Aus dem Bereich entfernen?") },
            text = { Text("${member.title} bekommt keine Änderungen mehr. Was schon auf dem anderen Gerät liegt, bleibt dort.") },
            confirmButton = {
                TextButton(onClick = {
                    removing = null
                    work { vm.areas.remove(member, household.id); code = null; load() }
                }) { Text("Entfernen", color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { removing = null }) { Text("Abbrechen") } },
        )
    }
    handingOver?.let { member ->
        AlertDialog(
            onDismissRequest = { handingOver = null },
            title = { Text("Bereich übergeben?") },
            text = {
                Text("${member.title} verwaltet „${household.name}“ dann und kann einladen, Mitglieder entfernen und den Bereich für alle löschen. Du bleibst Mitglied und kannst ihn verlassen. Zurück bekommst du die Verwaltung nur, wenn sie dir übergeben wird.")
            },
            confirmButton = {
                TextButton(onClick = {
                    handingOver = null
                    work { vm.areas.handOver(member, household.id); code = null; load() }
                }) { Text("Übergeben") }
            },
            dismissButton = { TextButton(onClick = { handingOver = null }) { Text("Abbrechen") } },
        )
    }
    if (confirmingLeave) {
        AlertDialog(
            onDismissRequest = { confirmingLeave = false },
            title = { Text("Bereich verlassen?") },
            text = { Text("„${household.name}“ wird von diesem Gerät entfernt. Zurück kommst du nur mit einem neuen Einladungscode.") },
            confirmButton = {
                TextButton(onClick = {
                    confirmingLeave = false
                    val self = me ?: return@TextButton
                    work {
                        vm.areas.leave(self, household.id)
                        onLeft()
                        onClose()
                    }
                }) { Text("Verlassen", color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { confirmingLeave = false }) { Text("Abbrechen") } },
        )
    }
}

private val joinedFormat: DateTimeFormatter = DateTimeFormatter.ofLocalizedDate(FormatStyle.LONG)

@Composable
private fun MemberRow(member: AreaMember, isOwner: Boolean, onHandOver: () -> Unit, onRemove: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(member.title)
            val subtitle = when {
                member.isOwner -> "Verwaltet den Bereich"
                member.joined != null -> "Dabei seit " + joinedFormat.format(member.joined.atZone(ZoneId.systemDefault()))
                else -> null
            }
            if (subtitle != null) Text(subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if (isOwner && !member.isMe) {
            Box {
                IconButton(onClick = { menu = true }) { Icon(Icons.Filled.MoreHoriz, "${member.title} verwalten") }
                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    DropdownMenuItem(text = { Text("Bereich übergeben") }, onClick = { menu = false; onHandOver() })
                    DropdownMenuItem(
                        text = { Text("Entfernen", color = MaterialTheme.colorScheme.error) },
                        leadingIcon = { Icon(Icons.Filled.Block, null, tint = MaterialTheme.colorScheme.error) },
                        onClick = { menu = false; onRemove() },
                    )
                }
            }
        }
    }
}

/** „Bereich beitreten“ (`AccountJoinView`); Beitreten ist frei. */
@Composable
fun JoinSheet(vm: AppViewModel, onClose: () -> Unit) {
    val session by vm.session.collectAsState()
    var code by remember { mutableStateOf("") }
    var working by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<String?>(null) }

    FullScreenSheet("Bereich beitreten", "Abbrechen", closeIsAction = false, onClose = onClose) {
        if (session == null) {
            Text("Melde dich unter „Konto“ an, um einem Bereich beizutreten.", color = MaterialTheme.colorScheme.onSurfaceVariant)
        } else {
            OutlinedTextField(
                code, { code = it }, label = { Text("Einladungscode") }, singleLine = true, enabled = !working,
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Characters, autoCorrectEnabled = false),
                modifier = Modifier.fillMaxWidth(),
            )
            Button(
                enabled = Invitation.normalize(code).length == 12 && !working,
                onClick = {
                    working = true
                    problem = null
                    vm.joinWithCode(code) { result ->
                        working = false
                        result.onSuccess { onClose() }.onFailure { problem = it.message }
                    }
                },
                modifier = Modifier.fillMaxWidth(),
            ) { Text(if (working) "Tritt bei …" else "Beitreten") }
            Footer("Den Code bekommst du von der Person, die den Bereich verwaltet. Alle im Bereich sehen deinen Namen aus den Einstellungen.")
        }
        Problem(problem)
    }
}

/**
 * Bereich löschen am Ende der Bereichsseite (`AccountAreaRemovalRows`): Je nach Stand im
 * Konto für alle, nur vom Gerät oder gar nicht. [onRemoved] folgt, wenn er weg ist.
 */
@Composable
fun AreaRemovalSection(vm: AppViewModel, household: Household, isLast: Boolean = false, onRemoved: () -> Unit = {}) {
    val session by vm.session.collectAsState()
    var status by remember(household.id, session) { mutableStateOf<AccountAreaStatus>(AccountAreaStatus.Checking) }
    var confirming by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(household.id, session) { status = vm.areas.status(household.id) }

    if (vm.areas.isPermanent(household.id)) {
        Text(
            "„Persönlich“ bleibt immer erhalten und lässt sich weder archivieren noch löschen.",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        return
    }
    val current = status
    if (current == AccountAreaStatus.Checking) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Konto wird geprüft", color = MaterialTheme.colorScheme.onSurfaceVariant)
            CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
        }
        return
    }
    if (current == AccountAreaStatus.Member) {
        Text(
            "Diesen Bereich verwaltet jemand anderes. Du kannst ihn unter „Teilen & Mitglieder“ verlassen.",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        return
    }
    val text = AccountRemovalText.of(current, household.name, vm.areas.contents(household.id).summary) ?: return
    OutlinedButton(onClick = { confirming = true }, enabled = !isLast && !deleting, modifier = Modifier.fillMaxWidth()) {
        Icon(Icons.Filled.Delete, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.error)
        Text(if (deleting) "  Wird gelöscht …" else "  ${text.button}", color = MaterialTheme.colorScheme.error)
    }
    Problem(problem)
    if (confirming) {
        AlertDialog(
            onDismissRequest = { confirming = false },
            title = { Text("${text.button}?") },
            text = { Text("${text.message}\n\nEine Sicherung kannst du vorher in den Einstellungen mit „Backup exportieren“ erstellen.") },
            confirmButton = {
                TextButton(onClick = {
                    confirming = false
                    deleting = true
                    problem = null
                    vm.viewModelScope.launch {
                        try {
                            if (current is AccountAreaStatus.Owner) vm.areas.deleteEverywhere(household.id)
                            else vm.areas.deleteLostFromDevice(household.id)
                            onRemoved()
                        } catch (error: CancellationException) {
                            throw error
                        } catch (error: Exception) {
                            problem = vm.areas.message(error)
                        } finally {
                            deleting = false
                        }
                    }
                }) { Text(text.confirm, color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { confirming = false }) { Text("Abbrechen") } },
        )
    }
}

/** Bereiche, deren Upload anhält, weil er viel auf einmal löschen würde, mit den zwei Wegen, es zu klären. */
@Composable
fun HeldDeletionCards(vm: AppViewModel) {
    val status by vm.status.collectAsState()
    for (held in status.heldDeletions) key(held.id) {
        var confirming by remember(held.id) { mutableStateOf(false) }
        var problem by remember(held.id) { mutableStateOf<String?>(null) }
        fun settle(action: suspend () -> Unit) {
            vm.viewModelScope.launch {
                try {
                    action()
                } catch (error: CancellationException) {
                    throw error
                } catch (error: Exception) {
                    problem = vm.areas.message(error)
                }
            }
        }
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Filled.Warning, null, tint = orange)
                Text("In „${held.name}“ fehlen ${held.count} Einträge, die im Konto noch da sind. Der Abgleich dieses Bereichs wartet auf dich.", color = orange)
            }
            OutlinedButton(onClick = { settle { vm.restoreMissing(held.id) } }, modifier = Modifier.fillMaxWidth()) {
                Text("Aus dem Konto wiederherstellen")
            }
            OutlinedButton(onClick = { confirming = true }, modifier = Modifier.fillMaxWidth()) {
                Text("Auch im Konto löschen", color = MaterialTheme.colorScheme.error)
            }
            Problem(problem)
            Footer("„Wiederherstellen“ holt die fehlenden Einträge zurück auf dieses Gerät. Wähle „Auch im Konto löschen“ nur, wenn du sie selbst gelöscht hast.")
        }
        if (confirming) {
            AlertDialog(
                onDismissRequest = { confirming = false },
                title = { Text("${held.count} Einträge löschen?") },
                text = {
                    Text("Die Einträge werden im Konto und auf allen Geräten gelöscht, die „${held.name}“ nutzen. Das lässt sich nicht rückgängig machen.")
                },
                confirmButton = {
                    TextButton(onClick = {
                        confirming = false
                        settle { vm.allowDeletions(held.id, held.count) }
                    }) { Text("Löschen", color = MaterialTheme.colorScheme.error) }
                },
                dismissButton = { TextButton(onClick = { confirming = false }) { Text("Abbrechen") } },
            )
        }
    }
}

/** Bereiche, die das Konto nicht mehr hat, mit den zwei Wegen, sie zu klären (`LostAreaSection`). */
@Composable
fun LostAreaCards(vm: AppViewModel) {
    val status by vm.status.collectAsState()
    val snapshot by vm.snapshot.collectAsState()
    for (area in status.lostAreaList) key(area.id) {
        var confirming by remember(area.id) { mutableStateOf(false) }
        var problem by remember(area.id) { mutableStateOf<String?>(null) }
        val permanent = vm.areas.isPermanent(area.id)
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Filled.Warning, null, tint = orange)
                Text("„${area.name}“ ist nicht mehr in deinem Konto.", color = orange)
            }
            OutlinedButton(
                onClick = {
                    vm.viewModelScope.launch {
                        try {
                            vm.areas.keepOnDevice(area.id)
                        } catch (error: CancellationException) {
                            throw error
                        } catch (error: Exception) {
                            problem = vm.areas.message(error)
                        }
                    }
                },
                modifier = Modifier.fillMaxWidth(),
            ) { Text("Auf diesem Gerät behalten") }
            if (!permanent && snapshot.household(area.id) != null) {
                OutlinedButton(onClick = { confirming = true }, modifier = Modifier.fillMaxWidth()) {
                    Text("Vom Gerät löschen", color = MaterialTheme.colorScheme.error)
                }
            }
            Problem(problem)
            Footer("Du wurdest entfernt, oder der Bereich wurde im Konto gelöscht. Behaltene Bereiche werden nicht mehr abgeglichen.")
        }
        if (confirming) {
            AlertDialog(
                onDismissRequest = { confirming = false },
                title = { Text("„${area.name}“ löschen?") },
                text = {
                    Text("Entfernt werden von diesem Gerät: ${vm.areas.contents(area.id).summary}. Das lässt sich nicht rückgängig machen.")
                },
                confirmButton = {
                    TextButton(onClick = {
                        confirming = false
                        vm.viewModelScope.launch {
                            try {
                                vm.areas.deleteLostFromDevice(area.id)
                            } catch (error: CancellationException) {
                                throw error
                            } catch (error: Exception) {
                                problem = vm.areas.message(error)
                            }
                        }
                    }) { Text("Löschen", color = MaterialTheme.colorScheme.error) }
                },
                dismissButton = { TextButton(onClick = { confirming = false }) { Text("Abbrechen") } },
            )
        }
    }
}
