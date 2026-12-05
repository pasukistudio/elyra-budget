package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.sync.AccountSwitch
import de.pasukistudio.elyrabudget.sync.AccountSwitch.Verdict
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.LocalDate
import java.time.LocalDateTime

class AccountSwitchTest {
    private fun book(device: Device, title: String) {
        val household = device.repo.snapshot().households.first().id
        device.repo.saveTransaction(
            null, household, null, title, BigDecimal("3.50"),
            LocalDate.of(2026, 12, 1), "", de.pasukistudio.elyrabudget.data.TransactionType.EXPENSE,
        )
    }

    @Test
    fun otherAccountWithLocalDataAsksEvenWhenEverythingIsUploaded() {
        val decision = AccountSwitch.decide("anna", "ben", 0, hasLocalData = true, knowsAccount = false)
        assertEquals(Verdict.ASK, decision.verdict)
        assertTrue(decision.needsBackup)
    }

    @Test
    fun aKnownAccountWithItsOwnAreasDoesNotAsk() {
        assertEquals(Verdict.CLEAR, AccountSwitch.decide("anna", "ben", 0, hasLocalData = true, knowsAccount = true, foreignAreas = false).verdict)
        assertEquals(Verdict.ASK, AccountSwitch.decide("anna", "ben", 0, hasLocalData = true, knowsAccount = true, foreignAreas = true).verdict)
        assertEquals(Verdict.CLEAR, AccountSwitch.decide("anna", "ben", 0, hasLocalData = false, knowsAccount = false).verdict)
    }

    @Test
    fun sameAccountDoesNothing() {
        assertEquals(Verdict.NOT_A_SWITCH, AccountSwitch.decide("anna", "anna", 5).verdict)
    }

    @Test
    fun deviceWithoutOwnerIsNoSwitch() {
        assertEquals(Verdict.NOT_A_SWITCH, AccountSwitch.decide(null, "anna", 5).verdict)
    }

    @Test
    fun otherAccountWithoutUnsentDataClearsQuietly() {
        val decision = AccountSwitch.decide("anna", "ben", 0)
        assertEquals(Verdict.CLEAR, decision.verdict)
        assertFalse(decision.holdsSync)
        assertFalse(decision.needsBackup)
    }

    @Test
    fun otherAccountWithUnsentDataAsksAndBacksUp() {
        val decision = AccountSwitch.decide("anna", "ben", 3)
        assertEquals(Verdict.ASK, decision.verdict)
        assertTrue(decision.holdsSync)
        assertTrue(decision.needsBackup)
        assertEquals(3, decision.unsent)
    }

    @Test
    fun syncedDeviceHasNothingUnsent() = runTest {
        val phone = Device(FakeServer(), "anna")
        phone.repo.ensureDefaultHousehold()
        book(phone, "Brot")
        phone.sync()
        assertEquals(0, AccountSwitch.unsentRows(phone.store, phone.state))
    }

    @Test
    fun changeAfterTheLastSyncCounts() = runTest {
        val phone = Device(FakeServer(), "anna")
        phone.repo.ensureDefaultHousehold()
        book(phone, "Brot")
        phone.sync()
        book(phone, "Milch")
        assertEquals(1, AccountSwitch.unsentRows(phone.store, phone.state))
    }

    @Test
    fun areaTheOldAccountNeverSyncedCountsWithItsContent() = runTest {
        val phone = Device(FakeServer(), "anna")
        phone.repo.ensureDefaultHousehold()
        book(phone, "Brot")
        // Nie abgeglichen: Bereich und Buchung.
        assertEquals(2, AccountSwitch.unsentRows(phone.store, de.pasukistudio.elyrabudget.sync.SyncState()))
    }

    @Test
    fun untouchedDefaultAreaIsNoData() {
        val phone = Device(FakeServer(), "anna")
        phone.repo.ensureDefaultHousehold()
        assertEquals(0, AccountSwitch.unsentRows(phone.store, de.pasukistudio.elyrabudget.sync.SyncState()))
    }

    @Test
    fun oldAccountStillExistsAndNewOneIsAnotherUser() = runTest {
        // Anna hat Ungesendetes; Ben meldet sich an. Der Server von Anna behält ihren Stand.
        val server = FakeServer()
        val phone = Device(server, "anna")
        phone.repo.ensureDefaultHousehold()
        book(phone, "Brot")
        phone.sync()
        book(phone, "Milch")
        val unsent = AccountSwitch.unsentRows(phone.store, phone.state)
        val decision = AccountSwitch.decide("anna", "ben", unsent)
        assertEquals(Verdict.ASK, decision.verdict)
        // Der Abgleich hat auf die Antwort gewartet: Der Speicher ist unverändert.
        assertEquals(listOf("Brot", "Milch"), phone.repo.snapshot().transactions.map { it.title }.sorted())
    }

    @Test
    fun backupIsWrittenCompletelyAndNamedByTime() {
        val dir = java.nio.file.Files.createTempDirectory("sicherung").toFile().resolve("Sicherungen")
        val file = AccountSwitch.writeBackup(dir, LocalDateTime.of(2026, 12, 4, 9, 30, 5), "{}".toByteArray())
        assertEquals("ElyraBudget-vor-Zuruecksetzen-20261204-093005.json", file.name)
        assertEquals("{}", file.readText())
        assertEquals(listOf(file.name), dir.list()!!.toList())
    }

