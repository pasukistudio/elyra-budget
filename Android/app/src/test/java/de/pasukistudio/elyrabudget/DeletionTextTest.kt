package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.Tx
import de.pasukistudio.elyrabudget.data.saveAreaOptions
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.ui.budgetDeletionText
import de.pasukistudio.elyrabudget.ui.roundUpLine
import de.pasukistudio.elyrabudget.ui.transactionDeletionText
import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DeletionTextTest {
    @Test
    fun transactionTextNamesWhatGoesAlong() {
        assertEquals("Die Buchung „Kaffee“ wird dauerhaft gelöscht.", transactionDeletionText("Kaffee", false, false))
        assertEquals(
            "Die Buchung „Kaffee“ wird dauerhaft gelöscht. Der Beleg wird ebenfalls gelöscht. Die zugehörige Einzahlung in ein Sparziel wird entfernt.",
            transactionDeletionText("Kaffee", true, true),
        )
    }

    @Test
    fun budgetTextSaysBookingsStayWithoutBudget() {
        assertEquals("Das Budget „Alltag“ wird dauerhaft gelöscht. Die Buchungen bleiben erhalten, ohne Budget.", budgetDeletionText("Alltag"))
    }

    @Test
    fun roundUpLineShowsOriginalAndSaved() {
        val line = roundUpLine(BigDecimal("12.30"), BigDecimal("13"), { it.setScale(2).toPlainString() })
        assertEquals("Original 12.30 · 0.70 gespart", line)
    }

    @Test
    fun roundedBookingKnowsItsOriginalAndContribution() {
        val store = MemoryStore()
        val repo = Repository(store) { ZoneId.of("Europe/Berlin") }
        repo.ensureDefaultHousehold()
        val household = repo.snapshot().households.single().id
        repo.saveAreaOptions(household, 70, 100, true)
        repo.saveTransaction(null, household, null, "Kaffee", BigDecimal("12.30"), LocalDate.of(2026, 12, 2), "", TransactionType.EXPENSE)
        val tx = Tx.of(store.all(Table.TRANSACTIONS).single())
        assertEquals(0, BigDecimal("12.3").compareTo(tx.roundUpOriginal))
        assertTrue(tx.hasLinkedContribution)
        repo.saveTransaction(null, household, null, "Brot", BigDecimal("3"), LocalDate.of(2026, 12, 2), "", TransactionType.EXPENSE)
        val plain = store.all(Table.TRANSACTIONS).map(Tx::of).first { it.title == "Brot" }
        assertFalse(plain.hasLinkedContribution)
    }
}
