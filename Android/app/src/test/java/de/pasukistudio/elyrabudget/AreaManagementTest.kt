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

class AreaDeletionOrderTest {
    private fun run(
        notedSupported: Boolean, allowed: Boolean = true, filesFail: Boolean = false, log: MutableList<String>,
    ) = kotlinx.coroutines.runBlocking {
        de.pasukistudio.elyrabudget.sync.AreaDeletionOrder.run(
            deleteNoted = { log += "noted"; notedSupported },
            mayDelete = { log += "may"; allowed },
            deleteFiles = { log += "files"; if (filesFail) throw java.io.IOException("offline") },
            deleteArea = { log += "area" },
            finish = { log += "finish" },
        )
    }

    @org.junit.Test
    fun theAreaGoesFirstWhenTheServerNotesTheFiles() {
        val log = mutableListOf<String>()
        run(notedSupported = true, log = log)
        org.junit.Assert.assertEquals(listOf("noted", "files", "finish"), log)
    }

    @org.junit.Test
    fun aFailingFileDeletionLeavesTheAreaDeleted() {
        val log = mutableListOf<String>()
        run(notedSupported = true, filesFail = true, log = log)
        org.junit.Assert.assertEquals(listOf("noted", "files"), log)
    }

    @org.junit.Test
    fun anOlderServerRemovesTheFilesBeforeTheArea() {
        val log = mutableListOf<String>()
        run(notedSupported = false, log = log)
        org.junit.Assert.assertEquals(listOf("noted", "may", "files", "area"), log)
    }

    @org.junit.Test
    fun anOlderServerAsksForPermissionFirst() {
        val log = mutableListOf<String>()
        try {
            run(notedSupported = false, allowed = false, log = log)
            org.junit.Assert.fail()
        } catch (_: de.pasukistudio.elyrabudget.sync.AreaOwnershipError) {
        }
        org.junit.Assert.assertEquals(listOf("noted", "may"), log)
    }
}
