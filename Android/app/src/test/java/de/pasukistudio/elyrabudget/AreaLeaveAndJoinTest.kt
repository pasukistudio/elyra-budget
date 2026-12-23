package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Installment
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Row
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.sync.AccountSwitch
import de.pasukistudio.elyrabudget.sync.HttpFailure
import de.pasukistudio.elyrabudget.sync.SharingStatus
import de.pasukistudio.elyrabudget.sync.SyncBackend
import de.pasukistudio.elyrabudget.sync.SyncException
import de.pasukistudio.elyrabudget.sync.SyncReport
import de.pasukistudio.elyrabudget.sync.joinArea
import de.pasukistudio.elyrabudget.sync.leaveArea
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.Mutex
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId

/** Verlassen eines geteilten Bereichs (#496) und erneutes Einlösen eines Codes (#497). */
class AreaLeaveAndJoinTest {
    private val server = FakeServer()
    private val anna = Device(server, "anna")
    private val ben = Device(server, "ben")
    private val lock = Mutex()
    private var left = false

    private fun Device.titles() = repo.snapshot().transactions.map { it.title }.sorted()
    private fun Device.add(title: String) =
        repo.saveTransaction(null, area, null, title, BigDecimal("3.50"), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE)
    private fun Device.remove(title: String) =
        repo.deleteTransaction(repo.snapshot().transactions.first { it.title == title }.id)

    private lateinit var area: String

    /** Anna teilt einen Bereich mit Ben, beide sind auf demselben Stand. */
    private fun shared(vararg titles: String) = runBlocking {
        anna.repo.ensureDefaultHousehold()
        area = anna.repo.snapshot().households.first().id
        titles.forEach { anna.add(it) }
        anna.sync()
        server.members.getValue(area) += "ben"
        ben.sync()
    }

    /** Wie `AreaActions.leave`, mit dem Gerät von Ben. */
    private fun leave(
        backend: SyncBackend = server.backend("ben"),
        sync: suspend () -> SyncReport? = { ben.sync(backend) },
        paused: Boolean = false,
    ): Throwable? = runCatching {
        runBlocking {
            leaveArea(
                area, lock, sync = sync,
                unsent = { AccountSwitch.unsentIn(ben.store, ben.state.households[area], area) },
                paused = { paused },
                remove = { left = true },
            )
        }
    }.exceptionOrNull()

    private fun failingUploads(error: () -> Exception = { java.io.IOException("offline") }): SyncBackend {
        val real = server.backend("ben")
        return object : SyncBackend by real {
            override suspend fun upsert(rows: List<Row>, table: Table) = throw error()
        }
    }

    private fun assertAborted(
        error: Throwable?,
        message: String = "Deine Änderungen konnten noch nicht gesendet werden. Prüfe die Internetverbindung und versuche es " +
            "noch einmal. Der Bereich bleibt, wie er ist.",
    ) {
        assertTrue("Verlassen lief durch", error is SyncException)
        assertEquals(message, error!!.message)
        assertTrue("Bereich wurde verlassen", !left)
    }

    @Test
    fun leavingAbortsWhenTheUploadOfTheAreaFails() {
        shared()
        ben.add("Offline")
        assertAborted(leave(failingUploads()))
        assertEquals(listOf("Offline"), ben.titles())
    }

    @Test
    fun leavingAbortsWhenTheWholeSyncFails() {
        shared()
        assertAborted(leave(sync = { null }))
    }

    /** Mit Internet hat das nichts zu tun: Die Löschungen warten auf eine Antwort. */
    @Test
    fun leavingAbortsWhileDeletionsAreHeldBack() {
        shared(*Array(30) { "Eintrag $it" })
        ben.repo.snapshot().transactions.forEach { ben.repo.deleteTransaction(it.id) }
        assertAborted(
            leave(),
            "In diesem Bereich sind noch Löschungen angehalten. Wähle zuerst „Auch im Konto löschen“ oder " +
                "„Aus dem Konto wiederherstellen“. Der Bereich bleibt, wie er ist.",
        )
    }

