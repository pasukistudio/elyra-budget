package de.pasukistudio.elyrabudget.ui

import androidx.compose.ui.graphics.Color
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.Tx

private val Red = Color(0xFFE5483D)

fun Snapshot.householdName(id: String) = household(id)?.name.orEmpty()

private fun Snapshot.transactionRow(t: Tx, showHousehold: Boolean): Triple<String, String, String> {
    val budget = budget(t.budgetId)
    val subtitle = listOfNotNull(day(t.date), budget?.name, if (showHousehold) householdName(t.householdId) else null).joinToString(" · ")
    return Triple(budget?.iconName ?: "banknote", budget?.colorHex ?: "#8E8E93", subtitle)
}

internal fun fold(text: String) =
    java.text.Normalizer.normalize(text, java.text.Normalizer.Form.NFD).replace(Regex("\\p{M}+"), "").lowercase()
