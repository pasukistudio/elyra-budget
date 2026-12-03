package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Table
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
}
