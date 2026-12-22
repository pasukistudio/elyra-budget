package de.pasukistudio.elyrabudget.ui

import android.app.StatusBarManager
import android.content.ComponentName
import android.content.Context
import android.graphics.drawable.Icon as SystemIcon
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.material.icons.filled.Add
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.capture.CapturePrefs
import de.pasukistudio.elyrabudget.capture.ExpenseTileService
import de.pasukistudio.elyrabudget.capture.PaymentReceiver
import de.pasukistudio.elyrabudget.notify.NotificationScheduler

/** Die Zeile „Schnell erfassen“ in den Einstellungen. */
@Composable
fun QuickCaptureRow(onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 56.dp).clickable(onClick = onClick).padding(horizontal = 17.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Icon(Icons.Filled.Bolt, null, tint = MaterialTheme.colorScheme.primary)
        Text(stringResource(R.string.capture_settings), Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f))
    }
}

/** Die Wege, eine Ausgabe ohne Umweg zu erfassen; das Gegenstück zur iOS-Seite „Apple-Pay-Zahlungen“. */
@Composable
fun QuickCaptureScreen(onBack: () -> Unit) {
    val context = LocalContext.current
    val prefs = remember { CapturePrefs(context) }
    var automation by remember { mutableStateOf(prefs.automation) }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {}

    SettingsPage(stringResource(R.string.capture_settings), onBack) {
        FormSection(stringResource(R.string.capture_settings_shortcut)) { Paragraph(stringResource(R.string.capture_settings_shortcut_text)) }
        FormSection(stringResource(R.string.capture_settings_tile), footer = stringResource(R.string.capture_settings_tile_footer)) {
            // Davor lässt sich die Kachel nur in den Schnelleinstellungen selbst hinzufügen.
            if (Build.VERSION.SDK_INT >= 33) SettingsAction(Icons.Filled.Add, stringResource(R.string.capture_settings_tile_add)) { addTile(context) }
            else Paragraph(stringResource(R.string.capture_settings_tile_manual))
        }
        FormSection(stringResource(R.string.capture_settings_share)) { Paragraph(stringResource(R.string.capture_settings_share_text)) }
        FormSection(stringResource(R.string.capture_settings_automation), footer = stringResource(R.string.capture_settings_automation_footer)) {
            FormRow(stringResource(R.string.capture_settings_automation_switch)) {
                Switch(checked = automation, onCheckedChange = {
                    automation = it
                    prefs.automation = it
                    if (it && Build.VERSION.SDK_INT >= 33 && !NotificationScheduler.canPost(context)) {
                        permission.launch(android.Manifest.permission.POST_NOTIFICATIONS)
                    }
                })
            }
            if (automation) {
                FormDivider()
                Paragraph(stringResource(R.string.capture_settings_automation_setup))
                SelectionContainer {
                    Text(
                        listOf(
                            "Action: ${PaymentReceiver.ACTION}", "Package: ${context.packageName}", "Class: ${PaymentReceiver::class.java.name}",
                            "Extras: ${PaymentReceiver.FIELDS.joinToString()}",
                        ).joinToString("\n"),
                        Modifier.padding(horizontal = 17.dp).padding(bottom = 17.dp),
                        style = MaterialTheme.typography.bodySmall, fontFamily = FontFamily.Monospace,
                    )
                }
            }
        }
    }
}

@Composable
private fun Paragraph(text: String) = Text(text, Modifier.padding(17.dp), style = MaterialTheme.typography.bodyLarge)

@androidx.annotation.RequiresApi(33)
private fun addTile(context: Context) {
    context.getSystemService(StatusBarManager::class.java)?.requestAddTileService(
        ComponentName(context, ExpenseTileService::class.java), context.getString(R.string.capture_expense),
        SystemIcon.createWithResource(context, R.drawable.ic_tile_expense), context.mainExecutor,
    ) {}
}
