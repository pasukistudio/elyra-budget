package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.F
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.data.str
import de.pasukistudio.elyrabudget.sync.AccountTakeover
import de.pasukistudio.elyrabudget.sync.ReceiptPath
import de.pasukistudio.elyrabudget.sync.SyncBackend
import de.pasukistudio.elyrabudget.sync.SyncEngine
import de.pasukistudio.elyrabudget.sync.SyncState
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException
import java.math.BigDecimal
import java.time.Duration
import java.time.Instant
import java.time.LocalDate

/** Zurück beim ersten Konto, bevor der erste Abgleich durch ist: Änderungen gehen nicht verloren (#367). */
class AccountAfterReturnTest {
    private val server = FakeServer()
    private val phone = Device(server, "anna")
    private val states = mutableMapOf<String, String>()
    private var owner = "anna"
    private var clock = Instant.parse("2026-12-01T08:00:00Z")
    private val day = LocalDate.of(2026, 12, 1)
    private lateinit var area: String

    private fun load(user: String): SyncState = states[user]?.let { Json.decodeFromString<SyncState>(it) } ?: SyncState()

    private fun save(user: String, state: SyncState) { states[user] = Json.encodeToString(SyncState.serializer(), state) }

    private suspend fun sync(backend: SyncBackend = server.backend(owner)) =
        SyncEngine(phone.store, backend, phone.settings, phone.receiptFiles, load(owner), { clock }) { save(owner, it) }.let { engine ->
            engine.sync().also { save(owner, engine.currentState) }
        }

    private suspend fun syncCleanly() = sync().also { assertTrue(it.problems.toString(), it.problems.isEmpty()) }

    private suspend fun takeOver(user: String) {
        val (_, state) = AccountTakeover.takeOver(
            phone.repo, server.backend(user), phone.receiptFiles, user,
            old = load(owner), target = load(user), accounts = states.keys + owner + user,
        )
        save(user, state)
        owner = user
    }

    private fun book(device: Device, household: String, title: String) =
        device.repo.saveTransaction(null, household, null, title, BigDecimal("2.00"), day, "", TransactionType.EXPENSE)

    private fun booking(title: String, device: Device = phone) = device.repo.snapshot().transactions.single { it.title == title }

    private fun rename(title: String, to: String, device: Device = phone) {
        val old = booking(title, device)
        device.repo.saveTransaction(old, old.householdId, null, to, old.amount, day, "", old.type)
    }

    private fun titles() = phone.repo.snapshot().transactions.map { it.title }.sorted()

    private fun onServer(household: String = area) = server.tables.getValue(Table.TRANSACTIONS).values
        .filter { it.str("household_id") == household && it.str("deleted_at") == null }
        .map { it.str("title")!! }
        .sorted()

    private fun offline() = object : SyncBackend by server.backend(owner) {
        override suspend fun householdIds(): List<String> = throw IOException("offline")
    }

    private fun uploadsFail() = object : SyncBackend by server.backend(owner) {
        override suspend fun upsert(rows: List<de.pasukistudio.elyrabudget.data.Row>, table: Table) {
            if (table == Table.TRANSACTIONS) throw IOException("offline")
            server.backend(owner).upsert(rows, table)
        }
    }

    private fun downloadsFail() = object : SyncBackend by server.backend(owner) {
        override suspend fun sequence(household: String): Long = throw IOException("offline")
    }

    /** Anna → Ben → Anna mit einem Bereich, in dem auch Dora ist; noch ohne Abgleich nach der Rückkehr. */
    private suspend fun returned(inCopy: () -> Unit = {}) {
        phone.repo.ensureDefaultHousehold()
        area = phone.repo.saveHousehold(null, "Haushalt", "house.fill", "#34C759", BigDecimal.ZERO)
        book(phone, area, "Einkauf")
        book(phone, area, "Weg")
        val receipt = phone.store.all(Table.TRANSACTIONS).single { it.str("title") == "Einkauf" }
        val path = ReceiptPath.make(area, receipt.id(), "bon.jpg")
        phone.files[path] = byteArrayOf(1, 2, 3)
        phone.store.put(Table.TRANSACTIONS, receipt + ("receipt_path" to F.s(path)))
        syncCleanly()
        server.members.getValue(area) += "dora"
        takeOver("ben")
        syncCleanly()
        inCopy()
        syncCleanly()
        takeOver("anna")
    }

    private suspend fun member(): Device = Device(server, "dora").also { it.sync() }

    @Test fun changesAndDeletionsBeforeTheFirstSyncAreKept() = runTest {
        returned()
        runCatching { sync(offline()) }
        rename("Einkauf", "Wocheneinkauf")
        phone.repo.deleteTransaction(booking("Weg").id)
        book(phone, area, "Neu")

        syncCleanly()

        assertEquals(listOf("Neu", "Wocheneinkauf"), onServer())
        assertEquals(listOf("Neu", "Wocheneinkauf"), titles())
        syncCleanly()
        assertEquals(listOf("Neu", "Wocheneinkauf"), titles())
    }