    /** Das Holen merkt sich den Termin einer anderswo gelöschten Rate; das geht mit einem weiteren Abgleich hinaus. */
    @Test
    fun leavingSendsWhatTheLastDownloadLeftToSend() {
        shared()
        val today = LocalDate.now(ZoneId.of("Europe/Berlin"))
        anna.repo.saveFixedCost(
            null, area, null, "Sofa", BigDecimal("100"), Frequency.MONTHLY, Schedule.FIXED_DAY, today, true, "",
            installment = Installment(BigDecimal("1000"), BigDecimal.ZERO, 0),
        )
        anna.repo.processAutomaticBookings()
        runBlocking {
            anna.sync()
            ben.sync()
            server.backend("anna").markDeleted(listOf(anna.repo.snapshot().transactions.single().id), Table.TRANSACTIONS)
        }

        assertEquals(null, leave())
        assertTrue(left)
        assertEquals(today.toString(), (server.tables.getValue(Table.INSTALLMENT_PLANS).values.single()["skipped_occurrences"] as JsonPrimitive).content)
    }

    /** Bleibt trotz eines weiteren Abgleichs etwas offen, ist nach dem zweiten Schluss. */
    @Test
    fun leavingSyncsOnlyOnceMore() {
        shared()
        var syncs = 0
        assertAborted(leave(sync = { ben.sync().also { ben.add("Neu ${++syncs}") } }))
        assertEquals(2, syncs)
    }

    /** Was nach dem Senden noch gelöscht wurde, zählt auch. */
    @Test
    fun leavingAbortsWithAnUnsentDeletion() {
        shared(*Array(3) { "Eintrag $it" })
        var syncs = 0
        assertAborted(leave(sync = { ben.sync().also { ben.remove("Eintrag ${syncs++}") } }))
    }

    @Test
    fun leavingWorksWhenEverythingIsSent() {
        shared("Einkauf")
        ben.add("Kaffee")
        assertEquals(null, leave())
        assertTrue(left)
        runBlocking { anna.sync() }
        assertEquals(listOf("Einkauf", "Kaffee"), anna.titles())
    }

    @Test
    fun leavingStaysPossibleWhileSharingIsPaused() {
        shared()
        ben.add("Zu spät")
        val refused = failingUploads { HttpFailure(403, "42501", "row-level security") }
        val paused = object : SyncBackend by refused {
            override suspend fun sharingStatus(household: String) = SharingStatus(SharingStatus.State.PAUSED, canSync = false)
        }
        assertEquals(null, leave(paused))
        assertTrue(left)
    }

    /** Pausiert das Teilen, bleibt Verlassen erlaubt, auch wenn der Abgleich selbst die Pause nicht meldet. */
    @Test
    fun aKnownPauseAllowsLeavingAfterAFailedSync() {
        shared()
        assertEquals(null, leave(sync = { null }, paused = true))
        assertTrue(left)
    }

    // MARK: - #497

    private fun join(memberships: List<String> = server.members.filterValues { "ben" in it }.keys.toList()): Throwable? =
        runCatching {
            runBlocking {
                joinArea(
                    lock, ben.store, memberships = { memberships },
                    accept = { server.members.getValue(area) += "ben"; area },
                    load = { ben.state }, save = { ben.state = it },
                )
            }
        }.exceptionOrNull()

    @Test
    fun aCodeForAnAreaOneIsInKeepsUnsentChanges() {
        shared("Alt", "Weg")
        ben.add("Offline")
        ben.remove("Weg")

        val error = join()
        assertEquals("Du bist schon in diesem Bereich.", error?.message)
        runBlocking { ben.sync() }
        assertEquals(listOf("Alt", "Offline"), ben.titles())
        runBlocking { anna.sync() }
        assertEquals(listOf("Alt", "Offline"), anna.titles())
    }

    /** Gegenprobe: Wer ausgetreten war, bekommt den Bereich vollständig neu. */
    @Test
    fun rejoiningAfterLeavingFetchesTheAreaAgain() {
        shared("Alt")
        server.members.getValue(area) -= "ben"
        ben.store.clearAll()
        assertEquals(null, join())
        runBlocking { ben.sync() }
        assertEquals(listOf("Alt"), ben.titles())
    }
}
