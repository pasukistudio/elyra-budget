package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.ui.movedIds
import java.math.BigDecimal
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Test

class AreaManagementTest {
    @Test
    fun movingAnAreaChangesOnlyItsPlace() {
        val ids = listOf("a", "b", "c")
        assertEquals(listOf("b", "a", "c"), movedIds(ids, 1, -1))
        assertEquals(listOf("a", "c", "b"), movedIds(ids, 1, 1))
        assertEquals(ids, movedIds(ids, 0, -1))
        assertEquals(ids, movedIds(ids, 2, 1))
    }

    @Test
    fun reorderingIsKeptAndRestoredAreasComeLast() {
        val repo = Repository(MemoryStore()) { ZoneId.of("Europe/Berlin") }
        repo.ensureDefaultHousehold()
        val first = repo.snapshot().households.single().id
        val second = repo.saveHousehold(null, "Familie", "person.2.fill", "#1D5C43", BigDecimal.ZERO)
        val third = repo.saveHousehold(null, "Urlaub", "person.2.fill", "#1D5C43", BigDecimal.ZERO)
        repo.reorder(Table.HOUSEHOLDS, movedIds(listOf(first, second, third), 2, -2))
        assertEquals(listOf(third, first, second), repo.snapshot().households.sortedBy { it.sortOrder }.map { it.id })
        repo.archiveHousehold(second, true)
        val active = repo.snapshot().households.filter { !it.isArchived }.sortedBy { it.sortOrder }.map { it.id }
        repo.archiveHousehold(second, false)
        repo.reorder(Table.HOUSEHOLDS, active + second)
        assertEquals(second, repo.snapshot().households.maxByOrNull { it.sortOrder }!!.id)
    }

    @Test
    fun personalAreaCannotBeArchived() {
        val repo = Repository(MemoryStore()) { ZoneId.of("Europe/Berlin") }
        repo.ensureDefaultHousehold()
        val personal = repo.snapshot().households.single()
        repo.archiveHousehold(personal.id, true)
        assertEquals(false, repo.snapshot().households.single().isArchived)
    }
}