    @Test fun whatWasChangedInTheCopyStillGivesWayInASharedArea() = runTest {
        returned {
            rename("Einkauf", "In B geändert")
            phone.repo.deleteTransaction(booking("Weg").id)
        }
        runCatching { sync(offline()) }

        val report = syncCleanly()

        assertEquals(0, report.deletedRemotely)
        assertEquals(listOf("Einkauf", "Weg"), onServer())
        assertEquals(listOf("Einkauf", "Weg"), titles())
    }

    @Test fun aChangeSomeoneElseMadeMeanwhileWinsAndIsReported() = runTest {
        returned()
        runCatching { sync(offline()) }
        val dora = member()
        server.clock += Duration.ofMinutes(1)
        rename("Einkauf", "Vom Mitglied", dora)
        dora.sync()
        rename("Einkauf", "Von mir")

        val report = syncCleanly()

        assertEquals(1, report.supersededLocally)
        assertEquals(listOf("Vom Mitglied", "Weg"), onServer())
        assertEquals(listOf("Vom Mitglied", "Weg"), titles())
    }

    @Test fun aChangeIsKeptWhenTheFirstSyncStopsHalfway() = runTest {
        returned()
        rename("Einkauf", "Wocheneinkauf")
        assertTrue(sync(uploadsFail()).problems.isNotEmpty())
        sync(downloadsFail())

        syncCleanly()

        assertEquals(listOf("Weg", "Wocheneinkauf"), onServer())
    }

    /** Geholt, aber nicht hochgeladen; dann ändert ein Mitglied dieselbe Buchung. */
    @Test fun aLaterChangeOfAMemberWinsAfterAHalfwayFirstSync() = runTest {
        returned()
        rename("Einkauf", "Von mir")
        clock = server.clock
        assertTrue(sync(uploadsFail()).problems.isNotEmpty())
        val dora = member()
        server.clock += Duration.ofMinutes(1)
        rename("Einkauf", "Vom Mitglied", dora)
        dora.sync()
        clock = server.clock + Duration.ofMinutes(1)

        val report = syncCleanly()

        assertEquals(1, report.supersededLocally)
        assertEquals(listOf("Vom Mitglied", "Weg"), onServer())
        assertEquals(listOf("Vom Mitglied", "Weg"), titles())
    }

    @Test fun aChangeNextToAReceiptKeepsTheReceipt() = runTest {
        returned()
        runCatching { sync(offline()) }
        rename("Einkauf", "Wocheneinkauf")

        syncCleanly()

        val row = server.tables.getValue(Table.TRANSACTIONS).values.single { it.str("title") == "Wocheneinkauf" }
        assertNotNull(row.str("receipt_path"))
        assertNotNull(booking("Wocheneinkauf").receiptPath)
    }

    /** Der andere Weg zu „zuerst holen“: über das eigene „Persönlich“ des anderen Kontos. */
    @Test fun changesAreKeptAfterComingBackThroughAnotherPersonalArea() = runTest {
        val ben = Device(server, "ben")
        ben.repo.ensureDefaultHousehold()
        book(ben, ben.repo.snapshot().households.single().id, "Kino")
        ben.sync()
        phone.repo.ensureDefaultHousehold()
        area = phone.repo.snapshot().households.single().id
        book(phone, area, "Brot")
        book(phone, area, "Weg")
        syncCleanly()
        takeOver("ben")
        syncCleanly()
        takeOver("anna")

        rename("Brot", "Brötchen")
        phone.repo.deleteTransaction(booking("Weg").id)
        syncCleanly()

        assertEquals(listOf("Brötchen", "Kino"), onServer())
        assertEquals(listOf("Brötchen", "Kino"), titles())
    }

    /** Ben ist selbst Mitglied: Der Bereich wird nicht kopiert, Ungesendetes geht mit. */
    @Test fun anUnsentChangeInAnAreaBothShareIsNotDropped() = runTest {
        phone.repo.ensureDefaultHousehold()
        area = phone.repo.saveHousehold(null, "Haushalt", "house.fill", "#34C759", BigDecimal.ZERO)
        book(phone, area, "Einkauf")
        syncCleanly()
        server.members.getValue(area) += "ben"
        takeOver("ben")
        syncCleanly()
        takeOver("anna")
        syncCleanly()
        rename("Einkauf", "Ungesendet")
        takeOver("ben")

        syncCleanly()

        assertEquals(listOf("Ungesendet"), onServer())
    }

    /** Die App endet mitten in „Daten übernehmen“, nach dem Umschreiben und vor dem letzten Speichern. */
    @Test fun anInterruptedTakeoverStillTakesTheAccountFirst() = runTest {
        val ben = Device(server, "ben")
        ben.repo.ensureDefaultHousehold()
        ben.sync()
        phone.repo.ensureDefaultHousehold()
        area = phone.repo.snapshot().households.single().id
        book(phone, area, "Brot")
        syncCleanly()
        takeOver("ben")
        syncCleanly()
        rename("Brot", "In B geändert")
        syncCleanly()
        // Abbruch: Nur was `takeOver` unterwegs gespeichert hat, bleibt.
        AccountTakeover.takeOver(
            phone.repo, server.backend("anna"), phone.receiptFiles, "anna",
            old = load("ben"), target = load("anna"), accounts = states.keys + "anna",
        ) { save("anna", it) }

        takeOver("anna")
        syncCleanly()

        assertEquals(listOf("Brot"), onServer())
    }
}
