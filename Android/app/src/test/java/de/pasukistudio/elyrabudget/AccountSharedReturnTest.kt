package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.F
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.data.str
import de.pasukistudio.elyrabudget.sync.AccountSwitch
import de.pasukistudio.elyrabudget.sync.AccountTakeover
import de.pasukistudio.elyrabudget.sync.ReceiptPath
import de.pasukistudio.elyrabudget.sync.SyncBackend
import de.pasukistudio.elyrabudget.sync.SyncEngine
import de.pasukistudio.elyrabudget.sync.SyncState
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException
import java.math.BigDecimal
import java.time.LocalDate

/** Zurück zu einem Konto: geteilte Bereiche (#356) und ein Abbruch vor dem ersten Abgleich. */
class AccountSharedReturnTest {
    private val server = FakeServer()
    private val phone = Device(server, "anna")
    private val states = mutableMapOf<String, String>()
    private var owner = "anna"
    private val day = LocalDate.of(2026, 12, 1)

    private fun load(user: String): SyncState = states[user]?.let { Json.decodeFromString<SyncState>(it) } ?: SyncState()

    private fun save(user: String, state: SyncState) { states[user] = Json.encodeToString(SyncState.serializer(), state) }

    private suspend fun sync(backend: SyncBackend = server.backend(owner)) =
        SyncEngine(phone.store, backend, phone.settings, phone.receiptFiles, load(owner)) { save(owner, it) }.let { engine ->
            engine.sync().also { save(owner, engine.currentState) }
        }

    private suspend fun syncCleanly() = sync().let { assertTrue(it.problems.toString(), it.problems.isEmpty()) }

    private suspend fun takeOver(user: String) {
        val (_, state) = AccountTakeover.takeOver(
            phone.repo, server.backend(user), phone.receiptFiles, user,
            old = load(owner), target = load(user), accounts = states.keys + owner + user,
        )
        save(user, state)
        owner = user
    }

    private suspend fun switchTo(user: String) {
        takeOver(user)
        syncCleanly()
    }

    private fun book(device: Device, household: String, title: String, amount: String = "2.00") =
        device.repo.saveTransaction(null, household, null, title, BigDecimal(amount), day, "", TransactionType.EXPENSE)

    private fun booking(title: String) = phone.repo.snapshot().transactions.single { it.title == title }

    /** Titel und Betrag je Buchung eines Bereichs auf dem Server. */
    private fun onServer(household: String) = server.tables.getValue(Table.TRANSACTIONS).values
        .filter { it.str("household_id") == household && it.str("deleted_at") == null }
        .map { it.str("title")!! + " " + BigDecimal(it.str("amount")!!).toInt() }
        .sorted()

    /** Anna teilt „Haushalt“ mit Dora; beide haben darin gebucht. */
    private suspend fun shared(): Pair<String, Device> {
        phone.repo.ensureDefaultHousehold()
        val area = phone.repo.saveHousehold(null, "Haushalt", "house.fill", "#34C759", BigDecimal.ZERO)
        book(phone, area, "Strom")
        syncCleanly()
        server.members.getValue(area) += "dora"
        val dora = Device(server, "dora")
        dora.sync()
        book(dora, area, "Doras Einkauf")
        dora.sync()
        syncCleanly()
        return area to dora
    }

    @Test fun deletionsAndEditsFromTheCopyLeaveASharedAreaAlone() = runTest {
        val (area, dora) = shared()
        switchTo("ben")
        phone.repo.deleteTransaction(booking("Doras Einkauf").id)
        val strom = booking("Strom")
        phone.repo.saveTransaction(strom, strom.householdId, null, "Strom", BigDecimal("9.00"), day, "", strom.type)
        book(phone, strom.householdId, "Neu in der Kopie")
        syncCleanly()
        book(dora, area, "Doras Brot")
        dora.sync()

        switchTo("anna")

        assertEquals(listOf("Doras Brot 2", "Doras Einkauf 2", "Neu in der Kopie 2", "Strom 2"), onServer(area))
        assertEquals(onServer(area).size, phone.repo.snapshot().transactions.size)
        // Kein zweiter „Haushalt“ im Konto.
        assertEquals(2, server.members.filterValues { "anna" in it }.size)
    }

