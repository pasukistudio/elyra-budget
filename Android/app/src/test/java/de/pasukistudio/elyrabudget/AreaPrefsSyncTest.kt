package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.bool
import de.pasukistudio.elyrabudget.data.int
import java.math.BigDecimal
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonNull
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Reihenfolge und Archiv sind die Wahl der Person (`user_area_prefs`), nicht des Bereichs. */
class AreaPrefsSyncTest {
    private fun Device.areas() = repo.snapshot().households

    private suspend fun shared(server: FakeServer): Triple<Device, Device, String> {
        val phone = Device(server, "anna")
        phone.repo.ensureDefaultHousehold()
        val area = phone.repo.saveHousehold(null, "Urlaub", "house", "#112233", BigDecimal.ZERO)
        phone.sync()
        val tablet = Device(server, "anna")
        tablet.sync()
        return Triple(phone, tablet, area)
    }

    @Test
    fun archivingFollowsThePersonToTheirOtherDevice() = runTest {
        val server = FakeServer()
        val (phone, tablet, area) = shared(server)
        phone.repo.archiveHousehold(area, true)
        phone.sync()
        tablet.sync()
        assertTrue(tablet.areas().single { it.id == area }.isArchived)
    }

    @Test
    fun theChoiceDoesNotTravelWithTheAreaRow() = runTest {
        val server = FakeServer()
        val (phone, _, area) = shared(server)
        phone.repo.archiveHousehold(area, true)
        phone.sync()
        // Die Bereichszeile auf dem Server kennt die Wahl nicht (oder hat sie nie verändert erhalten).
        val onServer = server.tables.getValue(Table.HOUSEHOLDS).getValue(area)
        assertTrue(onServer["is_archived"] == null || onServer["is_archived"] == JsonNull || onServer["is_archived"].toString() == "false")
        assertEquals(0, phone.sync().uploaded)
    }

    @Test
    fun anotherMemberKeepsTheirOwnArrangement() = runTest {
        val server = FakeServer()
        val (phone, _, area) = shared(server)
        server.members.getValue(area) += "ben"
        phone.repo.archiveHousehold(area, true)
        phone.sync()
        val ben = Device(server, "ben")
        ben.sync()
        assertFalse(ben.areas().single { it.id == area }.isArchived)
        assertNull(server.areaPrefs["ben"]?.get(area))
    }

    @Test
    fun valuesChosenBeforeTheFirstSyncAreUploaded() = runTest {
        val server = FakeServer()
        val phone = Device(server, "anna")
        phone.repo.ensureDefaultHousehold()
        val area = phone.repo.saveHousehold(null, "Urlaub", "house", "#112233", BigDecimal.ZERO)
        phone.repo.archiveHousehold(area, true)
        // Wie in iOS kennt der erste Abgleich den neuen Bereich noch nicht im Konto; der zweite lädt die Wahl hoch.
        phone.sync()
        phone.sync()
        assertEquals(true, server.areaPrefs.getValue("anna").getValue(area).bool("is_archived"))
    }

    @Test
    fun standardValuesDoNotReplaceTheChoiceOfAnotherDevice() = runTest {
        val server = FakeServer()
        val (phone, _, area) = shared(server)
        phone.repo.archiveHousehold(area, true)
        phone.sync()
        // Ein drittes Gerät beginnt mit den Standardwerten und übernimmt die Wahl aus dem Konto.
        val laptop = Device(server, "anna")
        laptop.sync()
        assertTrue(laptop.areas().single { it.id == area }.isArchived)
        assertEquals(1, server.areaPrefs.getValue("anna").size.coerceAtLeast(1))
        assertEquals(true, server.areaPrefs.getValue("anna").getValue(area).bool("is_archived"))
    }

    @Test
    fun aServerWithoutTheTableLeavesTheChoiceOnTheDevice() = runTest {
        val server = FakeServer()
        server.hasAreaPrefsTable = false
        val phone = Device(server, "anna")
        phone.repo.ensureDefaultHousehold()
        val area = phone.repo.saveHousehold(null, "Urlaub", "house", "#112233", BigDecimal.ZERO)
        phone.repo.archiveHousehold(area, true)
        val report = phone.sync()
        assertTrue(report.problems.isEmpty())
        assertTrue(phone.areas().single { it.id == area }.isArchived)
    }
}
