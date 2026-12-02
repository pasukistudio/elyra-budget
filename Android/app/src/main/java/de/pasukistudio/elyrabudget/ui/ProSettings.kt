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
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.BuildConfig

/** Der Abschnitt „Elyra Budget Pro“ der Einstellungen, dazu in Debug-Builds der Schalter zum Testen. */
@Composable
fun ProSettingsSection(vm: AppViewModel) {
    val hasPro by vm.isPro.collectAsState()
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("Elyra Budget Pro", style = MaterialTheme.typography.titleMedium)
        Row(
            Modifier.fillMaxWidth().clickable { vm.paywallFeature.value = "Mehr Funktionen" }.padding(vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Icon(
                if (hasPro) Icons.Filled.Verified else Icons.Filled.AutoAwesome, null,
                tint = if (hasPro) Color(0xFF34C759) else MaterialTheme.colorScheme.primary,
            )
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(if (hasPro) "Pro ist freigeschaltet" else "Pro entdecken")
                Text(
                    if (hasPro) "Alle verfügbaren Pro-Funktionen sind aktiv." else "Mehr Kontrolle, tiefere Einblicke und eigene Gestaltung.",
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            if (!hasPro) Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if (BuildConfig.DEBUG) {
            val debugPro by vm.billing.debugPro.collectAsState()
            Text("Entwicklung", style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            SwitchRow("Pro zum Testen", debugPro) { vm.billing.setDebugPro(it) }
        }
    }
}
