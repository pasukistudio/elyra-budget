package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.str
import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Ein Zeitzonenwechsel darf automatische Buchungen nicht doppelt anlegen. Die Marke eines Termins
 * entsteht aus dem Kalendertag, nicht aus der Zone des Geräts (iOS: Fund F6, dort noch offen).
 */
class TimeZoneBookingTest {
    private val start = LocalDate.of(2026, 12, 1)
    private val today = LocalDate.of(2026, 12, 5)

    private fun repo(store: MemoryStore, zone: String) = Repository(store) { ZoneId.of(zone) }

    @Test
    fun movingWestAfterBookingDoesNotBookTheFixedCostAgain() {
        val store = MemoryStore()
        val berlin = repo(store, "Europe/Berlin")
        berlin.ensureDefaultHousehold()
        val household = berlin.snapshot().households.single().id
        berlin.saveFixedCost(null, household, null, "Miete", BigDecimal("700"), Frequency.MONTHLY, Schedule.FIXED_DAY, start, true, "")
        berlin.processAutomaticBookings(today)
        assertEquals(1, store.all(Table.TRANSACTIONS).size)
        val markerBefore = store.all(Table.TRANSACTIONS).single().str("fixed_cost_occurrence_date")

        val newYork = repo(store, "America/New_York")
        newYork.processAutomaticBookings(today)
        newYork.processAutomaticBookings(today.plusDays(1))
        assertEquals("Kein zweiter Eintrag für den 1. Dezember", 1, store.all(Table.TRANSACTIONS).size)
        assertEquals(markerBefore, store.all(Table.TRANSACTIONS).single().str("fixed_cost_occurrence_date"))
    }

    @Test
    fun movingEastAfterBookingDoesNotBookTheSavingsPlanAgain() {
        val store = MemoryStore()
        val newYork = repo(store, "America/New_York")
        newYork.ensureDefaultHousehold()
        val household = newYork.snapshot().households.single().id
        newYork.saveGoal(
            null, household, "Urlaub", false, BigDecimal("600"), null, BigDecimal("50"), "airplane", "#34C759",
            true, start, Frequency.MONTHLY, Schedule.FIXED_DAY,
        )
        newYork.processAutomaticBookings(today)
        val booked = store.all(Table.TRANSACTIONS).size
        val berlin = repo(store, "Europe/Berlin")
        berlin.processAutomaticBookings(today)
        assertEquals("Keine doppelte Einzahlung nach dem Wechsel", booked, store.all(Table.TRANSACTIONS).size)
        assertEquals(booked, store.all(Table.CONTRIBUTIONS).size)
    }
}
