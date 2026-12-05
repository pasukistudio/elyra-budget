package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.FixedCost
import de.pasukistudio.elyrabudget.data.upcomingFixedCosts
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Table
import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class FixedCostEditingTest {
    private val zone = ZoneId.of("Europe/Berlin")
    private val today = LocalDate.now(zone)
    // Monatlich seit drei Monaten, damit mehrere Termine in der Vergangenheit liegen.
    private val anchor = today.minusMonths(3).withDayOfMonth(1)

    private fun setup(automatic: Boolean): Triple<Repository, String, FixedCost> {
        val store = MemoryStore()
        val repo = Repository(store) { zone }
        repo.ensureDefaultHousehold()
        val household = repo.snapshot().households.single().id
        repo.saveFixedCost(null, household, null, "Miete", BigDecimal("800"), Frequency.MONTHLY, Schedule.FIXED_DAY, anchor, automatic, "")
        return Triple(repo, household, repo.snapshot().fixedCosts.single())
    }

    private fun edit(repo: Repository, household: String, cost: FixedCost, amount: String, frequency: Frequency = cost.frequency, anchor: LocalDate = cost.anchorDate) =
        repo.saveFixedCost(cost, household, cost.budgetId, cost.title, BigDecimal(amount), frequency, cost.schedule, anchor, cost.automatic, cost.note)

    @Test
    fun changingTheAmountKeepsOverdueOccurrencesDue() {
        val (repo, household, cost) = setup(automatic = false)
        val before = repo.pendingManualBookings().map { it.second }
        assertTrue(before.size >= 3)
        edit(repo, household, cost, "900")
        val after = repo.pendingManualBookings()
        assertEquals(before, after.map { it.second })
        assertEquals(0, BigDecimal("900").compareTo(after.first().first.amount))
        assertEquals(before.first(), repo.snapshot().fixedCosts.single().effectiveDate)
    }

    @Test
    fun switchingToAutomaticDoesNotBookOldOpenDates() {
        val (repo, household, cost) = setup(automatic = false)
        assertTrue(repo.pendingManualBookings().size >= 3)
        repo.saveFixedCost(cost, household, cost.budgetId, cost.title, cost.amount, cost.frequency, cost.schedule, cost.anchorDate, true, cost.note, bookDue = true)
        // Wie in iOS: Alte offene Termine werden nicht auf einmal nachgebucht, es geht ab heute weiter.
        assertEquals(0, repo.snapshot().transactions.count { it.fixedCostId == cost.id })
        assertTrue(repo.snapshot().fixedCosts.single().effectiveDate!! >= today)
    }

    @Test
    fun changingTheRuleCountsFromToday() {
        val (repo, household, cost) = setup(automatic = false)
        edit(repo, household, cost, "800", frequency = Frequency.YEARLY, anchor = anchor)
        val changed = repo.snapshot().fixedCosts.single()
        assertEquals(today, changed.effectiveDate)
        assertTrue(repo.pendingManualBookings().none { it.second < today })
    }

    @Test
    fun changingTheAmountWithoutOpenPastDatesStartsToday() {
        val (repo, household, cost) = setup(automatic = false)
        repo.pendingManualBookings().forEach { (c, day) -> repo.bookFixedCostNow(c, day) }
        edit(repo, household, cost, "950")
        assertEquals(today, repo.snapshot().fixedCosts.single().effectiveDate)
        assertTrue(repo.pendingManualBookings().isEmpty())
    }

    @Test
    fun editingAnAutomaticFixedCostDoesNotBookPastAgain() {
        val (repo, household, cost) = setup(automatic = true)
        val first = repo.processAutomaticBookings(today)
        assertTrue(first >= 3)
        val booked = repo.snapshot().transactions.size
        edit(repo, household, cost, "900")
        assertEquals(0, repo.processAutomaticBookings(today))
        assertEquals(booked, repo.snapshot().transactions.size)
    }

    @Test
    fun nextDueSkipsBookedAndSkippedDates() {
        val cost = FixedCost(
            "c", "h", null, "Miete", BigDecimal("800"), Frequency.MONTHLY, Schedule.FIXED_DAY,
            LocalDate.of(2026, 1, 1), null, 1, false, false, null, "", "2026-02-01",
        )
        assertEquals(LocalDate.of(2026, 1, 1), cost.nextDue(LocalDate.of(2026, 1, 1)))
        val booked = setOf(LocalDate.of(2026, 1, 1))
        assertEquals(LocalDate.of(2026, 3, 1), cost.nextDue(LocalDate.of(2026, 1, 1), booked))
        assertEquals(LocalDate.of(2026, 3, 1), cost.nextOpenDue(booked))
    }

    @Test
    fun expiredPauseIsNotShownAsPaused() {
        val cost = FixedCost(
            "c", "h", null, "Miete", BigDecimal("800"), Frequency.MONTHLY, Schedule.FIXED_DAY,
            LocalDate.of(2026, 1, 1), null, 1, false, true, LocalDate.of(2026, 6, 30), "", "",
        )
        assertTrue(cost.isCurrentlyPaused(LocalDate.of(2026, 6, 30)))
        assertFalse(cost.isCurrentlyPaused(LocalDate.of(2026, 7, 1)))
        assertTrue(FixedCost("c", "h", null, "x", BigDecimal.ONE, Frequency.MONTHLY, Schedule.FIXED_DAY,
            LocalDate.of(2026, 1, 1), null, 1, false, true, null, "", "").isCurrentlyPaused(LocalDate.of(2030, 1, 1)))
    }

    @Test
    fun upcomingListSkipsActivePauseButKeepsExpiredPause() {
        fun cost(until: LocalDate?) = FixedCost(
            "c", "h", null, "Miete", BigDecimal("800"), Frequency.MONTHLY, Schedule.FIXED_DAY,
            LocalDate.of(2026, 1, 1), null, 1, false, true, until, "", "",
        )
        val july = java.time.YearMonth.of(2026, 7)
        // Pause bis 30.6. ist im Juli abgelaufen: der Termin am 1.7. steht in der Übersicht
        assertEquals(listOf(LocalDate.of(2026, 7, 1)), upcomingFixedCosts(listOf(cost(LocalDate.of(2026, 6, 30))), emptySet(), july).map { it.second })
        // Pause bis Jahresende: im Juli kein Termin
        assertTrue(upcomingFixedCosts(listOf(cost(LocalDate.of(2026, 12, 31))), emptySet(), july).isEmpty())
        // gebuchter Termin fällt weg
        assertTrue(upcomingFixedCosts(listOf(cost(LocalDate.of(2026, 6, 30))), setOf("c" to LocalDate.of(2026, 7, 1)), july).isEmpty())
    }
}

