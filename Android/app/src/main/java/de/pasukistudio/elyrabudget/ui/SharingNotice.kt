package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.clickable
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.sync.SharingNotice

/**
 * Ein Hinweis zum Teilen mit dem Weg zu Pro (iOS `SharingNoticeRow`). [area] nennt den Bereich dort, wo sonst
 * nicht klar ist, welcher gemeint ist.
 */
@Composable
fun SharingNoticeRow(notice: SharingNotice, onPro: () -> Unit, modifier: Modifier = Modifier, area: String? = null, onDismiss: (() -> Unit)? = null) {
    val resumed = notice == SharingNotice.Resumed
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    Row(modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(
            Icons2.of(if (resumed) "checkmark.circle" else "person.2"), null, Modifier.size(24.dp),
            tint = if (resumed) DesignColor.ok else DesignColor.warn,
        )
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            if (area != null) Text(area, style = DesignType.subheadline.copy(fontWeight = FontWeight.Bold))
            Text(notice.text, style = DesignType.subheadline)
            notice.detail?.let { Text(it, style = DesignType.footnote, color = grey) }
            if (notice.offersPro) Text(
                stringResource(R.string.settings_view_pro),
                Modifier.clickable(role = Role.Button, onClick = onPro).heightIn(min = 40.dp).wrapContentHeight(),
                style = DesignType.subheadline, color = MaterialTheme.colorScheme.primary.readable(),
            )
        }
        if (onDismiss != null) IconButton(onDismiss, Modifier.size(40.dp)) {
            Icon(Icons2.of("xmark"), stringResource(R.string.settings_hide_hint), Modifier.size(20.dp), tint = grey)
        }
    }
}

/** Öffnet die Pro-Seite für das Teilen. */
internal fun AppViewModel.showSharingPro() { paywallFeature.value = Texts.s(R.string.settings_shared_areas) }

/** Der Hinweis zu einem Bereich auf einer Seite, wenn es einen gibt. */
@Composable
fun AreaSharingNotice(vm: AppViewModel, household: String, modifier: Modifier = Modifier, area: String? = null) {
    val known by vm.sharing.known.collectAsState()
    val notice = known.notice(household) ?: return
    SharingNoticeRow(
        notice, vm::showSharingPro, modifier, area,
        onDismiss = if (notice == SharingNotice.Resumed) ({ vm.sharing.dismiss(household) }) else null,
    )
}

/** Die Hinweise oben auf der Übersicht: Frist und „läuft wieder“. */
@Composable
fun SharingOverviewHints(vm: AppViewModel, areas: List<Household>) {
    val known by vm.sharing.known.collectAsState()
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        for (area in areas) known.overviewNotice(area.id)?.let { notice ->
            Card(radius = 16.dp, padding = 14.dp) {
                SharingNoticeRow(notice, vm::showSharingPro, area = area.name, onDismiss = { vm.sharing.dismiss(area.id) })
            }
        }
    }
}
