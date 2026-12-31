package de.pasukistudio.elyrabudget.notify

import android.Manifest
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.platform.LocalContext
import java.math.BigDecimal

/** Fragt nach dem Speichern eines Editors nach der Erlaubnis für Mitteilungen, wenn er sie braucht. */
interface NotificationAsk {
    /** Nach einem Budget: Seine Warnung braucht sie. */
    fun afterBudget(limit: BigDecimal)

    /** Nach Fixkosten, die an die Fälligkeit erinnern. */
    fun afterReminder()

    object None : NotificationAsk {
        override fun afterBudget(limit: BigDecimal) = Unit
        override fun afterReminder() = Unit
    }
}

val LocalNotificationAsk = staticCompositionLocalOf<NotificationAsk> { NotificationAsk.None }

/** Gehört an eine Stelle, die bleibt: Der Editor ist schon zu, wenn die Frage kommt. */
@Composable
fun rememberNotificationAsk(budgetWarnings: () -> Boolean): NotificationAsk {
    val context = LocalContext.current
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {}
    return remember(context, launcher) {
        object : NotificationAsk {
            private fun ask() {
                // Ungefragt nur ein einziges Mal, wie iOS; danach geht es über die Einstellungen.
                if (Build.VERSION.SDK_INT < NotificationPermission.FIRST_RUNTIME_PERMISSION_SDK || wasAsked(context)) return
                NotificationScheduler.ensureChannels(context)
                markAsked(context)
                launcher.launch(Manifest.permission.POST_NOTIFICATIONS)
            }

            override fun afterBudget(limit: BigDecimal) {
                if (NotificationPermission.asksAfterSavingBudget(budgetWarnings(), limit, readPermission(context))) ask()
            }

            override fun afterReminder() {
                if (readPermission(context) == NotificationPermission.NOT_ASKED) ask()
            }
        }
    }
}
