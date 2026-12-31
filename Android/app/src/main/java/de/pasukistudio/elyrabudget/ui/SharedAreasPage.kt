package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.data.Household

/** Das Teilen aller Bereiche an einem Ort (iOS `SharedAreasView`); „Persönlich“ wird nie geteilt. */
@Composable
fun SharedAreasPage(vm: AppViewModel, onBack: () -> Unit) {
    val snapshot by vm.snapshot.collectAsState()
    val known by vm.sharing.known.collectAsState()
    var sharing by remember { mutableStateOf<Household?>(null) }
    var joining by remember { mutableStateOf(false) }
    val areas = snapshot.households.filter { !it.isArchived && !it.isPersonal(snapshot.households) }.sortedBy { it.sortOrder }
    LaunchedEffect(Unit) { vm.sharing.refresh() }

    SettingsPage(stringResource(R.string.settings_shared_areas), onBack) {
        if (areas.isEmpty()) FormSection(stringResource(R.string.account_sharing)) {
            Text(stringResource(R.string.sharing_personal_footer), Modifier.padding(17.dp), style = DesignType.body)
        } else FormSection(stringResource(R.string.account_sharing), footer = stringResource(R.string.sharing_personal_footer)) {
            areas.forEachIndexed { index, area ->
                if (index > 0) FormDivider()
                Row(
                    Modifier.fillMaxWidth().heightIn(min = 56.dp)
                        .clickable(onClickLabel = stringResource(R.string.sharing_title)) { sharing = area }
                        .padding(horizontal = 17.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    IconTile(area.iconName, itemColor(area.colorHex), size = 34.dp)
                    Text(area.name, Modifier.weight(1f), style = DesignType.body)
                    Icon(Icons2.of("person.2.badge.plus"), null, tint = MaterialTheme.colorScheme.primary)
                }
                if (known.notice(area.id) != null) {
                    FormDivider()
                    AreaSharingNotice(vm, area.id, Modifier.padding(17.dp))
                }
            }
        }
        FormSection(null, footer = stringResource(R.string.settings_join_with_code)) {
            SettingsRow("person.crop.circle.badge.plus", stringResource(R.string.account_join_area), chevron = false) { joining = true }
        }
    }
    sharing?.let { area -> SharingSheet(vm, area, onClose = { sharing = null }) }
    if (joining) JoinSheet(vm) { joining = false }
}
