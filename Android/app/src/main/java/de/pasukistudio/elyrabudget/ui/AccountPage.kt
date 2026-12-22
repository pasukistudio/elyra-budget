package de.pasukistudio.elyrabudget.ui

import android.text.format.DateUtils
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import kotlinx.coroutines.delay

/** Was die Kontoseite zeigt (iOS `AccountPageState`). */
enum class AccountPageState {
    SIGNED_OUT,

    /** War schon einmal angemeldet: Es wird nichts mehr abgeglichen, das soll auffallen. */
    SIGNED_OUT_AGAIN,
    SYNCING,
    ;

    companion object {
        fun of(signedIn: Boolean, signedInBefore: Boolean) = when {
            signedIn -> SYNCING
            signedInBefore -> SIGNED_OUT_AGAIN
            else -> SIGNED_OUT
        }
    }
}

/** Wann zuletzt abgeglichen wurde, in Worten; unter einer Minute „Gerade eben“. */
internal fun lastSyncText(last: Long, now: Long, relative: (Long, Long) -> String): String =
    if (now - last < DateUtils.MINUTE_IN_MILLIS) Texts.s(R.string.settings_just_now) else relative(last, now)

/** Eine Zeile zum Tippen ohne Symbol, in der Akzentfarbe wie ein Knopf in einem iOS-Formular. */
@Composable
internal fun FormButton(title: String, enabled: Boolean = true, color: Color = MaterialTheme.colorScheme.primary, onClick: () -> Unit) {
    Box(
        Modifier.fillMaxWidth().heightIn(min = 56.dp).clickable(enabled = enabled, role = Role.Button, onClick = onClick).padding(horizontal = 17.dp, vertical = 12.dp),
        contentAlignment = Alignment.CenterStart,
    ) { Text(title, style = DesignType.body, color = if (enabled) color.readable() else MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.5f)) }
}

