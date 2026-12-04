package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.sync.Invitation
import de.pasukistudio.elyrabudget.sync.InvitationNotUploaded
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/** Einladen erst, wenn der Bereich im Konto ist, wie `HouseholdInvitation.afterUpload` in der iOS-App. */
class InvitationAfterUploadTest {
    @Test
    fun noCodeWhileTheAreaIsNotInTheAccount() = runTest {
        val server = FakeServer()
        val device = Device(server, "anna")
        device.repo.ensureDefaultHousehold()
        val household = device.repo.snapshot().households.first().id
        val created = mutableListOf<String>()

        // Der Abgleich lädt den Bereich nicht hoch (läuft anderswo, angehalten, fehlgeschlagen).
        try {
            Invitation.afterUpload(household, sync = {}, households = { server.backend("anna").householdIds() }, create = { created += it; "CODE" })
            fail("erwartet: InvitationNotUploaded")
        } catch (expected: InvitationNotUploaded) {
            assertTrue(expected.message!!.contains("noch nicht in deinem Konto"))
        }
        assertTrue(created.isEmpty())

        val code = Invitation.afterUpload(household, sync = { device.sync() }, households = { server.backend("anna").householdIds() }, create = { created += it; "CODE" })
        assertEquals("CODE", code)
        assertEquals(listOf(household), created)
    }

    @Test
    fun comparesIdsIgnoringCase() = runTest {
        val code = Invitation.afterUpload("ABC", sync = {}, households = { listOf("abc") }, create = { "CODE" })
        assertEquals("CODE", code)
    }
}
