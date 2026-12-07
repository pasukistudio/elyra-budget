package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.FixedCost
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.F
import de.pasukistudio.elyrabudget.data.fixedCostsInDisplayOrder
import org.junit.Assert.assertEquals
import org.junit.Test
import java.util.Locale

class FixedCostOrderTest {
    private fun cost(id: String, title: String) =
        FixedCost.of(Table.FIXED_COSTS.columns.associateWith { F.nul } + mapOf("id" to F.s(id), "title" to F.s(title)))

    @Test fun byNameWithUmlautsNumbersAndStableTies() {
        val costs = listOf(
            cost("5", "Strom"), cost("4", "Miete"), cost("3", "Ärztekasse"), cost("2", "Miete"),
            cost("1", "Handy 10"), cost("6", "Handy 2"),
        )
        val sorted = fixedCostsInDisplayOrder(costs, Locale.GERMANY)
        assertEquals(listOf("Ärztekasse", "Handy 2", "Handy 10", "Miete", "Miete", "Strom"), sorted.map { it.title })
        assertEquals(listOf("2", "4"), sorted.filter { it.title == "Miete" }.map { it.id })
        // Die Reihenfolge der Eingabe (etwa nach einem Import) spielt keine Rolle.
        assertEquals(sorted, fixedCostsInDisplayOrder(costs.reversed(), Locale.GERMANY))
    }
}
