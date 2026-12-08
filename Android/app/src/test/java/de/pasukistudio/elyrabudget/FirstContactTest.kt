package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.sync.mergeLocalPersonalIntoAccount
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.LocalDate

class FirstContactTest {
    private suspend fun accountWithPersonal(server: FakeServer): Device {
        val other = Device(server, "anna")
        other.repo.ensureDefaultHousehold()
        other.repo.saveTransaction(
            null, other.repo.snapshot().households.single().id, null, "Brot", BigDecimal("3.50"),
            LocalDate.of(2026, 12, 1), "", de.pasukistudio.elyrabudget.data.TransactionType.EXPENSE,
        )
        other.sync()
        return other
    }

    @Test
    fun localPersonalWithContentMovesIntoTheAccountsPersonal() = runTest {
        val server = FakeServer()
        val other = accountWithPersonal(server)
        val serverId = other.repo.snapshot().households.single().id

        val phone = Device(server, "anna")
        phone.repo.ensureDefaultHousehold()
        val localId = phone.repo.snapshot().households.single().id
        phone.repo.saveBudget(null, localId, "Essen", "cart.fill", "#FF9500", BigDecimal("200"), true)

        assertTrue(mergeLocalPersonalIntoAccount(phone.repo, server.backend("anna")))
        phone.sync()

        val snapshot = phone.repo.snapshot()
        assertEquals(listOf(serverId), snapshot.households.map { it.id })
        assertEquals(listOf("Essen"), snapshot.budgets.map { it.name })
        assertEquals(serverId, snapshot.budgets.single().householdId)
        assertEquals(listOf("Brot"), snapshot.transactions.map { it.title })
        assertEquals(1, server.tables.getValue(Table.HOUSEHOLDS).size)
    }

    @Test
    fun backupFromAnotherAccountJoinsPersonalInsteadOfDoublingIt() = runTest {
        val server = FakeServer()
        val phone = Device(server, "anna")
        phone.repo.ensureDefaultHousehold()
        val serverId = phone.repo.snapshot().households.single().id
        phone.repo.saveTransaction(null, serverId, null, "Brot", BigDecimal("3.50"), LocalDate.of(2026, 12, 1), "", de.pasukistudio.elyrabudget.data.TransactionType.EXPENSE)
        phone.sync()

        // „Backup importieren“ aus einem anderen Konto: eigenes „Persönlich“ mit anderer Kennung.
        phone.store.clearAll()
        phone.repo.ensureDefaultHousehold()
        val backupId = phone.repo.snapshot().households.single().id
        phone.repo.saveTransaction(null, backupId, null, "Kaffee", BigDecimal("2"), LocalDate.of(2026, 12, 2), "", de.pasukistudio.elyrabudget.data.TransactionType.EXPENSE)

        phone.state = de.pasukistudio.elyrabudget.sync.AccountTakeover.forgetting(phone.state, phone.store.all(Table.HOUSEHOLDS).map { it.id() }.toSet())
        assertTrue(mergeLocalPersonalIntoAccount(phone.repo, server.backend("anna"), phone.receiptFiles))
        phone.sync()

        assertEquals(listOf(serverId), phone.repo.snapshot().households.map { it.id })
        assertEquals(setOf("Brot", "Kaffee"), phone.repo.snapshot().transactions.map { it.title }.toSet())
        assertEquals(1, server.tables.getValue(Table.HOUSEHOLDS).size)
    }

    @Test
    fun nothingHappensWithoutAnAccountPersonal() = runTest {
        val server = FakeServer()
        val phone = Device(server, "anna")
        phone.repo.ensureDefaultHousehold()
        assertFalse(mergeLocalPersonalIntoAccount(phone.repo, server.backend("anna")))
        assertEquals(1, phone.repo.snapshot().households.size)
    }

    @Test
    fun ambiguousAccountKeepsEverything() = runTest {
        val server = FakeServer()
        accountWithPersonal(server)
        val second = Device(server, "anna")
        second.repo.saveHousehold(null, "Persönlich", "person.fill", "#1D5C43", BigDecimal.ZERO)
        second.sync()

        val phone = Device(server, "anna")
        phone.repo.ensureDefaultHousehold()
        assertFalse(mergeLocalPersonalIntoAccount(phone.repo, server.backend("anna")))
        assertEquals(1, phone.repo.snapshot().households.size)
    }

