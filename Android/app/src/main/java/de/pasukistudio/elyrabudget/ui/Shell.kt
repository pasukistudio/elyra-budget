package de.pasukistudio.elyrabudget.ui

import androidx.compose.ui.res.stringResource
import de.pasukistudio.elyrabudget.R

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.EventRepeat
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.ListAlt
import androidx.compose.material.icons.filled.Payments
import androidx.compose.material.icons.filled.PieChart
import androidx.compose.material.icons.outlined.EventRepeat
import androidx.compose.material.icons.outlined.Home
import androidx.compose.material.icons.outlined.ListAlt
import androidx.compose.material.icons.outlined.Payments
import androidx.compose.material.icons.outlined.PieChart
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.time.YearMonth

// MARK: - Rahmen wie in der iOS-App: runde Knöpfe oben, Monatswahl in der Mitte, schwebende Tableiste

/** Ein Tab der unteren Leiste, mit dem Symbol der iOS-App (Umriss, gewählt gefüllt). */
data class ShellTab(@androidx.annotation.StringRes val titleRes: Int, val filled: androidx.compose.ui.graphics.vector.ImageVector, val outlined: androidx.compose.ui.graphics.vector.ImageVector)

val shellTabs = listOf(
    ShellTab(R.string.shell_overview, Icons.Filled.Home, Icons.Outlined.Home),
    ShellTab(R.string.shell_transactions, Icons.Filled.ListAlt, Icons.Outlined.ListAlt),
    ShellTab(R.string.shell_budgets, Icons.Filled.PieChart, Icons.Outlined.PieChart),
    ShellTab(R.string.shell_savings, Icons.Filled.Payments, Icons.Outlined.Payments),
    ShellTab(R.string.shell_fixed_costs, Icons.Filled.EventRepeat, Icons.Outlined.EventRepeat),
)

/** Runder Knopf der Kopfleiste: Kartenfarbe mit weichem Schatten. */
@Composable
fun RoundBarButton(description: String, onClick: () -> Unit, content: @Composable () -> Unit) {
    Surface(
        onClick = onClick, shape = CircleShape, color = MaterialTheme.colorScheme.surfaceContainer,
        shadowElevation = 3.dp, modifier = Modifier.size(44.dp).semantics { contentDescription = description },
    ) { Box(contentAlignment = Alignment.Center) { content() } }
}

/** Das Plus oben rechts. */
@Composable
fun PlusIcon() = Icon(Icons.Filled.Add, null, tint = MaterialTheme.colorScheme.primary)

/** Vorheriger Monat, Titel (öffnet die Auswahl), nächster Monat. */
@Composable
fun MonthControl(month: YearMonth, onChange: (YearMonth) -> Unit, modifier: Modifier = Modifier) {
    var picking by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    val previousLabel = stringResource(R.string.shell_previous_month)
    val nextLabel = stringResource(R.string.shell_next_month)
    Row(modifier, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(2.dp)) {
        Box(
            Modifier.size(32.dp).clip(CircleShape).clickable { onChange(month.minusMonths(1)) }.semantics { contentDescription = previousLabel },
            contentAlignment = Alignment.Center,
        ) { Icon(Icons.AutoMirrored.Filled.KeyboardArrowLeft, null) }
        Text(
            monthTitle(month), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 1,
            textAlign = TextAlign.Center,
            modifier = Modifier.widthIn(min = 120.dp).clickable { picking = true }.padding(vertical = 6.dp),
        )
        Box(
            Modifier.size(32.dp).clip(CircleShape).clickable { onChange(month.plusMonths(1)) }.semantics { contentDescription = nextLabel },
            contentAlignment = Alignment.Center,
        ) { Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null) }
    }
    if (picking) MonthPickerDialog(month, onPick = { onChange(it); picking = false }, onClose = { picking = false })
}

/** Die Tableiste als schwebende Pille. */
@Composable
fun FloatingTabBar(selected: Int, onSelect: (Int) -> Unit, modifier: Modifier = Modifier) {
    Surface(
        shape = RoundedCornerShape(32.dp), color = MaterialTheme.colorScheme.surfaceContainer,
        shadowElevation = 10.dp, modifier = modifier.fillMaxWidth(),
    ) {
        Row(Modifier.padding(horizontal = 6.dp, vertical = 6.dp)) {
            shellTabs.forEachIndexed { index, tab ->
                val active = index == selected
                val tint = if (active) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant
                Column(
                    Modifier.weight(1f).clip(RoundedCornerShape(26.dp))
                        .background(if (active) MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.8f) else androidx.compose.ui.graphics.Color.Transparent)
                        .clickable { onSelect(index) }.padding(vertical = 8.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Icon(if (active) tab.filled else tab.outlined, null, tint = tint, modifier = Modifier.size(24.dp))
                    Text(
                        stringResource(tab.titleRes), fontSize = 11.sp, fontWeight = FontWeight.SemiBold, maxLines = 1,
                        color = if (active) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface,
                    )
                }
            }
        }
    }
}
