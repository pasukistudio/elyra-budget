package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.MonthlyBudgetStatus
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.sync.AccountAreaStatus
import de.pasukistudio.elyrabudget.ui.ManageItem
import de.pasukistudio.elyrabudget.ui.PlanFigures
import de.pasukistudio.elyrabudget.ui.areaSharingText
import de.pasukistudio.elyrabudget.ui.budgetBookingSubtitle
import de.pasukistudio.elyrabudget.ui.budgetHistory
import de.pasukistudio.elyrabudget.ui.dropIndex
import de.pasukistudio.elyrabudget.ui.inOrder
import de.pasukistudio.elyrabudget.ui.statusOf
import java.math.BigDecimal
import java.time.LocalDate
import java.time.YearMonth
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Rechnen und Texte der Budgetseiten: Plankarte, Verlauf, Sortieren, Bereiche. */
class BudgetScreensTest {
    private val heights = listOf(100, 100, 50, 100)

    @Test
    fun aRowTakesAPlaceOnceItCoversTheMiddle() {
        assertEquals(0, dropIndex(heights, 0, 49f))
        assertEquals(1, dropIndex(heights, 0, 51f))
        assertEquals(2, dropIndex(heights, 0, 130f))
        assertEquals(3, dropIndex(heights, 0, 900f))
        assertEquals(3, dropIndex(heights, 3, -20f))
        assertEquals(2, dropIndex(heights, 3, -30f))
        assertEquals(0, dropIndex(heights, 3, -900f))
        assertEquals(5, dropIndex(heights, 5, 10f))
    }

    @Test
    fun chosenOrderKeepsNewItemsAtTheEnd() {
        fun item(id: String) = ManageItem(id, id, null, "cart.fill", "#FF9500")
        assertEquals(listOf("b", "a", "c"), inOrder(listOf(item("a"), item("b"), item("c")), listOf("b", "x", "a")).map { it.id })
    }

    @Test
    fun planCountsOnlyBudgetsWithALimit() {
        val figures = PlanFigures.of(listOf(BigDecimal(100) to BigDecimal(40), BigDecimal.ZERO to BigDecimal(70), BigDecimal(50) to BigDecimal(60)))
        assertEquals(PlanFigures(BigDecimal(150), BigDecimal(100)), figures)
    }

    @Test
    fun historyGoesBackFromTheChosenMonth() {
        val repo = Repository(MemoryStore())
        repo.ensureDefaultHousehold()
        val area = repo.snapshot().households.single().id
        repo.saveBudget(null, area, "Alltag", "cart.fill", "#FF9500", BigDecimal(100), true)
        val id = repo.snapshot().budgets.single().id
        fun book(amount: Int, day: LocalDate, type: TransactionType = TransactionType.EXPENSE) =
            repo.saveTransaction(null, area, id, "Kauf", BigDecimal(amount), day, "", type)
        book(80, LocalDate.of(2026, 9, 3))
        book(120, LocalDate.of(2026, 11, 3))
        book(30, LocalDate.of(2026, 11, 4), TransactionType.REFUND)
        book(999, LocalDate.of(2026, 12, 4))
        val snapshot = repo.snapshot()
        val budget = snapshot.budgets.single()
        val history = budgetHistory(budget, snapshot.transactions, YearMonth.of(2026, 11))
        assertEquals((8..11).map { YearMonth.of(2026, it) }, history.map { it.first })
        assertEquals(listOf(0, 80, 0, 90), history.map { it.second.toInt() })
        assertEquals(MonthlyBudgetStatus.ORANGE, snapshot.statusOf(BigDecimal(90), budget.limit, area))
        val refund = snapshot.transactions.first { it.type == TransactionType.REFUND }
        assertEquals("Alltag · Rückerstattung · 4. Nov.", budgetBookingSubtitle(budget, refund, LocalDate.of(2026, 12, 1)))
    }

    @Test
    fun areasSayWhoSeesThem() {
        assertEquals("Geteilt mit 2", areaSharingText(AccountAreaStatus.Owner(2)))
        assertEquals("Nur du", areaSharingText(AccountAreaStatus.Owner(0)))
        assertEquals("Nur du", areaSharingText(AccountAreaStatus.SignedOut))
        assertEquals("Geteilt", areaSharingText(AccountAreaStatus.Member))
        assertNull(areaSharingText(AccountAreaStatus.Unknown))
    }
}
