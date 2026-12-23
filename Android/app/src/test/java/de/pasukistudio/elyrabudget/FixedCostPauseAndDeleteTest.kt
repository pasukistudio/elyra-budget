package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.FixedCost
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.str
import de.pasukistudio.elyrabudget.ui.fixedCostBookingDeletionText
import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Pause, Erinnerung und das Löschen gebuchter Fixkosten verhalten sich wie in der iOS-App. */
class FixedCostPauseAndDeleteTest {
    private val zone = ZoneId.of("Europe/Berlin")
    private val today = LocalDate.now(zone)
    private val anchor = today.minusMonths(3).withDayOfMonth(1)
    private val store = MemoryStore()
    private val repo = Repository(store) { zone }
    private lateinit var household: String

    private fun cost(automatic: Boolean): FixedCost {
        repo.ensureDefaultHousehold()
        household = repo.snapshot().households.single().id
        repo.saveFixedCost(null, household, null, "Miete", BigDecimal("800"), Frequency.MONTHLY, Schedule.FIXED_DAY, anchor, automatic, "")
        return repo.snapshot().fixedCosts.single()
    }

    private fun bookEverything(cost: FixedCost) {
        if (cost.automatic) repo.processAutomaticBookings(today)
        else repo.pendingManualBookings(today).forEach { (c, due) -> repo.bookFixedCostNow(c, due) }
    }

    private fun save(cost: FixedCost, paused: Boolean? = null, reminder: Boolean? = null, pauseUntil: LocalDate? = null) =
        repo.saveFixedCost(
            cost, household, cost.budgetId, cost.title, cost.amount, cost.frequency, cost.schedule, cost.anchorDate,
            cost.automatic, cost.note, reminder, paused, pauseUntil,
        )

    @Test
    fun endingThePauseContinuesFromToday() {
        val cost = cost(automatic = true)
        bookEverything(cost)
        save(repo.snapshot().fixedCosts.single(), paused = true, pauseUntil = today.plusMonths(2))
        assertEquals(today, repo.snapshot().fixedCosts.single().effectiveDate)
    }

    @Test
    fun reminderChangeAlsoStartsFromToday() {
        val cost = cost(automatic = true)
        bookEverything(cost)
        save(repo.snapshot().fixedCosts.single(), reminder = false)
        assertEquals(today, repo.snapshot().fixedCosts.single().effectiveDate)
    }

    @Test
    fun savingWithoutChangeLeavesTheDateAlone() {
        val cost = cost(automatic = true)
        bookEverything(cost)
        val before = repo.snapshot().fixedCosts.single().effectiveDate
        save(repo.snapshot().fixedCosts.single())
        assertEquals(before, repo.snapshot().fixedCosts.single().effectiveDate)
    }

    @Test
    fun deletingAManualBookingMakesItDueAgain() {
        val cost = cost(automatic = false)
        bookEverything(cost)
        assertTrue(repo.pendingManualBookings(today).isEmpty())
        val booking = store.all(Table.TRANSACTIONS).minByOrNull { it.str("fixed_cost_occurrence_date")!! }!!
        repo.deleteTransaction(booking.str("id")!!)
        assertEquals(1, repo.pendingManualBookings(today).size)
        assertEquals("", repo.snapshot().fixedCosts.single().skipped)
    }

    @Test
    fun deletingAnAutomaticBookingIsSkippedForGood() {
        val cost = cost(automatic = true)
        bookEverything(cost)
        val booking = store.all(Table.TRANSACTIONS).minByOrNull { it.str("fixed_cost_occurrence_date")!! }!!
        repo.deleteTransaction(booking.str("id")!!)
        assertEquals(0, repo.processAutomaticBookings(today))
        assertTrue(repo.snapshot().fixedCosts.single().skipped.isNotEmpty())
    }

    @Test
    fun deletionHintNamesTheRealOutcome() {
        assertEquals("Der Termin wird nicht erneut gebucht.", fixedCostBookingDeletionText(true))
        assertEquals("Die Fixkosten werden wieder fällig.", fixedCostBookingDeletionText(false))
    }

    /** Der Hinweis beim Pausieren erscheint nur, wenn dadurch wirklich Termine entfallen (#501). */
    @Test
    fun overdueDatesAreRecognisedBeforePausing() {
        val store = MemoryStore()
        val repo = de.pasukistudio.elyrabudget.data.Repository(store) { java.time.ZoneId.of("Europe/Berlin") }
        repo.ensureDefaultHousehold()
        val household = repo.snapshot().households.single().id
        val anchor = java.time.LocalDate.of(2026, 10, 1)
        repo.saveFixedCost(
            null, household, null, "Miete", java.math.BigDecimal("100"), de.pasukistudio.elyrabudget.data.Frequency.MONTHLY,
            de.pasukistudio.elyrabudget.data.Schedule.FIXED_DAY, anchor, false, "",
        )
        fun overdue(today: java.time.LocalDate) = repo.snapshot().let { it.fixedCosts.single().hasOverdue(it.transactions, today) }
        // Am Fälligkeitstag selbst ist noch nichts überfällig.
        assertEquals(false, overdue(anchor))
        assertEquals(true, overdue(anchor.plusDays(1)))
        repo.bookFixedCostNow(repo.snapshot().fixedCosts.single(), anchor)
        assertEquals(false, overdue(anchor.plusDays(1)))
        assertEquals(true, overdue(anchor.plusMonths(1).plusDays(1)))
    }
}
