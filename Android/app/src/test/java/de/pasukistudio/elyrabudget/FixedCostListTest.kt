package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.ui.dueDateText
import de.pasukistudio.elyrabudget.ui.dueLine
import de.pasukistudio.elyrabudget.ui.fixedCostDeletionText
import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class FixedCostListTest {
    private val today = LocalDate.of(2026, 12, 5)

    @Test
    fun dueDateShowsTheYearOnlyOutsideThisYear() {
        assertEquals("1. Dez.", dueDateText(LocalDate.of(2026, 12, 1), today).replace("Dez", "Dez"))
        assertTrue(dueDateText(LocalDate.of(2027, 1, 3), today).endsWith("2027"))
    }

    @Test
    fun overdueDatesAreMarked() {
        val (late, lateFlag) = dueLine(LocalDate.of(2026, 12, 1), today)
        assertTrue(late.endsWith(" · überfällig"))
        assertTrue(lateFlag)
        val (soon, soonFlag) = dueLine(today, today)
        assertFalse(soon.contains("überfällig"))
        assertFalse(soonFlag)
    }

    @Test
    fun deletionTextSaysBookedOccurrencesStay() {
        assertEquals("„Miete“ wird dauerhaft gelöscht. Bereits gebuchte Termine bleiben in den Buchungen.", fixedCostDeletionText("Miete"))
    }

    @Test
    fun bookingAllDueOccurrencesCreatesOneBookingEach() {
        val zone = ZoneId.of("Europe/Berlin")
        val store = MemoryStore()
        val repo = Repository(store) { zone }
        repo.ensureDefaultHousehold()
        val household = repo.snapshot().households.single().id
        val anchor = LocalDate.now(zone).minusMonths(2).withDayOfMonth(1)
        repo.saveFixedCost(null, household, null, "Miete", BigDecimal("800"), Frequency.MONTHLY, Schedule.FIXED_DAY, anchor, false, "")
        val pending = repo.pendingManualBookings()
        assertTrue(pending.size >= 3)
        repo.bookFixedCostsNow(pending)
        assertEquals(pending.size, store.all(Table.TRANSACTIONS).size)
        assertTrue(repo.pendingManualBookings().isEmpty())
    }
}