    @Test fun aReceiptAttachedInTheCopyStaysOutOfTheSharedArea() = runTest {
        val (area, _) = shared()
        switchTo("ben")
        val theirs = phone.store.all(Table.TRANSACTIONS).single { it.str("title") == "Doras Einkauf" }
        val path = ReceiptPath.make(theirs.str("household_id")!!, theirs.id(), "beleg.jpg")
        phone.files[path] = byteArrayOf(1, 2, 3)
        phone.store.put(Table.TRANSACTIONS, theirs + ("receipt_path" to F.s(path)))
        syncCleanly()
        assertEquals(setOf(path), server.storage.keys)

        switchTo("anna")

        val rows = server.tables.getValue(Table.TRANSACTIONS).values.filter { it.str("household_id") == area }
        assertTrue(rows.all { it.str("receipt_path") == null })
        // Im Speicher liegt nur der Beleg der Kopie bei Ben, nichts unter dem geteilten Bereich.
        assertEquals(setOf(path), server.storage.keys)
        assertTrue(phone.store.all(Table.TRANSACTIONS, area).all { it.str("receipt_path") == null })
    }

    @Test fun movingAnEntryOutOfTheCopyDoesNotTakeItFromTheSharedArea() = runTest {
        val (area, _) = shared()
        switchTo("ben")
        val personal = phone.repo.snapshot().households.single { it.hasPersonalName }.id
        val theirs = booking("Doras Einkauf")
        phone.repo.saveTransaction(theirs, personal, null, theirs.title, theirs.amount, day, "", theirs.type)
        syncCleanly()

        switchTo("anna")

        assertEquals(listOf("Doras Einkauf 2", "Strom 2"), onServer(area))
    }

    @Test fun anUnsharedAreaStillTakesTheDeletionAlong() = runTest {
        phone.repo.ensureDefaultHousehold()
        val area = phone.repo.snapshot().households.single().id
        book(phone, area, "Brot")
        book(phone, area, "Milch")
        syncCleanly()
        switchTo("ben")
        phone.repo.deleteTransaction(booking("Milch").id)
        syncCleanly()
        switchTo("anna")

        assertEquals(listOf("Brot 2"), onServer(area))
    }

    /** Offline: Der erste Abgleich nach der Rückkehr kommt nicht durch. */
    private fun offline(user: String) = object : SyncBackend by server.backend(user) {
        override suspend fun householdIds(): List<String> = throw IOException("offline")
    }

    /** Die Verbindung reißt mitten im Abgleich ab. */
    private fun breaking(user: String) = object : SyncBackend by server.backend(user) {
        override suspend fun sequence(household: String): Long = throw IOException("offline")
    }

    private suspend fun abortedReturn(failing: (String) -> SyncBackend) {
        val ben = Device(server, "ben")
        ben.repo.ensureDefaultHousehold()
        val bens = ben.repo.snapshot().households.single().id
        book(ben, bens, "Kino")
        ben.sync()
        phone.repo.ensureDefaultHousehold()
        val annas = phone.repo.snapshot().households.single().id
        book(phone, annas, "Brot")
        syncCleanly()
        switchTo("ben")
        takeOver("anna")
        runCatching { sync(failing("anna")) }

        // Wie `prepareStoreFor`: Die App muss wieder fragen und darf nichts still leeren.
        val local = phone.store.all(Table.HOUSEHOLDS).map { it.id() }.toSet()
        val decision = AccountSwitch.decide(
            owner, "ben", AccountSwitch.unsentRows(phone.store, load(owner)),
            hasLocalData = AccountSwitch.hasLocalData(phone.store), knowsAccount = true,
            foreignAreas = AccountSwitch.foreignAreas(local, load(owner).households.keys, load("ben").households.keys).isNotEmpty(),
        )
        assertEquals(AccountSwitch.Verdict.ASK, decision.verdict)

        switchTo("ben")
        assertEquals(listOf("Brot 2", "Kino 2"), onServer(bens))
        switchTo("anna")
        assertEquals(listOf("Brot 2", "Kino 2"), onServer(annas))
        assertEquals(1, server.members.filterValues { "anna" in it }.size)
        assertEquals(1, server.members.filterValues { "ben" in it }.size)
    }

    @Test fun anOfflineReturnCanBeTakenBack() = runTest { abortedReturn(::offline) }

    @Test fun aBrokenConnectionDuringTheReturnCanBeTakenBack() = runTest { abortedReturn(::breaking) }
}
