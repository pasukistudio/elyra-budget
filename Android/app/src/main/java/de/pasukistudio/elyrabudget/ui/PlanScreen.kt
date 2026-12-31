package de.pasukistudio.elyrabudget.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import de.pasukistudio.elyrabudget.R

/** Die zwei Ansichten im Tab „Planen“. */
enum class PlanSection(@androidx.annotation.StringRes val titleRes: Int) {
    SAVINGS(R.string.shell_savings),
    FIXED_COSTS(R.string.shell_fixed_costs),
}

/** Sparen und Fixkosten hinter einem Schalter. Beides zeigt den Stand von heute, deshalb ohne Monatswahl. */
@Composable
fun PlanScreen(
    section: PlanSection,
    onSection: (PlanSection) -> Unit,
    savings: @Composable (header: @Composable () -> Unit) -> Unit,
    fixedCosts: @Composable (header: @Composable () -> Unit) -> Unit,
) {
    val header: @Composable () -> Unit = { PlanSwitch(section, onSection) }
    when (section) {
        PlanSection.SAVINGS -> savings(header)
        PlanSection.FIXED_COSTS -> fixedCosts(header)
    }
}

/** Der Schalter; bei sehr großer Schrift zwei Knöpfe untereinander. */
@Composable
private fun PlanSwitch(section: PlanSection, onSection: (PlanSection) -> Unit) {
    val label = stringResource(R.string.shell_view)
    if (isLargeType()) {
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            for (choice in PlanSection.entries) {
                DesignButton(
                    stringResource(choice.titleRes), { onSection(choice) },
                    Modifier.fillMaxWidth().semantics { selected = choice == section }, prominent = choice == section,
                )
            }
        }
    } else {
        Segmented(
            PlanSection.entries.map { it to stringResource(it.titleRes) }, section, onSection, Modifier.semantics { contentDescription = label },
        )
    }
}
