package de.pasukistudio.elyrabudget

import androidx.compose.ui.res.stringResource

import android.content.Intent
import android.os.Bundle
import de.pasukistudio.elyrabudget.ui.SessionTexts
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.material3.Surface
import de.pasukistudio.elyrabudget.capture.CaptureInbox
import de.pasukistudio.elyrabudget.capture.CaptureIntents
import de.pasukistudio.elyrabudget.ui.ElyraApp
import de.pasukistudio.elyrabudget.ui.ElyraTheme
import de.pasukistudio.elyrabudget.ui.LocalDark
import de.pasukistudio.elyrabudget.data.DisplayCurrency
import de.pasukistudio.elyrabudget.ui.setCurrency

/** Der Schleier hinter den drei Navigationsknöpfen, hell und dunkel (Vorgaben von Android). */
private val LIGHT_BAR = android.graphics.Color.argb(0xE6, 0xFF, 0xFF, 0xFF)
private val DARK_BAR = android.graphics.Color.argb(0x80, 0x1B, 0x1B, 0x1B)

class MainActivity : ComponentActivity() {
    private val vm: AppViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        // Nur in Debug-Builds: Die Wahl fremder Währungen zum Testen öffnen (`--ez currencyChoiceOpen true`).
        if (applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0) {
            val prefs = getSharedPreferences("settings", MODE_PRIVATE)
            if (intent?.hasExtra(de.pasukistudio.elyrabudget.data.CurrencyFeature.DEBUG_EXTRA) == true) {
                prefs.edit().putBoolean(de.pasukistudio.elyrabudget.data.CurrencyFeature.DEBUG_PREFERENCE, intent.getBooleanExtra(de.pasukistudio.elyrabudget.data.CurrencyFeature.DEBUG_EXTRA, false)).apply()
            }
            de.pasukistudio.elyrabudget.data.CurrencyFeature.debugOpen = prefs.getBoolean(de.pasukistudio.elyrabudget.data.CurrencyFeature.DEBUG_PREFERENCE, false)
        }
        if (intent?.getBooleanExtra("demoData", false) == true && applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0) {
            de.pasukistudio.elyrabudget.data.DemoData.seed(vm.repo, vm.store, pound = intent.getBooleanExtra("demoPound", false))
            vm.settings.onboardingDone = true
            vm.settings.update { copy(name = "Alex", appearance = "light") }
        }
        vm.start()
        if (savedInstanceState == null) {
            vm.settings.launchCount += 1
            if (vm.settings.reviewFirstSeen == 0L) vm.settings.reviewFirstSeen = System.currentTimeMillis()
        }
        handle(intent)
        // Beim Drehen kommt dieselbe Absicht noch einmal.
        if (savedInstanceState == null) intent?.let { CaptureIntents.handle(this, it) }
        setContent {
            val values by vm.settings.values.collectAsState()
            val snapshot by vm.snapshot.collectAsState()
            val selected by vm.selectedHousehold.collectAsState()
            // Die Anzeige folgt dem gewählten Bereich, nicht der eigenen Währung der Person.
            val currency = DisplayCurrency.of(snapshot.households, selected, values.currency)
            setCurrency(currency)
            ElyraTheme(values) {
                // Die Systemleisten folgen der Darstellung der App, nicht der des Systems.
                val dark = LocalDark.current
                LaunchedEffect(dark) {
                    val clear = android.graphics.Color.TRANSPARENT
                    enableEdgeToEdge(SystemBarStyle.auto(clear, clear) { dark }, SystemBarStyle.auto(LIGHT_BAR, DARK_BAR) { dark })
                }
                androidx.compose.runtime.CompositionLocalProvider(de.pasukistudio.elyrabudget.ui.LocalCurrency provides currency) { Surface { ElyraApp(vm); SessionSaveWarning(vm) } }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handle(intent)
        CaptureIntents.handle(this, intent)
    }

    override fun onStart() {
        super.onStart()
        // Beim Zurückkehren in die App gleich abgleichen.
        vm.syncOnForeground()
        CaptureInbox.get(this).visible = true
        CaptureInbox.load(this)
    }

    override fun onStop() {
        super.onStop()
        CaptureInbox.get(this).visible = false
        // Beim Drehen bleibt die App zu sehen.
        if (!isChangingConfigurations) vm.syncOnBackground()
    }

    private fun handle(intent: Intent?) {
        val data = intent?.data ?: return
        if (data.scheme == "elyrabudget" && data.host == "login") vm.handleCallback(data)
    }
}

@androidx.compose.runtime.Composable
private fun SessionSaveWarning(vm: AppViewModel) {
    val failed by vm.auth.saveFailed.collectAsState()
    if (!failed) return
    androidx.compose.material3.AlertDialog(
        onDismissRequest = { vm.auth.saveFailed.value = false },
        title = { androidx.compose.material3.Text(SessionTexts.SAVE_FAILED_TITLE) },
        text = { androidx.compose.material3.Text(SessionTexts.SAVE_FAILED) },
        confirmButton = { androidx.compose.material3.TextButton(onClick = { vm.auth.saveFailed.value = false }) { androidx.compose.material3.Text(stringResource(R.string.shell_ok)) } },
    )
}