    @Test
    fun onlyTheNewestFiveBackupsStay() {
        val dir = java.nio.file.Files.createTempDirectory("sicherung").toFile().resolve("Sicherungen")
        repeat(7) { AccountSwitch.writeBackup(dir, LocalDateTime.of(2026, 12, 4, 9, 30, it), "{}".toByteArray()) }
        dir.resolve("andere-datei.txt").writeText("bleibt")
        AccountSwitch.writeBackup(dir, LocalDateTime.of(2026, 12, 4, 9, 31, 0), "{}".toByteArray())
        val names = dir.list()!!.sorted()
        assertEquals(6, names.size)
        assertTrue("andere-datei.txt" in names)
        assertTrue("Die älteste fällt weg", names.none { it.endsWith("093000.json") || it.endsWith("093001.json") || it.endsWith("093002.json") })
        assertTrue(names.any { it.endsWith("093100.json") })
    }

    @Test
    fun theFreshBackupSurvivesEvenWithAnEarlierName() {
        val dir = java.nio.file.Files.createTempDirectory("sicherung").toFile().resolve("Sicherungen")
        repeat(5) { AccountSwitch.writeBackup(dir, LocalDateTime.of(2026, 12, 4, 9, 30, it), "{}".toByteArray()) }
        // Uhr oder Zeitzone zurück: der neue Name sortiert vor allen alten.
        val fresh = AccountSwitch.writeBackup(dir, LocalDateTime.of(2026, 12, 3, 8, 0, 0), "{}".toByteArray())
        assertTrue("Die gerade geschriebene Sicherung bleibt", fresh.exists())
        assertEquals(5, dir.list()!!.size)
        // Änderungszeiten setzen: Dateisysteme stempeln oft nur sekundengenau, dann wäre der Vergleich zufällig.
        dir.listFiles()!!.forEach { it.setLastModified(1_000_000_000_000L) }
        fresh.setLastModified(1_000_000_060_000L)
        assertEquals(fresh, AccountSwitch.latestBackup(dir))
    }

    @Test
    fun latestBackupIsNullWithoutAny() {
        val dir = java.nio.file.Files.createTempDirectory("leer").toFile()
        assertEquals(null, AccountSwitch.latestBackup(dir))
    }

    @Test
    fun failingBackupThrows() {
        val blocker = java.nio.file.Files.createTempFile("datei", "").toFile()
        val result = runCatching { AccountSwitch.writeBackup(blocker.resolve("x"), LocalDateTime.now(), "{}".toByteArray()) }
        assertTrue(result.isFailure)
    }
}

class AccountSwitchKeptAreaTest {
    /** „Auf diesem Gerät behalten“ heißt: nur noch hier. Beim Kontowechsel darf es nicht stumm verschwinden. */
    @Test
    fun areaKeptOnDeviceCountsAsUnsent() = runTest {
        val server = FakeServer()
        val device = Device(server, "anna")
        device.repo.ensureDefaultHousehold()
        val id = device.repo.snapshot().households.first().id
        device.repo.saveTransaction(
            null, id, null, "Miete", BigDecimal("3.50"),
            LocalDate.of(2026, 12, 1), "", de.pasukistudio.elyrabudget.data.TransactionType.EXPENSE,
        )
        device.sync()
        assertEquals(0, AccountSwitch.unsentRows(device.store, device.state))

        server.members.remove(id)
        device.sync()
        device.state.households.getValue(id).detached = true

        val unsent = AccountSwitch.unsentRows(device.store, device.state)
        assertTrue("Der behaltene Bereich zählt mit allem, was er enthält", unsent >= 2)
        assertEquals(Verdict.ASK, AccountSwitch.decide("anna", "ben", unsent).verdict)
    }
}

class AccountSwitchBackAndForthTest {
    /** Konto A abgleichen, auf B wechseln und zurück auf A: Die Bereiche von A müssen wieder kommen. */
    @Test
    fun returningToTheFirstAccountRestoresItsAreas() = runTest {
        val server = FakeServer()
        val device = Device(server, "anna")
        device.repo.ensureDefaultHousehold()
        val household = device.repo.snapshot().households.first().id
        device.repo.saveTransaction(
            null, household, null, "Miete", BigDecimal("3.50"),
            LocalDate.of(2026, 12, 1), "", de.pasukistudio.elyrabudget.data.TransactionType.EXPENSE,
        )
        device.sync()

        // Abmelden, mit B anmelden (leert), B abmelden, wieder mit A anmelden (leert noch einmal).
        repeat(2) {
            AccountSwitch.clearDevice(
                clearStore = { device.store.clearAll() },
                clearReceipts = { device.files.clear() },
                forgetSyncStates = { device.state = de.pasukistudio.elyrabudget.sync.SyncState() },
            )
        }
        device.sync()
        device.repo.ensureDefaultHousehold()

        val areas = device.repo.snapshot().households
        assertTrue("Der Bereich von Anna kommt zurück", areas.any { it.id == household })
        assertEquals("Nur ein Bereich, kein zweites „Persönlich“", 1, areas.size)
        assertEquals(1, device.repo.snapshot().transactions.count { it.title == "Miete" })
    }
}