/** Ein Problem in Orange mit Warnzeichen. */
@Composable
internal fun ProblemRow(text: String, modifier: Modifier = Modifier) {
    Row(modifier.fillMaxWidth().padding(horizontal = 17.dp, vertical = 14.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(Icons2.of("exclamationmark.triangle"), null, tint = DesignColor.warn)
        Text(text, Modifier.weight(1f), style = DesignType.body, color = DesignColor.warn.readable())
    }
}

/** Anmelden per Code aus der E-Mail (iOS `SignInSections`), auch auf den Seiten zum Teilen und Beitreten. */
@Composable
fun SignInSections(vm: AppViewModel) {
    var email by remember { mutableStateOf("") }
    var code by remember { mutableStateOf("") }
    /** Die Adresse, an die der Code ging; eine andere Adresse braucht einen neuen. */
    var sentTo by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val authError by vm.authError.collectAsState()
    val address = email.trim()

    FormSection(stringResource(R.string.account_with_email), footer = stringResource(R.string.account_with_email_footer)) {
        FormTextField(email, { email = it }, stringResource(R.string.account_email_address), keyboardType = KeyboardType.Email, autoCorrect = false)
        if (sentTo != null) {
            FormDivider()
            FormTextField(code, { code = it.filter(Char::isDigit).take(10) }, stringResource(R.string.account_code_from_email), keyboardType = KeyboardType.NumberPassword)
            FormDivider()
            FormButton(stringResource(R.string.account_sign_in), enabled = code.length >= 6 && !busy) {
                busy = true; error = null
                vm.verifyCode(sentTo ?: address, code) { result ->
                    busy = false
                    result.onFailure { error = it.message }
                }
            }
        }
        FormDivider()
        FormButton(stringResource(if (sentTo == null) R.string.account_send_code else R.string.settings_resend_code), enabled = address.contains("@") && !busy) {
            busy = true; error = null
            vm.requestCode(address) { result ->
                busy = false
                result.onSuccess { sentTo = address; code = "" }.onFailure { error = it.message }
            }
        }
    }
    (error ?: authError)?.let { FormCard { ProblemRow(it) } }
}

/** Die Kontoseite der Einstellungen (iOS `AccountView`). */
@Composable
internal fun AccountPage(vm: AppViewModel, onBack: () -> Unit) {
    val session by vm.session.collectAsState()
    val snapshot by vm.snapshot.collectAsState()
    val status by vm.status.collectAsState()
    val known by vm.sharing.known.collectAsState()
    var joining by remember { mutableStateOf(false) }
    var confirmSignOut by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    var error by remember(session?.userId) { mutableStateOf<String?>(null) }
    LaunchedEffect(session?.userId) { vm.sharing.refresh(force = true) }

    SettingsPage(stringResource(R.string.account_account), onBack) {
        val current = session
        if (current == null) {
            val again = AccountPageState.of(false, vm.settings.dataOwner != null) == AccountPageState.SIGNED_OUT_AGAIN
            FormCard {
                Text(
                    stringResource(if (again) R.string.settings_signed_out_again else R.string.account_signed_out_intro),
                    Modifier.padding(17.dp), style = DesignType.body,
                )
            }
            SignInSections(vm)
        } else {
            FormCard {
                // Die Adresse bekommt den Rest der Zeile und wird notfalls in der Mitte gekürzt; das Wort links bricht nicht um.
                Row(
                    Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = 17.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Text(stringResource(R.string.account_signed_in_as), style = DesignType.body, maxLines = 1)
                    Text(
                        current.email ?: stringResource(R.string.account_signed_in), Modifier.weight(1f), style = DesignType.body,
                        color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.End, maxLines = 1, overflow = TextOverflow.MiddleEllipsis,
                    )
                }
            }
            SyncSection(vm)
            val noted = snapshot.households.filter { known.notice(it.id) != null }
            if (noted.isNotEmpty()) FormCard {
                noted.forEachIndexed { index, area ->
                    if (index > 0) FormDivider()
                    AreaSharingNotice(vm, area.id, Modifier.padding(17.dp), area.name)
                }
            }
            if (status.heldDeletions.isNotEmpty()) HeldDeletionCards(vm)
            if (status.lostAreaList.isNotEmpty()) LostAreaCards(vm)
            FormSection(stringResource(R.string.account_sharing), footer = stringResource(R.string.account_sharing_footer)) {
                FormButton(stringResource(R.string.account_join_area)) { joining = true }
            }
            FormCard { FormButton(stringResource(R.string.account_sign_out), enabled = !deleting) { confirmSignOut = true } }
            FormSection(null, footer = stringResource(R.string.account_delete_footer)) {
                FormButton(stringResource(R.string.account_delete_account), enabled = !deleting, color = DesignColor.over) { confirmDelete = true }
            }
            error?.let { FormCard { ProblemRow(it) } }
        }
    }

    if (joining) JoinSheet(vm) { joining = false }
    if (confirmSignOut) ConfirmDialog(
        stringResource(R.string.account_sign_out_title), stringResource(R.string.account_sign_out_message), stringResource(R.string.account_sign_out),
        { confirmSignOut = false }, destructive = true, onConfirm = vm::signOut,
    )
    if (confirmDelete) ConfirmDialog(
        stringResource(R.string.account_delete_title), stringResource(R.string.account_delete_message), stringResource(R.string.account_delete_account),
        { confirmDelete = false }, destructive = true,
        onConfirm = {
            deleting = true
            error = null
            vm.deleteAccount { result ->
                deleting = false
                result.onFailure { error = it.message }
            }
        },
    )
}

@Composable
private fun SyncSection(vm: AppViewModel) {
    val status by vm.status.collectAsState()
    var automatic by remember { mutableStateOf(vm.settings.autoSync) }
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(status.lastSuccess) {
        while (true) {
            now = System.currentTimeMillis()
            delay(30_000)
        }
    }
    FormSection(
        stringResource(R.string.account_sync),
        footer = if (!automatic) stringResource(R.string.account_sync_footer_manual) else null,
    ) {
        FormRow(stringResource(R.string.account_last_synced)) {
            val last = status.lastSuccess
            if (status.running) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
            else Text(
                if (last == null) stringResource(R.string.account_never)
                else lastSyncText(last, now) { from, to -> DateUtils.getRelativeTimeSpanString(from, to, DateUtils.MINUTE_IN_MILLIS).toString() },
                style = DesignType.body, color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        FormDivider()
        FormButton(stringResource(R.string.account_sync_now), enabled = !status.running) { vm.viewModelScopeSync() }
        FormDivider()
        FormRow(stringResource(R.string.account_sync_automatically)) {
            Switch(checked = automatic, onCheckedChange = { automatic = it; vm.settings.autoSync = it })
        }
        for (problem in status.problems) {
            FormDivider()
            ProblemRow(problem)
        }
    }
}