class FixedCostSaveBooksDueTest {
    private fun setup(): Pair<Repository, String> {
        val repo = Repository(MemoryStore()) { java.time.ZoneId.of("Europe/Berlin") }
        repo.ensureDefaultHousehold()
        return repo to repo.snapshot().households.single().id
    }

    private fun save(repo: Repository, household: String, automatic: Boolean, bookDue: Boolean) = repo.saveFixedCost(
        null, household, null, "Strom", java.math.BigDecimal("30"), Frequency.MONTHLY, Schedule.FIXED_DAY,
        java.time.LocalDate.now().minusDays(1), automatic, "", bookDue = bookDue,
    )

    @org.junit.Test
    fun savingAnAutomaticFixedCostFromTheEditorBooksTheDueDateAtOnce() {
        val (repo, household) = setup()
        save(repo, household, automatic = true, bookDue = true)
        org.junit.Assert.assertEquals(1, repo.snapshot().transactions.size)
    }

    @org.junit.Test
    fun aManualFixedCostIsNotBookedOnSave() {
        val (repo, household) = setup()
        save(repo, household, automatic = false, bookDue = true)
        org.junit.Assert.assertEquals(0, repo.snapshot().transactions.size)
    }

    @org.junit.Test
    fun savingWithoutTheEditorLeavesTheBookingToTheStart() {
        val (repo, household) = setup()
        save(repo, household, automatic = true, bookDue = false)
        org.junit.Assert.assertEquals(0, repo.snapshot().transactions.size)
    }
}
