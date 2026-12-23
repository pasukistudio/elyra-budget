package de.pasukistudio.elyrabudget.ui

import android.content.Intent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewModelScope
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.sync.AccountAreaStatus
import de.pasukistudio.elyrabudget.sync.AccountRemovalText
import de.pasukistudio.elyrabudget.sync.AreaMember
import de.pasukistudio.elyrabudget.sync.Invitation
import de.pasukistudio.elyrabudget.sync.InvitationPreview
import de.pasukistudio.elyrabudget.sync.SharingText
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/** Eine Meldung in einer eigenen Karte. */
@Composable
private fun ProblemCard(message: String?) {
    if (message != null) FormCard { ProblemRow(SharingText.problem(message)) }
}

/** Ein Blatt mit Kopf und Karten, wie ein Formular in der iOS-App. */
@Composable
private fun FormSheet(title: String, closeTitle: String, onClose: () -> Unit, content: @Composable ColumnScope.(dismiss: () -> Unit) -> Unit) {
    AppSheet(onClose, full = true) { dismiss ->
        SheetHeader(title, dismiss, closeTitle = closeTitle)
        Column(
            Modifier.weight(1f).fillMaxWidth().imePadding().verticalScroll(rememberScrollState()).navigationBarsPadding()
                .padding(horizontal = 17.dp).padding(top = 18.dp, bottom = 44.dp),
            verticalArrangement = Arrangement.spacedBy(26.dp),
        ) { content(dismiss) }
    }
}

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
    var needsPro by remember { mutableStateOf(false) }
    val hasPro by vm.isPro.collectAsState()
    val known by vm.sharing.known.collectAsState()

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
        vm.sharing.refresh(force = true)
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
    val allAreas by vm.snapshot.collectAsState()
    val staysPrivate = household.isPersonal(allAreas.households) && members.size <= 1

    FormSheet(stringResource(R.string.settings_sharing_title), stringResource(R.string.sharing_done), onClose) { _ ->
        when {
            !signedIn -> SignInSections(vm)
            staysPrivate -> FormSection(null, footer = stringResource(R.string.sharing_personal_footer)) {
                Row(Modifier.padding(17.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Icon(Icons2.of("lock.fill"), null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    Text(stringResource(R.string.sharing_just_for_you), style = DesignType.body)
                }
            }
            else -> {
                if (known.notice(household.id) != null) FormCard { AreaSharingNotice(vm, household.id, Modifier.padding(17.dp)) }
                if (members.isNotEmpty()) FormSection(stringResource(R.string.sharing_members)) {
                    members.forEachIndexed { index, member ->
                        if (index > 0) FormDivider()
                        MemberRow(member, isOwner && !working, onHandOver = { handingOver = member }, onRemove = { removing = member })
                    }
                }
                val shown = code
                if (!isOwner) FormSection(null, footer = stringResource(R.string.sharing_leave_footer)) {
                    FormButton(stringResource(R.string.sharing_leave_area), enabled = !working, color = DesignColor.over) { confirmingLeave = true }
                } else if (shown != null) FormSection(null, footer = stringResource(R.string.sharing_code_footer)) {
                    SelectionContainer {
                        ShrinkingText(shown, DesignType.title2.copy(fontFamily = FontFamily.Monospace), Modifier.fillMaxWidth().padding(17.dp), textAlign = TextAlign.Center)
                    }
                    FormDivider()
                    SettingsRow("square.and.arrow.up", stringResource(R.string.sharing_send_invitation), chevron = false) {
                        val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, SharingText.invitation(household.name, shown))
                        context.startActivity(Intent.createChooser(send, null))
                    }
                    FormDivider()
                    FormButton(stringResource(R.string.sharing_revoke_code), enabled = !working, color = DesignColor.over) {
                        work { vm.areas.revokeInvitations(household.id); code = null }
                    }
                } else FormSection(
                    // Pro auf diesem Gerät, aber (noch) nicht im Konto.
                    null, footer = if (needsPro && hasPro) stringResource(R.string.settings_purchase_not_in_account) else null,
                ) {
                    Text(stringResource(R.string.sharing_invite_explanation, household.name), Modifier.padding(17.dp), style = DesignType.body)
                    FormDivider()
                    FormButton(stringResource(if (working) R.string.sharing_creating else R.string.sharing_create_code), enabled = !working) {
                        // Einladen braucht Pro; Beitreten und Verlassen sind frei.
                        if (!hasPro) vm.showSharingPro() else work {
                            code = vm.areas.inviteUnlessProIsNeeded(household.id)
                            needsPro = code == null
                            load()
                        }
                    }
                }
            }
        }
        ProblemCard(problem)
    }

    removing?.let { member ->
        AlertDialog(
            onDismissRequest = { removing = null },
            title = { Text(stringResource(R.string.sharing_remove_title)) },
            text = { Text(stringResource(R.string.sharing_remove_message, member.title)) },
            confirmButton = {
                TextButton(onClick = {
                    removing = null
                    work { vm.areas.remove(member, household.id); code = null; load() }
                }) { Text(stringResource(R.string.sharing_remove), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { removing = null }) { Text(stringResource(R.string.account_cancel)) } },
        )
    }
    handingOver?.let { member ->
        AlertDialog(
            onDismissRequest = { handingOver = null },
            title = { Text(stringResource(R.string.sharing_hand_over_title)) },
            text = {
                Text(stringResource(R.string.sharing_hand_over_message, member.title, household.name))
            },
            confirmButton = {
                TextButton(onClick = {
                    handingOver = null
                    work { vm.areas.handOver(member, household.id); code = null; load() }
                }) { Text(stringResource(R.string.sharing_hand_over)) }
            },
            dismissButton = { TextButton(onClick = { handingOver = null }) { Text(stringResource(R.string.account_cancel)) } },
        )
    }
    if (confirmingLeave) {
        AlertDialog(
            onDismissRequest = { confirmingLeave = false },
            title = { Text(stringResource(R.string.sharing_leave_title)) },
            text = { Text(SharingText.leaving(household.name, known.statuses[household.id])) },
            confirmButton = {
                TextButton(onClick = {
                    confirmingLeave = false
                    val self = me ?: return@TextButton
                    work {
                        vm.areas.leave(self, household.id)
                        onLeft()
                        onClose()
                    }
                }) { Text(stringResource(R.string.sharing_leave), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { confirmingLeave = false }) { Text(stringResource(R.string.account_cancel)) } },
        )
    }
}

private fun joinedFormat(): DateTimeFormatter = DateTimeFormatter.ofLocalizedDate(FormatStyle.LONG).withLocale(Texts.locale)

@Composable
private fun MemberRow(member: AreaMember, isOwner: Boolean, onHandOver: () -> Unit, onRemove: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(start = 17.dp, end = 5.dp, top = 8.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(member.title, style = DesignType.body)
            val subtitle = when {
                member.isOwner -> stringResource(R.string.sharing_manages_area)
                member.joined != null -> stringResource(R.string.sharing_member_since, joinedFormat().format(member.joined.atZone(ZoneId.systemDefault())))
                else -> null
            }
            if (subtitle != null) Text(subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if (isOwner && !member.isMe) {
            Box {
                IconButton(onClick = { menu = true }) { Icon(Icons2.of("ellipsis.circle"), stringResource(R.string.sharing_manage_member, member.title), tint = MaterialTheme.colorScheme.primary) }
                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    MenuAction(stringResource(R.string.sharing_hand_over_area), "arrow.right.circle") { menu = false; onHandOver() }
                    DestructiveAction(stringResource(R.string.sharing_remove)) { menu = false; onRemove() }
                }
            }
        }
    }
}

/** „Bereich beitreten“ (`AccountJoinView`); Beitreten ist frei. */
@Composable
fun JoinSheet(vm: AppViewModel, linkCode: String? = null, onClose: () -> Unit) {
    val session by vm.session.collectAsState()
    // Der Code eines Einladungslinks steht schon da; beigetreten wird trotzdem erst per Knopf.
    var code by remember(linkCode) { mutableStateOf(linkCode.orEmpty()) }
    var working by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<String?>(null) }
    // Name und Währung des Bereichs, sobald der Code vollständig ist; ohne Antwort bleibt es leer.
    var preview by remember { mutableStateOf<InvitationPreview?>(null) }
    val complete = Invitation.normalize(code)
    LaunchedEffect(complete, session) {
        preview = null
        if (session != null && complete.length == 12) preview = vm.areas.invitationPreview(complete)
    }

    FormSheet(stringResource(R.string.sharing_join_title), stringResource(R.string.account_cancel), onClose) { dismiss ->
        if (session == null) {
            if (linkCode != null) Text(stringResource(R.string.capture_invitation_sign_in), style = DesignType.body)
            SignInSections(vm)
        } else {
            FormSection(null, footer = stringResource(R.string.sharing_join_footer)) {
                if (linkCode != null) {
                    Text(stringResource(R.string.capture_invitation_question), Modifier.padding(17.dp), style = DesignType.headline)
                    FormDivider()
                }
                FormTextField(
                    code, { if (!working) code = it.uppercase() }, stringResource(R.string.sharing_invitation_code), autoCorrect = false,
                )
                FormDivider()
                FormButton(stringResource(if (working) R.string.sharing_joining else R.string.sharing_join), enabled = complete.length == 12 && !working) {
                    working = true
                    problem = null
                    vm.joinWithCode(code) { result ->
                        working = false
                        result.onSuccess { dismiss() }.onFailure { problem = it.message }
                    }
                }
            }
            preview?.let { shown ->
                FormSection(null, footer = stringResource(R.string.currencysum_invitation_footer)) {
                    FormRow(stringResource(R.string.currencysum_invitation_area)) { Text(shown.name, style = DesignType.body, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                    FormDivider()
                    FormRow(stringResource(R.string.currencysum_invitation_currency)) { Text(shown.currencyTitle, style = DesignType.body, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                }
            }
        }
        ProblemCard(problem)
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
            stringResource(R.string.sharing_removal_personal),
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        return
    }
    val current = status
    if (current == AccountAreaStatus.Checking) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(stringResource(R.string.sharing_checking_account), color = MaterialTheme.colorScheme.onSurfaceVariant)
            CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
        }
        return
    }
    if (current == AccountAreaStatus.Member) {
        Text(
            stringResource(R.string.sharing_removal_member),
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        return
    }
    val text = AccountRemovalText.of(current, household.name, vm.areas.contents(household.id).summary) ?: return
    RemovalRow(Icons.Filled.Delete, if (deleting) stringResource(R.string.sharing_deleting) else text.button, enabled = !isLast && !deleting) { confirming = true }
    problem?.let { ProblemRow(SharingText.problem(it)) }
    if (confirming) {
        AlertDialog(
            onDismissRequest = { confirming = false },
            title = { Text(stringResource(R.string.sharing_removal_title, text.button)) },
            text = { Text(stringResource(R.string.sharing_removal_message, text.message)) },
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
            dismissButton = { TextButton(onClick = { confirming = false }) { Text(stringResource(R.string.account_cancel)) } },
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
        FormSection(null, footer = stringResource(R.string.sharing_held_footer)) {
            ProblemRow(pluralStringResource(R.plurals.sharing_held_missing, held.count, held.count, held.name))
            FormDivider()
            FormButton(stringResource(R.string.sharing_held_restore)) { settle { vm.restoreMissing(held.id) } }
            FormDivider()
            FormButton(stringResource(R.string.sharing_held_delete), color = DesignColor.over) { confirming = true }
        }
        ProblemCard(problem)
        if (confirming) {
            AlertDialog(
                onDismissRequest = { confirming = false },
                title = { Text(pluralStringResource(R.plurals.sharing_held_delete_title, held.count, held.count)) },
                text = {
                    Text(stringResource(R.string.sharing_held_delete_message, held.name))
                },
                confirmButton = {
                    TextButton(onClick = {
                        confirming = false
                        settle { vm.allowDeletions(held.id, held.count) }
                    }) { Text(stringResource(R.string.sharing_delete), color = MaterialTheme.colorScheme.error) }
                },
                dismissButton = { TextButton(onClick = { confirming = false }) { Text(stringResource(R.string.account_cancel)) } },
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
        FormSection(null, footer = stringResource(R.string.sharing_lost_footer)) {
            ProblemRow(stringResource(R.string.sharing_lost_title, area.name))
            FormDivider()
            FormButton(stringResource(R.string.sharing_lost_keep)) {
                vm.viewModelScope.launch {
                    try {
                        vm.areas.keepOnDevice(area.id)
                    } catch (error: CancellationException) {
                        throw error
                    } catch (error: Exception) {
                        problem = vm.areas.message(error)
                    }
                }
            }
            if (!permanent && snapshot.household(area.id) != null) {
                FormDivider()
                FormButton(stringResource(R.string.sharing_lost_delete), color = DesignColor.over) { confirming = true }
            }
        }
        ProblemCard(problem)
        if (confirming) {
            AlertDialog(
                onDismissRequest = { confirming = false },
                title = { Text(stringResource(R.string.sharing_lost_delete_title, area.name)) },
                text = {
                    Text(stringResource(R.string.sharing_lost_delete_message, vm.areas.contents(area.id).summary))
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
                    }) { Text(stringResource(R.string.sharing_delete), color = MaterialTheme.colorScheme.error) }
                },
                dismissButton = { TextButton(onClick = { confirming = false }) { Text(stringResource(R.string.account_cancel)) } },
            )
        }
    }
}
