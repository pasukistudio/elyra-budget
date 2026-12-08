package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.BackupCodec
import de.pasukistudio.elyrabudget.data.BackupProfile
import de.pasukistudio.elyrabudget.data.F
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.str
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.Instant
import java.time.YearMonth
import java.time.ZoneId

class ArchiveDateTest {
    private val zone = ZoneId.of("Europe/Berlin")

    private fun Device.addBudget(): String {
        repo.ensureDefaultHousehold()
        repo.saveBudget(null, repo.snapshot().households.single().id, "Essen", "cart.fill", "#FF9500", BigDecimal("200"), true)
        return repo.snapshot().budgets.single().id
    }

    private fun Device.date() = repo.snapshot().budgets.single().archivedAt
    private fun FakeServer.date() = F.instant(tables.getValue(Table.BUDGETS).values.single().str("archived_at"))

    @Test
    fun archivingSetsTheDateAndRestoringEmptiesIt() = runTest {
        val server = FakeServer()
        val phone = Device(server, "anna")
        val budget = phone.addBudget()
        phone.sync()

        phone.repo.archiveBudget(budget, true)
        val date = phone.date()
        assertNotNull(date)
        phone.sync()
        assertEquals(date, server.date())

        phone.repo.archiveBudget(budget, false)
        assertNull(phone.date())
        phone.sync()
        assertNull(server.date())
    }

    @Test
    fun editingAnArchivedBudgetKeepsTheDate() = runTest {
        val server = FakeServer()
        val phone = Device(server, "anna")
        val id = phone.addBudget()
        phone.repo.archiveBudget(id, true)
        val date = phone.date()
        val budget = phone.repo.snapshot().budgets.single()

        phone.repo.saveBudget(budget, budget.householdId, "Lebensmittel", "cart.fill", "#FF9500", BigDecimal("250"), true)

        assertEquals(date, phone.date())
    }

    /** Ein Gerät, das archiviert hat, bevor es das Datum gab, leert das Datum des Servers nicht. */
    @Test
    fun aDeviceWithoutTheDateNeverEmptiesIt() = runTest {
        val server = FakeServer()
        val phone = Device(server, "anna")
        val budget = phone.addBudget()
        phone.repo.archiveBudget(budget, true)
        phone.sync()
        val date = server.date()
        val row = phone.store.all(Table.BUDGETS).single()
        phone.store.put(Table.BUDGETS, row - "archived_at" + ("name" to JsonPrimitive("Umbenannt")))

        phone.sync()

        assertEquals(date, server.date())
    }

    /** Der Zähler steht schon hinter den Budgets, die Daten kommen trotzdem einmal an. */
    @Test
    fun datesOfAnAlreadySyncedAreaAreFetchedOnce() = runTest {
        val server = FakeServer()
        val phone = Device(server, "anna")
        val budget = phone.addBudget()
        phone.repo.archiveBudget(budget, true)
        phone.sync()
        val date = server.date()
        // Stand einer App ohne die Spalte.
        phone.store.put(Table.BUDGETS, phone.store.all(Table.BUDGETS).single() - "archived_at")
        val household = phone.repo.snapshot().households.single().id
        val known = phone.state.households.getValue(household)
        known.hasArchiveDates = false
        known.fingerprints["budgets/$budget"] =
            de.pasukistudio.elyrabudget.sync.SyncEngine.fingerprint(phone.store.all(Table.BUDGETS).single())

        phone.sync()

        assertEquals(date, phone.date())
        assertTrue(phone.state.households.getValue(household).hasArchiveDates)
        assertEquals(0, phone.sync().received)
    }

    @Test
    fun anArchivedBudgetCountsUpToTheMonthItWasArchivedIn() {
        val phone = Device(FakeServer(), "anna")
        val id = phone.addBudget()
        phone.repo.archiveBudget(id, true)
        // 31. März, 23:30 UTC ist in Berlin schon April.
        phone.store.put(Table.BUDGETS, phone.store.all(Table.BUDGETS).single() + ("archived_at" to F.timestamp(Instant.parse("2026-03-31T23:30:00Z"))))
        val snapshot = phone.repo.snapshot()
        val budget = snapshot.budgets.single()

        assertTrue(snapshot.countsTowardsLimit(budget, YearMonth.of(2026, 2), zone))
        assertTrue(snapshot.countsTowardsLimit(budget, YearMonth.of(2026, 4), zone))
        assertFalse(snapshot.countsTowardsLimit(budget, YearMonth.of(2026, 5), zone))
    }

    @Test
    fun backupCarriesTheDate() {
        val phone = Device(FakeServer(), "anna")
        phone.repo.archiveBudget(phone.addBudget(), true)

        val data = BackupCodec.export(phone.store, { null }, BackupProfile("Anna"), java.time.ZoneOffset.UTC, Instant.parse("2030-01-01T00:00:00Z"))
        val restored = Device(FakeServer(), "anna")
        BackupCodec.apply(BackupCodec.parse(data, java.time.ZoneOffset.UTC), restored.store)

        assertEquals(phone.date()!!.epochSecond, restored.date()!!.epochSecond)
    }
}
