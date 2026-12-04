package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.ui.isAmountInput
import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SavingsGoalRoundingTest {
    private fun repo(zone: ZoneId): Pair<Repository, String> {
        val repo = Repository(MemoryStore()) { zone }
        repo.ensureDefaultHousehold()
        return repo to repo.snapshot().households.single().id
    }

    @Test
    fun goalAmountsAreRoundedToCents() {
        val (repo, household) = repo(ZoneId.of("Europe/Berlin"))
        repo.saveGoal(
            null, household, "Urlaub", false, BigDecimal("1000.005"), null, BigDecimal("33.333"),
            "banknote", "#34C759", false, LocalDate.of(2026, 12, 1), Frequency.MONTHLY, Schedule.FIXED_DAY,
        )
        val goal = repo.snapshot().goals.single()
        assertEquals(BigDecimal("1000.01"), goal.targetAmount)
        assertEquals(BigDecimal("33.33"), goal.contributionAmount)
    }

    @Test
    fun amountFieldAcceptsAtMostTwoDecimals() {
        assertTrue(isAmountInput("12,34"))
        assertTrue(isAmountInput("12."))
        assertTrue(isAmountInput(""))
        assertFalse(isAmountInput("12,345"))
        assertFalse(isAmountInput("1,2,3"))
        assertFalse(isAmountInput("12a"))
    }

    /** F6: Marker und IDs hängen am Termin (Kalendertag), nicht an der Zone des Geräts. */
    @Test
    fun automaticBookingsAreTheSameInEveryTimeZone() {
        fun bookings(zone: String): Set<Pair<String, LocalDate?>> {
            val (repo, household) = repo(ZoneId.of(zone))
            repo.saveFixedCost(
                null, household, null, "Miete", BigDecimal("800"), Frequency.MONTHLY, Schedule.FIXED_DAY,
                LocalDate.of(2026, 9, 1), true, "",
            )
            repo.processAutomaticBookings(LocalDate.of(2026, 12, 4))
            return repo.snapshot().transactions.map { it.id to it.fixedCostOccurrence }.toSet()
        }
        val berlin = bookings("Europe/Berlin")
        assertEquals(4, berlin.size)
        assertEquals(berlin.map { it.second }.toSet(), bookings("Pacific/Auckland").map { it.second }.toSet())
        assertEquals(berlin.map { it.second }.toSet(), bookings("America/Los_Angeles").map { it.second }.toSet())
    }
}
