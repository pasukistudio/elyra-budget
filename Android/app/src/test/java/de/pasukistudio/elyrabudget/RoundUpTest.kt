package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.applyRoundUps
import de.pasukistudio.elyrabudget.data.dec
import de.pasukistudio.elyrabudget.data.saveAreaOptions
import java.math.BigDecimal
import java.time.LocalDate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class RoundUpTest {
    private fun setup(): Triple<MemoryStore, Repository, String> {
        val store = MemoryStore()
        val repo = Repository(store) { java.time.ZoneId.of("Europe/Berlin") }
        repo.ensureDefaultHousehold()
        val household = store.all(Table.HOUSEHOLDS).single().let { it["id"].toString().trim('"') }
        return Triple(store, repo, household)
    }

    @Test
    fun roundsExpensesUpAndBooksTheDifference() {
        val (store, repo, household) = setup()
        repo.saveTransaction(null, household, null, "Kaffee", BigDecimal("3.20"), LocalDate.of(2026, 3, 4), "", TransactionType.EXPENSE)
        repo.saveAreaOptions(household, 70, 100, true)
        val tx = store.all(Table.TRANSACTIONS).single()
        assertEquals(0, BigDecimal(4).compareTo(tx.dec("amount")))
        assertEquals(0, BigDecimal("3.2").compareTo(tx.dec("round_up_original_amount")))
        val contribution = store.all(Table.CONTRIBUTIONS).single()
        assertEquals(0, BigDecimal("0.8").compareTo(contribution.dec("amount")))
        assertEquals(1, store.all(Table.SAVINGS_GOALS).size)
    }

    @Test
    fun secondRunChangesNothing() {
        val (_, repo, household) = setup()
        repo.saveTransaction(null, household, null, "Brot", BigDecimal("2.10"), LocalDate.of(2026, 3, 4), "", TransactionType.EXPENSE)
        repo.saveAreaOptions(household, 70, 100, true)
        assertEquals(0, repo.applyRoundUps())
    }

    @Test
    fun incomeStaysExactAndWholeAmountsGetNoContribution() {
        val (store, repo, household) = setup()
        repo.saveTransaction(null, household, null, "Lohn", BigDecimal("100.50"), LocalDate.of(2026, 3, 1), "", TransactionType.INCOME)
        repo.saveTransaction(null, household, null, "Miete", BigDecimal("5.00"), LocalDate.of(2026, 3, 1), "", TransactionType.EXPENSE)
        repo.saveAreaOptions(household, 70, 100, true)
        assertEquals(0, store.all(Table.CONTRIBUTIONS).size)
        val income = store.all(Table.TRANSACTIONS).first { it["title"].toString().contains("Lohn") }
        assertEquals(0, BigDecimal("100.5").compareTo(income.dec("amount")))
        assertNull(income["round_up_original_amount"]?.toString()?.takeIf { it != "null" })
    }
}
