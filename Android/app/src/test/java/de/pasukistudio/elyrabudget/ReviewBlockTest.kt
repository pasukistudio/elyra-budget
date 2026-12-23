package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.BudgetLimits
import de.pasukistudio.elyrabudget.data.F
import de.pasukistudio.elyrabudget.data.OccurrenceDay
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.str
import java.math.BigDecimal
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Test

/** Review 1.7.4: dieselben Regeln wie iOS für #537, #539, #544 und #546. */
class ReviewBlockTest {
    private val day = LocalDate.of(2026, 12, 1)

    private fun area(device: Device) = device.repo.snapshot().households.single()

    private fun Device.book(title: String) = repo.saveTransaction(
        null, area(this).id, null, title, BigDecimal("5"), day, "", TransactionType.EXPENSE, null,
    )

    private fun Device.setCurrency(code: String) {
        val row = store.all(Table.HOUSEHOLDS).single()
        store.put(Table.HOUSEHOLDS, row + ("currency" to F.s(code)))
    }

    @Test
    fun anEveningFarToTheEastKeepsItsDay() {
        fun at(local: String, made: String) = LocalDateTime.parse(local).atZone(ZoneId.of(made)).toInstant()
        val midnightNewYork = at("2026-11-30T00:00", "America/New_York")
        assertEquals(LocalDate.of(2026, 11, 30), OccurrenceDay.of(midnightNewYork, ZoneId.of("Asia/Tokyo")))
        val midnightBerlin = at("2026-12-01T00:00", "Europe/Berlin")
        assertEquals(LocalDate.of(2026, 12, 1), OccurrenceDay.of(midnightBerlin, ZoneId.of("America/New_York")))
    }

    /** Erste Anmeldung eines neuen Geräts mit anderer Regionswährung. */
    @Test
    fun theAccountKeepsItsCurrencyAtTheFirstSignIn() = runTest {
        val server = FakeServer()
        val first = Device(server, "anna")
        first.repo.ensureDefaultHousehold()
        first.setCurrency("EUR")
        first.book("Brot")
        first.sync()

        val second = Device(server, "anna")
        second.repo.ensureDefaultHousehold()
        second.setCurrency("CHF")
        de.pasukistudio.elyrabudget.sync.mergeLocalPersonalIntoAccount(second.repo, server.backend("anna"), second.receiptFiles)
        second.sync()
        second.sync()

        assertEquals("EUR", area(second).currency)
        assertEquals("EUR", server.tables.getValue(Table.HOUSEHOLDS).values.single().str("currency") ?: "EUR")
    }

    /** Auch nur ein Monatsbudget für einen einzelnen Monat ist ein Betrag des Kontos. */
    @Test
    fun aSingleMonthlyBudgetKeepsTheAccountsCurrency() = runTest {
        val server = FakeServer()
        val first = Device(server, "anna")
        first.repo.ensureDefaultHousehold()
        first.setCurrency("EUR")
        val id = "22222222-2222-2222-2222-222222222222"
        first.store.put(
            Table.ALLOCATIONS,
            mapOf("id" to F.s(id), "household_id" to F.s(area(first).id), "month" to F.day(day), "amount" to F.n(BigDecimal("500"))),
        )
        first.sync()

        val second = Device(server, "anna")
        second.repo.ensureDefaultHousehold()
        second.setCurrency("CHF")
        de.pasukistudio.elyrabudget.sync.mergeLocalPersonalIntoAccount(second.repo, server.backend("anna"), second.receiptFiles)

        assertEquals("EUR", area(second).currency)
    }

    /** Die Sicherung von vor der Anmeldung bringt ihr eigenes „Persönlich“, ohne dass die App zusammenführt (offline). */
    @Test
    fun anImportedPersonalAreaBecomesTheAccountsAtTheNextSync() = runTest {
        val server = FakeServer()
        val device = Device(server, "anna")
        device.repo.ensureDefaultHousehold()
        device.book("Konto")
        device.sync()
        val account = area(device).id

        // Wie nach dem Import: der Bereich des Kontos ist weg und zum Holen vorgemerkt, ein fremder ist da.
        device.store.clearAll()
        device.state = de.pasukistudio.elyrabudget.sync.AccountTakeover.forgetting(device.state, emptySet())
        device.repo.ensureDefaultHousehold()
        device.book("Sicherung")
        device.sync()
        device.sync()

        assertEquals(account, area(device).id)
        assertEquals(1, server.tables.getValue(Table.HOUSEHOLDS).size)
        assertEquals(
            listOf("Konto", "Sicherung"),
            device.repo.snapshot().transactions.map { it.title }.sorted(),
        )
    }

    /** Ein neu geholter Bereich schickt seine Standardwährung nicht an alle. */
    @Test
    fun aFetchedAreaKeepsTheCurrencyOfTheAccount() = runTest {
        val server = FakeServer()
        val device = Device(server, "anna")
        device.repo.ensureDefaultHousehold()
        device.setCurrency("CHF")
        device.book("Brot")
        device.sync()
        device.sync()

        device.store.clearAll()
        device.state = de.pasukistudio.elyrabudget.sync.AccountTakeover.forgetting(device.state, emptySet())
        device.sync()
        device.sync()

        assertEquals("CHF", area(device).currency)
        assertEquals("CHF", server.tables.getValue(Table.HOUSEHOLDS).values.single().str("currency"))
    }

    /** Bricht die App ab, nachdem das importierte „Persönlich“ die ID bekam, darf im Konto nichts gelöscht werden. */
    @Test
    fun anAbortRightAfterTheAdoptionDeletesNothingInTheAccount() = runTest {
        val server = FakeServer()
        val device = Device(server, "anna")
        device.repo.ensureDefaultHousehold()
        device.book("Konto")
        device.sync()
        val account = area(device).id

        device.store.clearAll()
        device.state = de.pasukistudio.elyrabudget.sync.AccountTakeover.forgetting(device.state, emptySet())
        device.repo.ensureDefaultHousehold()
        device.book("Sicherung")
        // Nur die ID wechselt, der Stand des Bereichs wird nicht mehr angepasst.
        de.pasukistudio.elyrabudget.sync.mergeLocalPersonalIntoAccount(device.store, server.backend("anna"), device.receiptFiles, listOf(account))
        assertEquals(account, area(device).id)
        device.sync()
        device.sync()

        assertEquals(0, server.tables.getValue(Table.TRANSACTIONS).values.count { it.str("deleted_at") != null })
        assertEquals(listOf("Konto", "Sicherung"), device.repo.snapshot().transactions.map { it.title }.sorted())
    }
}