    @Test
    fun receiptsAndMonthlyBudgetsMoveWithThePersonalArea() = runTest {
        val server = FakeServer()
        val other = accountWithPersonal(server)
        val serverId = other.repo.snapshot().households.single().id

        val phone = Device(server, "anna")
        phone.repo.ensureDefaultHousehold()
        val localId = phone.repo.snapshot().households.single().id
        val txId = "33333333-3333-3333-3333-333333333333"
        val old = de.pasukistudio.elyrabudget.sync.ReceiptPath.make(localId, txId, "a.jpg")
        phone.files[old] = byteArrayOf(7, 7)
        phone.repo.saveTransaction(null, localId, null, "Kasse", BigDecimal("5"), java.time.LocalDate.of(2026, 12, 1), "", de.pasukistudio.elyrabudget.data.TransactionType.EXPENSE, old, txId)
        phone.repo.setMonthlyBudget(localId, java.time.YearMonth.of(2026, 12), BigDecimal("1234"))

        assertTrue(mergeLocalPersonalIntoAccount(phone.repo, server.backend("anna"), phone.receiptFiles))

        val moved = phone.repo.snapshot().transactions.single { it.title == "Kasse" }
        assertEquals(de.pasukistudio.elyrabudget.sync.ReceiptPath.make(serverId, txId, "a.jpg"), moved.receiptPath)
        org.junit.Assert.assertArrayEquals(byteArrayOf(7, 7), phone.files[moved.receiptPath!!])
        val allocation = phone.store.all(Table.ALLOCATIONS).single()
        assertEquals(
            de.pasukistudio.elyrabudget.data.DeterministicId.allocation(serverId, java.time.LocalDate.of(2026, 12, 1)),
            allocation["id"].toString().trim('"'),
        )
    }

    @Test
    fun aMissingReceiptFileKeepsBothAreas() = runTest {
        val server = FakeServer()
        accountWithPersonal(server)
        val phone = Device(server, "anna")
        phone.repo.ensureDefaultHousehold()
        val localId = phone.repo.snapshot().households.single().id
        val txId = "33333333-3333-3333-3333-333333333333"
        val old = de.pasukistudio.elyrabudget.sync.ReceiptPath.make(localId, txId, "a.jpg")
        phone.repo.saveTransaction(null, localId, null, "Kasse", BigDecimal("5"), java.time.LocalDate.of(2026, 12, 1), "", de.pasukistudio.elyrabudget.data.TransactionType.EXPENSE, old, txId)
        assertFalse(mergeLocalPersonalIntoAccount(phone.repo, server.backend("anna"), phone.receiptFiles))
    }

    @Test
    fun untouchedPersonalJoinsTheAccountsOne() = runTest {
        val server = FakeServer()
        val serverId = accountWithPersonal(server).repo.snapshot().households.single().id
        val phone = Device(server, "anna")
        phone.repo.ensureDefaultHousehold()

        assertTrue(mergeLocalPersonalIntoAccount(phone.repo, server.backend("anna")))
        phone.sync()

        assertEquals(listOf(serverId), phone.repo.snapshot().households.map { it.id })
        assertEquals(1, server.tables.getValue(Table.HOUSEHOLDS).size)
    }

    @Test
    fun untouchedPersonalStaysWhenTheAccountHasNone() = runTest {
        val server = FakeServer()
        val other = Device(server, "anna")
        other.repo.saveHousehold(null, "Haushalt", "house.fill", "#1D5C43", BigDecimal.ZERO)
        other.sync()
        val phone = Device(server, "anna")
        phone.repo.ensureDefaultHousehold()

        assertFalse(mergeLocalPersonalIntoAccount(phone.repo, server.backend("anna")))
        phone.sync()

        assertEquals(setOf("Haushalt", "Persönlich"), phone.repo.snapshot().households.map { it.name }.toSet())
    }
}
