package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.hasCurrencyContent
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.sync.mergeLocalPersonalIntoAccount
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal

/** Funde aus dem Review von 1.6.5: persönlicher Bereich und Betragsinhalt (wie iOS). */
class Review165Test {
    private fun area(name: String) = Household(
        id = name.lowercase(), name = name, iconName = "", colorHex = "", sortOrder = 0, isArchived = false,
        standardMonthlyBudget = BigDecimal.ZERO, greenThreshold = 70, orangeThreshold = 100,
    )

    @Test
    fun personalByNameCountsOnlyWithoutPersonlich() {
        val real = area("Persönlich")
        val older = area("Personal")
        val both = listOf(real, older)
        assertTrue(real.isPersonal(both))
        assertFalse(older.isPersonal(both))
        // Auf einem englischen Gerät gibt es nur „Personal“.
        assertTrue(older.isPersonal(listOf(older)))
        assertTrue(Household.keepsName(real, both))
        assertFalse(Household.isNameTaken("Personal", older, both))
        assertTrue(Household.isNameTaken("Personal", null, both))
    }

    @Test
    fun aSharedAreaCalledPersonalIsNotAdopted() = runTest {
        val server = FakeServer()
        val owner = Device(server, "bob")
        owner.repo.saveHousehold(null, "Personal", "person.2.fill", "#1D5C43", BigDecimal.ZERO)
        owner.sync()
        val sharedId = owner.repo.snapshot().households.single().id
        server.members.getValue(sharedId).add("anna")

        val phone = Device(server, "anna")
        phone.repo.ensureDefaultHousehold()
        assertFalse(mergeLocalPersonalIntoAccount(phone.repo, server.backend("anna")))
        assertEquals(1, phone.repo.snapshot().households.size)
        assertTrue(phone.repo.snapshot().households.none { it.id == sharedId })
    }

    @Test
    fun budgetLimitsAndAllowancesCountAsContent() {
        val device = Device(FakeServer(), "anna")
        val id = device.repo.saveHousehold(null, "Haushalt", "person.2.fill", "#1D5C43", BigDecimal.ZERO)
        assertFalse(device.repo.hasCurrencyContent(id))
        device.repo.saveBudget(null, id, "Essen", "cart.fill", "#FF9500", BigDecimal("50"), true)
        assertTrue(device.repo.hasCurrencyContent(id))
        val other = device.repo.saveHousehold(null, "Reise", "person.2.fill", "#1D5C43", BigDecimal("100"))
        assertTrue(device.repo.hasCurrencyContent(other))
    }
}
