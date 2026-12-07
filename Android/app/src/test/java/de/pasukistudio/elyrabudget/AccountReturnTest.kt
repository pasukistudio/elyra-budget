package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.data.str
import de.pasukistudio.elyrabudget.sync.AccountTakeover
import de.pasukistudio.elyrabudget.sync.SyncEngine
import de.pasukistudio.elyrabudget.sync.SyncState
import de.pasukistudio.elyrabudget.sync.mergeLocalPersonalIntoAccount
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.LocalDate

/** „Daten übernehmen“ hin und zurück: nichts doppelt, nichts verloren. */
class AccountReturnTest {
    private val server = FakeServer()
    private val phone = Device(server, "anna")
    private val states = mutableMapOf<String, String>()
    private var owner = "anna"

    private fun book(title: String, device: Device = phone) {
        val household = device.repo.snapshot().households.first().id
        device.repo.saveTransaction(null, household, null, title, BigDecimal("2.00"), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE)
    }

    private fun load(user: String): SyncState = states[user]?.let { Json.decodeFromString<SyncState>(it) } ?: SyncState()

    private suspend fun sync() {
        val engine = SyncEngine(phone.store, server.backend(owner), phone.settings, phone.receiptFiles, load(owner)) {
            states[owner] = Json.encodeToString(SyncState.serializer(), it)
        }
        val report = engine.sync()
        assertTrue(report.problems.toString(), report.problems.isEmpty())
        states[owner] = Json.encodeToString(SyncState.serializer(), engine.currentState)
    }

    /** Derselbe Ablauf wie `keepDataForSwitch`. */
    private suspend fun switchTo(user: String) {
        val areas = server.backend(user).householdIds().toSet()
        val local = { phone.store.all(Table.HOUSEHOLDS).map { it.id() } }
        val plan = AccountTakeover.plan(local(), load(owner).households.keys, areas)
        AccountTakeover.copy(phone.store, phone.receiptFiles, user, plan, AccountTakeover.originals(load(user), states.keys + owner + user, areas))
        if (user in states) states[user] = Json.encodeToString(SyncState.serializer(), AccountTakeover.forgetting(load(user), local().toSet()))
        mergeLocalPersonalIntoAccount(phone.repo, server.backend(user), phone.receiptFiles)
        owner = user
        sync()
    }

    /** Was das Konto auf dem Server hat, Gelöschtes nicht. */
    private fun titles(user: String, table: Table = Table.TRANSACTIONS): List<String> {
        val areas = server.members.filterValues { user in it }.keys
        return server.tables.getValue(table).values
            .filter { it.str(table.householdColumn) in areas && it.str("deleted_at") == null }
            .map { it.str(if (table == Table.TRANSACTIONS) "title" else "name")!! }
            .sorted()
    }

    private suspend fun start() {
        phone.repo.ensureDefaultHousehold()
        phone.repo.saveBudget(null, phone.repo.snapshot().households.first().id, "Essen", "cart.fill", "#FF9500", BigDecimal("200"), true)
        book("Brot")
        sync()
    }

    private fun check(user: String, vararg bookings: String) {
        assertEquals(listOf("Persönlich"), titles(user, Table.HOUSEHOLDS))
        assertEquals(listOf("Essen"), titles(user, Table.BUDGETS))
        assertEquals(bookings.sorted(), titles(user))
        assertEquals(bookings.sorted(), phone.repo.snapshot().transactions.map { it.title }.sorted())
    }

    @Test fun backAndForthKeepsEveryEntryOnce() = runTest {
        start()
        switchTo("ben")
        check("ben", "Brot")
        book("Tee")
        sync()
        switchTo("anna")
        check("anna", "Brot", "Tee")
        book("Saft")
        sync()
        switchTo("ben")
        check("ben", "Brot", "Saft", "Tee")
        switchTo("anna")
        check("anna", "Brot", "Saft", "Tee")
    }

    @Test fun alsoWhenTheOtherAccountHasItsOwnPersonalArea() = runTest {
        val other = Device(server, "ben")
        other.repo.ensureDefaultHousehold()
        book("Kino", other)
        other.sync()

        start()
        switchTo("ben")
        assertEquals(listOf("Brot", "Kino"), titles("ben"))
        switchTo("anna")
        // Kino liegt auf dem Gerät und kommt mit zu Anna, Brot und Essen bleiben einfach.
        check("anna", "Brot", "Kino")
        switchTo("ben")
        check("ben", "Brot", "Kino")
    }

    @Test fun alsoOverAThirdAccount() = runTest {
        start()
        switchTo("ben")
        switchTo("carl")
        switchTo("anna")
        check("anna", "Brot")
    }
}
