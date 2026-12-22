package de.pasukistudio.elyrabudget.ui

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.R

/** Was die Seite „Neu in Elyra Budget“ erzählt (iOS `WhatsNew`). */
object WhatsNew {
    /**
     * Die Version, die die Liste unten beschreibt; beide zusammen ändern. Versionen ohne Neues lassen sie stehen,
     * dann kommt die Seite nicht noch einmal.
     */
    const val VERSION = "1.7.2"

    data class Item(val symbol: String, @StringRes val title: Int, @StringRes val text: Int)

    val items = listOf(
        Item("square.grid.2x2.fill", R.string.settings_new_layout_title, R.string.settings_new_layout_text),
        Item("calendar", R.string.settings_new_month_title, R.string.settings_new_month_text),
        Item("rectangle.3.group", R.string.settings_new_overview_title, R.string.settings_new_overview_text),
        Item("arrow.uturn.backward", R.string.settings_new_undo_title, R.string.settings_new_undo_text),
        Item("calendar.badge.clock", R.string.settings_new_monthly_title, R.string.settings_new_monthly_text),
        Item("archivebox.fill", R.string.settings_new_archive_title, R.string.settings_new_archive_text),
        Item("banknote", R.string.settings_new_currency_title, R.string.settings_new_currency_text),
        Item("repeat", R.string.settings_new_installments_title, R.string.settings_new_installments_text),
        Item("person.2.fill", R.string.settings_new_settings_title, R.string.settings_new_settings_text),
    )

    /** Nur für jemanden, der die App schon eingerichtet und die Seite noch nicht gesehen hat. */
    fun shouldShow(seenVersion: String, isSetUp: Boolean): Boolean = isSetUp && seenVersion != VERSION
}

/** Die Seite „Neu in Elyra Budget“: die Punkte zum Rollen, „Weiter“ fest am unteren Rand. */
@Composable
fun WhatsNewSheet(onClose: () -> Unit) {
    AppSheet(onClose, full = true) { dismiss ->
        SheetHeader(stringResource(R.string.system_whatsnew_title), null)
        Column(
            Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(24.dp),
            verticalArrangement = Arrangement.spacedBy(24.dp),
        ) {
            for (item in WhatsNew.items) {
                Row(Modifier.semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    Icon(Icons2.of(item.symbol), null, Modifier.size(32.dp), tint = MaterialTheme.colorScheme.primary)
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                        Text(stringResource(item.title), style = DesignType.headline)
                        Text(stringResource(item.text), style = DesignType.body, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
        }
        DesignButton(
            stringResource(R.string.system_continue), dismiss,
            Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 16.dp).navigationBarsPadding(), prominent = true,
        )
    }
}
