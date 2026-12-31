package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.sync.HttpFailure
import de.pasukistudio.elyrabudget.sync.SharingNotice
import de.pasukistudio.elyrabudget.sync.SharingStatus
import de.pasukistudio.elyrabudget.sync.SharingStatus.State
import de.pasukistudio.elyrabudget.sync.SharingStatusStore
import de.pasukistudio.elyrabudget.sync.SharingText
import de.pasukistudio.elyrabudget.sync.SyncBackend
import de.pasukistudio.elyrabudget.sync.unlessProIsNeeded
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.Instant
import java.time.LocalDate

/** Wie der Teil „Teilen“ von `ElyraBudgetTests+ProPruefung` auf iOS. */
class SharingStatusTest {
    private class Memory : SharingStatusStore.Memory {
        override var paused = emptySet<String>()
        override var dismissed = emptyMap<String, String>()
    }

    private class Server {
        var account: String? = "anna"
        val area = "area-1"
        var status = SharingStatus(State.GRACE, daysLeft = 7)
        var requests = 0
        var fails = false
        var time: Instant = Instant.ofEpochSecond(1_800_000_000)
        val memory = Memory()

        fun store() = SharingStatusStore(
            account = { account }, sharedHouseholds = { setOf(area) },
            status = {
                requests++
                if (fails) throw java.io.IOException("offline")
                status
            },
            memory = memory, now = { time },
        )
    }

    private fun row(text: String) = Json.parseToJsonElement(text).jsonObject

    @Test
    fun readsTheAnswerOfTheServer() {
        val status = SharingStatus.of(
            row(
                """{"state":"grace","shared":true,"enforced":true,"can_sync":true,"open_until":"2026-12-29T10:00:00+00:00",
                "days_left":7,"pro_until":"-infinity","my_pro_until":"infinity"}""",
            ),
        )!!
        assertEquals(State.GRACE, status.state)
        assertEquals(Instant.parse("2026-12-29T10:00:00Z"), status.openUntil)
        assertEquals(7, status.daysLeft)
        assertEquals(Instant.MIN, status.proUntil)
        assertFalse(status.refusesInvitations())
        assertNull(SharingStatus.of(row("""{"state":"other","shared":true,"enforced":true,"can_sync":true}""")))
        assertNull(SharingStatus.of(row("""{"state":"active","enforced":true,"can_sync":true}""")))
        val bare = SharingStatus.of(row("""{"state":"active","shared":true,"enforced":true,"can_sync":true,"days_left":null,"pro_until":null}"""))!!
        assertNull(bare.daysLeft)
        assertNull(bare.proUntil)
        assertTrue(bare.refusesInvitations())
    }

    @Test
    fun nothingIsShownWhileTheServerDoesNotEnforce() {
        for (state in State.entries) {
            val status = SharingStatus(state, enforced = false, daysLeft = 3)
            assertNull(SharingNotice.of(status, wasPaused = true))
            assertFalse(status.refusesInvitations())
        }
        assertNull(SharingNotice.of(SharingStatus(State.PAUSED, shared = false), wasPaused = false))
        assertNull(SharingNotice.of(SharingStatus(State.ACTIVE), wasPaused = false))
        assertEquals(SharingNotice.Paused(false), SharingNotice.of(SharingStatus(State.PAUSED, canSync = false), wasPaused = false))
        assertEquals(SharingNotice.Resumed, SharingNotice.of(SharingStatus(State.ACTIVE), wasPaused = true))
    }

    @Test
    fun theTextsSayHowLongItGoesOn() {
        assertEquals("Pro ist abgelaufen, das Teilen pausiert in 5 Tagen.", SharingNotice.Grace(5, true).text)
        assertEquals("Niemand im Bereich hat Pro, das Teilen pausiert spätestens morgen.", SharingNotice.Grace(1, false).text)
        assertEquals("Teilen pausiert. Deine Daten sind sicher.", SharingNotice.Paused(true).text)
        assertNotEquals(SharingNotice.Paused(true).detail, SharingNotice.Paused(false).detail)
        assertNull(SharingNotice.Resumed.detail)
        assertFalse(SharingNotice.Resumed.offersPro)
    }

    @Test
    fun graceIsToldAtTheStartAndOnceMore() = runTest {
        val server = Server()
        val store = server.store()
        store.refresh()
        assertEquals(SharingNotice.Grace(7, false), store.known.value.overviewNotice(server.area))
        store.dismiss(server.area)
        assertNull(store.known.value.overviewNotice(server.area))
        // Beim Bereich steht es weiter.
        assertNotNull(store.known.value.notice(server.area))

        server.status = server.status.copy(daysLeft = 3)
        store.refresh(force = true)
        assertNull(store.known.value.overviewNotice(server.area))
        server.status = server.status.copy(daysLeft = 2)
        store.refresh(force = true)
        assertEquals(SharingNotice.Grace(2, false), store.known.value.overviewNotice(server.area))
        store.dismiss(server.area)
        assertNull(server.store().also { it.refresh() }.known.value.overviewNotice(server.area))
    }

