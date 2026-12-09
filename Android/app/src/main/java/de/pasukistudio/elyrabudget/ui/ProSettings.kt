package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Verified
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.BuildConfig

/** Der Abschnitt „Elyra Budget Pro“ der Einstellungen, dazu in Debug-Builds der Schalter zum Testen. */
@Composable
fun ProSettingsSection(vm: AppViewModel) {
    val hasPro by vm.isPro.collectAsState()
    Column(Modifier.fillMaxWidth().padding(17.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(
            Modifier.fillMaxWidth().clickable { vm.paywallFeature.value = Texts.s(R.string.pro_more_features) }.padding(vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Icon(
                if (hasPro) Icons.Filled.Verified else Icons.Filled.AutoAwesome, null,
                tint = if (hasPro) Color(0xFF34C759) else MaterialTheme.colorScheme.primary,
            )
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(if (hasPro) stringResource(R.string.pro_unlocked) else stringResource(R.string.pro_discover))
                Text(
                    if (hasPro) stringResource(R.string.pro_unlocked_detail) else stringResource(R.string.pro_discover_detail),
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            if (!hasPro) Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if (BuildConfig.DEBUG) {
            val debugPro by vm.billing.debugPro.collectAsState()
            Text(stringResource(R.string.pro_development), style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            SwitchRow(stringResource(R.string.pro_for_testing), debugPro) { vm.billing.setDebugPro(it) }
        }
    }
}
