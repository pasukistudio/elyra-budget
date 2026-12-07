package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.BackupCodec
import de.pasukistudio.elyrabudget.data.BackupProfile
import de.pasukistudio.elyrabudget.data.F
import de.pasukistudio.elyrabudget.data.saveAreaOptions
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.str
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test
import java.math.BigDecimal

class CreationTimeTest {
    private val tables = listOf(Table.HOUSEHOLDS, Table.BUDGETS)

    private fun filled(repo: Repository) {
        repo.ensureDefaultHousehold()
        repo.saveBudget(null, repo.snapshot().households.single().id, "Essen", "cart.fill", "#FF9500", BigDecimal("200"), true)
    }

    private fun Device.creation(table: Table) = store.all(table).single().str("created_at")

    @Test
    fun newEntriesKeepTheirCreationTimeThroughEditsAndSync() = runTest {
        val server = FakeServer()
        val phone = Device(server, "anna")
        filled(phone.repo)
        val made = tables.map { phone.creation(it) }
        made.forEach(::assertNotNull)

        phone.sync()
        val budget = phone.repo.snapshot().budgets.single()
        phone.repo.saveBudget(budget, budget.householdId, "Lebensmittel", "cart.fill", "#FF9500", BigDecimal("250"), true)
        phone.sync()

        assertEquals(made, tables.map { phone.creation(it) })
        // Wie iOS: Die Anlagezeit dieser Einträge geht nicht ins Konto.
        tables.forEach { table -> assertNull(server.tables.getValue(table).values.single().str("created_at")) }
    }

    @Test
    fun backupCarriesTheCreationTimeThere_andBack() {
        val phone = Device(FakeServer(), "anna")
        filled(phone.repo)
        val household = phone.repo.snapshot().households.single().id
        phone.repo.saveAreaOptions(household, 70, 100, true) // legt die Rücklage an, also ein Sparziel
        val all = tables + Table.SAVINGS_GOALS
        val made = all.map { F.instant(phone.creation(it))!! }

        val data = BackupCodec.export(phone.store, { null }, BackupProfile("Anna"), java.time.ZoneOffset.UTC, java.time.Instant.parse("2030-01-01T00:00:00Z"))
        val restored = Device(FakeServer(), "anna")
        BackupCodec.apply(BackupCodec.parse(data, java.time.ZoneOffset.UTC), restored.store)

        val back = all.map { F.instant(restored.creation(it))!! }
        made.zip(back).forEach { (before, after) -> assertEquals(before.epochSecond, after.epochSecond) }
    }
}
