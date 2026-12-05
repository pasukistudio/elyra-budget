package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.F
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionType
import java.math.BigDecimal
import java.time.Instant
import java.time.LocalDate
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonNull
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** `created_at` von Fixkosten und Buchungen: lokal gesetzt, nie überschrieben, Reihenfolge der Fixkosten wie iOS. */
class CreatedAtTest {
    private val anchor = LocalDate.of(2027, 1, 1)

    private fun Device.addCost(title: String) =
        repo.saveFixedCost(null, repo.snapshot().households.first().id, null, title, BigDecimal("10"), Frequency.MONTHLY, Schedule.FIXED_DAY, anchor, false, "")

    @Test
    fun fixedCostsAreListedInTheOrderTheyWereCreated() {
        val d = Device(FakeServer(), "anna")
        d.repo.ensureDefaultHousehold()
        d.addCost("Strom")
        Thread.sleep(5)
        d.addCost("Internet")
        Thread.sleep(5)
        d.addCost("Miete")
        assertEquals(listOf("Strom", "Internet", "Miete"), d.repo.snapshot().fixedCosts.map { it.title })
    }

    @Test
    fun editingKeepsTheCreationTime() {
        val d = Device(FakeServer(), "anna")
        d.repo.ensureDefaultHousehold()
        d.addCost("Strom")
        val first = d.repo.snapshot().fixedCosts.single()
        assertNotNull(first.createdAt)
        Thread.sleep(5)
        d.repo.saveFixedCost(first, first.householdId, null, "Strom neu", BigDecimal("12"), first.frequency, first.schedule, first.anchorDate, false, "")
        assertEquals(first.createdAt, d.repo.snapshot().fixedCosts.single().createdAt)

        d.repo.saveTransaction(null, first.householdId, null, "Brot", BigDecimal("3"), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE)
        val tx = d.repo.snapshot().transactions.single()
        assertNotNull(tx.createdAt)
        Thread.sleep(5)
        d.repo.saveTransaction(tx, tx.householdId, null, "Brot", BigDecimal("4"), tx.date, "", TransactionType.EXPENSE)
        assertEquals(tx.createdAt, d.repo.snapshot().transactions.single().createdAt)
    }

    @Test
    fun theOrderIsTheSameOnAnotherDevice() = runTest {
        val server = FakeServer()
        val a = Device(server, "anna")
        a.repo.ensureDefaultHousehold()
        a.addCost("Strom")
        Thread.sleep(5)
        a.addCost("Internet")
        a.sync()
        val b = Device(server, "anna")
        b.sync()
        assertEquals(listOf("Strom", "Internet"), b.repo.snapshot().fixedCosts.map { it.title })
        assertEquals(a.repo.snapshot().fixedCosts.map { it.createdAt }, b.repo.snapshot().fixedCosts.map { it.createdAt })
    }

    @Test
    fun aRowWithoutCreationTimeNeverSendsNull() = runTest {
        val server = FakeServer()
        val a = Device(server, "anna")
        a.repo.ensureDefaultHousehold()
        a.addCost("Alt")
        val row = a.store.all(Table.FIXED_COSTS).single()
        a.store.put(Table.FIXED_COSTS, row + ("created_at" to F.nul))
        a.sync()
        val onServer = server.tables.getValue(Table.FIXED_COSTS).values.single()
        assertTrue(onServer["created_at"] == null)
        // Ein Server, der die Zeit vergeben hat, liefert sie beim nächsten Herunterladen.
        assertNull(a.repo.snapshot().fixedCosts.single().createdAt)
    }

    @Test
    fun anUnusualExpenseIsJudgedByWhenItWasCreatedNotByItsBookingDay() {
        val d = Device(FakeServer(), "anna")
        d.repo.ensureDefaultHousehold()
        val h = d.repo.snapshot().households.first().id
        // Eine Buchung für einen alten Tag, die gerade erst angelegt wurde, zählt als neu.
        d.repo.saveTransaction(null, h, null, "Nachtrag", BigDecimal("500"), LocalDate.now().minusDays(20), "", TransactionType.EXPENSE)
        val tx = d.repo.snapshot().transactions.single()
        assertTrue(tx.createdAt!! > Instant.now().minusSeconds(60))
    }
}