    @Test
    fun goingOnAgainIsToldOnceAndSurvivesARestart() = runTest {
        val server = Server()
        server.status = SharingStatus(State.PAUSED, canSync = false)
        val first = server.store()
        first.refresh()
        assertEquals(SharingNotice.Paused(false), first.known.value.notice(server.area))
        assertNull(first.known.value.overviewNotice(server.area))

        server.status = SharingStatus(State.ACTIVE)
        val later = server.store()
        later.refresh()
        assertEquals(SharingNotice.Resumed, later.known.value.overviewNotice(server.area))
        later.dismiss(server.area)
        assertNull(later.known.value.notice(server.area))
        assertEquals(emptySet<String>(), server.memory.paused)
    }

    @Test
    fun switchingTheCheckOffDoesNotSayThatSharingGoesOn() = runTest {
        val server = Server()
        server.status = SharingStatus(State.PAUSED, canSync = false)
        val store = server.store()
        store.refresh()
        server.status = SharingStatus(State.ACTIVE, enforced = false)
        store.refresh(force = true)
        server.status = SharingStatus(State.ACTIVE)
        store.refresh(force = true)
        assertNull(store.known.value.notice(server.area))
    }

    @Test
    fun theStatusIsAskedOnlyNowAndThen() = runTest {
        val server = Server()
        server.status = SharingStatus(State.ACTIVE, enforced = false)
        val store = server.store()
        store.refresh()
        store.refresh()
        assertEquals(1, server.requests)
        server.time = server.time.plusSeconds(3_601)
        store.refresh()
        assertEquals(2, server.requests)
        // Ein Abgleich, der wieder in einen pausierten Bereich kam, fragt sofort.
        store.note(mapOf(server.area to SharingStatus(State.PAUSED, canSync = false)))
        store.refresh()
        assertEquals(2, server.requests)
        store.note(emptyMap())
        store.refresh()
        assertEquals(3, server.requests)
    }

    @Test
    fun aFailureKeepsWhatWasKnownAndSigningOutClearsIt() = runTest {
        val server = Server()
        val store = server.store()
        store.refresh()
        server.fails = true
        store.refresh(force = true)
        assertNotNull(store.known.value.notice(server.area))
        server.account = null
        store.refresh()
        assertNull(store.known.value.notice(server.area))
    }

    @Test
    fun leavingWarnsOnlyInAPause() {
        val plain = SharingText.leaving("Reise", null)
        assertEquals(plain, SharingText.leaving("Reise", SharingStatus(State.PAUSED)))
        assertEquals(plain, SharingText.leaving("Reise", SharingStatus(State.PAUSED, enforced = false, canSync = false)))
        assertNotEquals(plain, SharingText.leaving("Reise", SharingStatus(State.PAUSED, canSync = false)))
    }

    @Test
    fun aRefusalForMissingProIsNoError() = runTest {
        val refused = HttpFailure(403, "42501", "new row violates row-level security policy")
        assertNull(unlessProIsNeeded(create = { throw refused }, status = { SharingStatus(State.ACTIVE) }))
        assertEquals("CODE", unlessProIsNeeded(create = { "CODE" }, status = { null }))
        for (status in listOf(null, SharingStatus(State.ACTIVE, enforced = false), SharingStatus(State.ACTIVE, myProUntil = Instant.MAX))) {
            assertEquals(refused, runCatching { unlessProIsNeeded(create = { throw refused }, status = { status }) }.exceptionOrNull())
        }
        val other = HttpFailure(500, null, "kaputt")
        assertEquals(other, runCatching { unlessProIsNeeded(create = { throw other }, status = { SharingStatus(State.ACTIVE) }) }.exceptionOrNull())
    }

    /** Ein Server, der Buchungen wegen seiner Zugriffsregeln ablehnt und dazu [status] meldet. */
    private fun refusing(backend: SyncBackend, status: SharingStatus?) = object : SyncBackend by backend {
        override suspend fun upsert(rows: List<de.pasukistudio.elyrabudget.data.Row>, table: Table) {
            if (table == Table.TRANSACTIONS) throw HttpFailure(403, "42501", "row-level security")
            backend.upsert(rows, table)
        }

        override suspend fun sharingStatus(household: String) = status
    }

    @Test
    fun aPausedAreaIsNoProblemAndCatchesUpLater() = runTest {
        val server = FakeServer()
        val phone = Device(server, "anna")
        phone.repo.ensureDefaultHousehold()
        phone.sync()
        val area = phone.repo.snapshot().households.first().id
        phone.repo.saveTransaction(null, area, null, "Brot", BigDecimal("3.50"), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE)

        val paused = SharingStatus(State.PAUSED, canSync = false)
        val report = phone.sync(refusing(server.backend("anna"), paused))
        assertEquals(mapOf(area to paused), report.pausedAreas.toMap())
        assertEquals(emptyList<String>(), report.problems)
        // Eine Ablehnung, obwohl das Konto abgleichen darf, bleibt ein Problem.
        val refused = phone.sync(refusing(server.backend("anna"), SharingStatus(State.ACTIVE)))
        assertEquals(1, refused.problems.size)
        assertTrue(refused.pausedAreas.isEmpty())

        phone.sync()
        assertEquals(1, server.tables.getValue(Table.TRANSACTIONS).size)
    }
}
