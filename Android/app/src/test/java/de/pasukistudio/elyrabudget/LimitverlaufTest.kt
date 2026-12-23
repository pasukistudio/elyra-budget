package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.BackupCodec
import de.pasukistudio.elyrabudget.data.BackupProfile
import de.pasukistudio.elyrabudget.data.Budget
import de.pasukistudio.elyrabudget.data.BudgetLimits
import de.pasukistudio.elyrabudget.data.BudgetPauses
import de.pasukistudio.elyrabudget.data.MonthlyBudgetStatus
import de.pasukistudio.elyrabudget.data.Row
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.str
import de.pasukistudio.elyrabudget.sync.HttpFailure
import de.pasukistudio.elyrabudget.sync.SharingStatus
import de.pasukistudio.elyrabudget.sync.SharingStatus.State
import de.pasukistudio.elyrabudget.sync.SyncBackend
import de.pasukistudio.elyrabudget.sync.SyncEngine
import de.pasukistudio.elyrabudget.ui.commonLimit
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId

/** Frühere Monate behalten das Limit eines Budgets (#502), wie `LimitverlaufTests` in iOS. */
class LimitverlaufTest {
    private val zone = ZoneId.of("Europe/Berlin")

    private fun month(offset: Long): YearMonth = YearMonth.now(zone).plusMonths(offset)
    private fun number(offset: Long): Int = BudgetPauses.number(month(offset))
    private fun money(value: String) = BigDecimal(value).setScale(2)
    private fun amounts(vararg values: Int) = values.map { money(it.toString()) }

    private fun server() = FakeServer().also { it.clock = Instant.now() }
    private fun phone(server: FakeServer) = Device(server, "anna").also { it.clock = Instant.now() }

    private fun Device.area() = repo.snapshot().households.single().id
    private fun Device.budget(name: String? = null): Budget = repo.snapshot().budgets.single { name == null || it.name == name }
    private fun Device.row(): Row = store.all(Table.BUDGETS).single()
    private fun Device.history() = row().str(BudgetLimits.COLUMN).orEmpty()

    /** Ein Gerät mit einem Bereich und einem Budget von 100 aus der Zeit vor dem Verlauf. */
    private fun device(server: FakeServer): Device {
        val device = phone(server)
        device.repo.ensureDefaultHousehold()
        device.repo.saveBudget(null, device.area(), "Essen", "cart.fill", "#FF9500", BigDecimal("100"), true, recordsStart = false)
        return device
    }

    private fun Device.save(limit: String, name: String = budget().name) = budget().let {
        repo.saveBudget(it, it.householdId, name, it.iconName, it.colorHex, BigDecimal(limit), it.includesFixedCosts)
    }

    /** Eine Änderung, die im Monat [offset] gemacht wurde. */
    private fun Device.changeLimit(limit: String, offset: Long) {
        val row = row()
        val new = money(limit)
        val history = BudgetLimits.changing(history(), BigDecimal(row.str("spending_limit")!!), new, number(offset))
        store.put(Table.BUDGETS, row + ("spending_limit" to JsonPrimitive(new)) + (BudgetLimits.COLUMN to JsonPrimitive(history)))
    }

    private fun Device.limits(offsets: List<Long> = listOf(-2, -1, 0, 1), name: String? = null) =
        offsets.map { budget(name).limitIn(month(it), month(0)).setScale(2) }

    private fun serverRow(server: FakeServer) = server.tables.getValue(Table.BUDGETS).values.single()
    private fun serverHistory(server: FakeServer) = serverRow(server).str(BudgetLimits.COLUMN).orEmpty()

    /** Was eine App ohne den Verlauf schickt. */
    private suspend fun oldAppSets(limit: String, server: FakeServer) {
        val dropped = setOf("limit_history", "change_seq", "updated_at", "deleted_at", "archived_at")
        val row = serverRow(server).filterKeys { it !in dropped } + ("spending_limit" to JsonPrimitive(money(limit)))
        server.backend("anna").upsert(listOf(row), Table.BUDGETS)
    }

    // MARK: Auf dem Gerät

    @Test
    fun aNewLimitLeavesEarlierMonthsAlone() {
        val device = device(server())
        val area = device.area()
        fun planned(offset: Long) = device.repo.snapshot().let { it.effectiveMonthlyBudget(it.household(area)!!, month(offset)).setScale(2) }

        device.save("150")
        assertEquals(amounts(100, 100, 150, 150), device.limits())
        assertEquals(amounts(100, 150), listOf(planned(-1), planned(0)))
        val snapshot = device.repo.snapshot()
        fun status(offset: Long) = de.pasukistudio.elyrabudget.data.MonthlyBudgetStatus
            .resolve(BigDecimal("120"), device.budget().limitIn(month(offset), month(0)), 0.7, 1.0)
        assertEquals(MonthlyBudgetStatus.EXCEEDED, status(-1))
        assertTrue(status(0) != MonthlyBudgetStatus.EXCEEDED)
        assertEquals(amounts(150), listOf(snapshot.budgets.single().limit))

        // Noch einmal im selben Monat, und zurück.
        device.save("180")
        device.save("100")
        assertEquals(amounts(100, 100, 100, 100), device.limits())

        // Andere Änderungen vermerken nichts.
        val history = device.history()
        device.save("100", name = "Lebensmittel")
        assertEquals(history, device.history())
    }

    @Test
    fun aNewBudgetDoesNotCountForEarlierMonths() {
        val device = device(server())
        val area = device.area()
        device.repo.saveBudget(null, area, "Neu", "cart.fill", "#FF9500", BigDecimal("80"), true)
        fun new() = device.budget("Neu")
        fun counts(offset: Long) = device.repo.snapshot().countsTowardsLimit(new(), month(offset), zone)
        fun planned(offset: Long) = device.repo.snapshot().let { it.effectiveMonthlyBudget(it.household(area)!!, month(offset)).setScale(2) }

        assertEquals("${number(0)}:80", new().limitHistory)
        assertFalse(counts(-1))
        assertTrue(counts(0))
        assertTrue(counts(1))
        assertEquals(amounts(100, 180), listOf(planned(-1), planned(0)))

        // Eine in einen früheren Monat gelegte Buchung zeigt das Budget dort, ohne zu erhöhen, was der Monat hatte.
        device.repo.saveTransaction(null, area, new().id, "Markt", BigDecimal("5"), month(-1).atDay(12), "", TransactionType.EXPENSE)
        assertTrue(counts(-1))
        assertEquals(amounts(100), listOf(planned(-1)))
    }

    @Test
    fun templatesGoForAllMonths() {
        val device = phone(server())
        device.repo.ensureDefaultHousehold()
        device.repo.addTemplateBudget(device.area(), "Wohnen", "house.fill", "#007AFF", BigDecimal("1000"))
        assertEquals("", device.history())
        assertEquals(amounts(1000, 1000, 1000, 1000), device.limits())
    }

    @Test
    fun historiesAreJoined() {
        val l = BudgetLimits
        assertEquals("0:100;24000:150", l.merged("", "0:100;24000:150"))
        assertEquals("0:100;24000:150", l.merged("0:100;24000:150", ""))
        // Der Server sah nur die zweite Änderung.
        assertEquals("0:100;24000:150;24002:200", l.merged("0:150;24002:200", "0:100;24000:150;24002:200"))
        // Wir haben erst später von der Änderung gehört.
        assertEquals("0:100;24000:150", l.merged("0:100;24000:150", "0:100;24001:150"))
        // Derselbe Monat: Der Server zählt.
        assertEquals("0:100;24000:100", l.merged("0:100;24000:100", "0:100;24000:150"))
        // In 24000 angelegt, was der Server nicht wusste.
        assertEquals("24000:50;24001:80", l.merged("0:50;24001:80", "24000:50"))
        assertEquals("0:7;24000:12.5", l.recording(BigDecimal("12.50"), BigDecimal("7.00"), 24000, ""))
        assertEquals("0:100;24000:0", l.recording(BigDecimal("0.00"), BigDecimal("100.00"), 24000, ""))
        assertEquals(1, l.entries("x;1:2;3").size)
    }

    @Test
    fun theChartNamesOneLimitOnlyIfAllMonthsShareIt() {
        assertEquals(money("100"), commonLimit(listOf(money("100"), BigDecimal("100"))))
        assertNull(commonLimit(listOf(money("100"), money("150"))))
        assertNull(commonLimit(listOf(BigDecimal.ZERO, BigDecimal.ZERO)))
    }

    // MARK: Abgleich

    @Test
    fun theHistoryReachesOtherDevicesAndTheBackup() = runTest {
        val server = server()
        val first = device(server)
        first.sync()
        val second = phone(server)
        second.sync()

        first.changeLimit("120", -1)
        first.save("150")
        assertEquals(amounts(100, 120, 150, 150), first.limits())
        for (device in listOf(first, second, first, second)) device.sync()

        assertEquals("0:100;${number(-1)}:120;${number(0)}:150", serverHistory(server))
        assertEquals(amounts(100, 120, 150, 150), second.limits())

        val writes = server.limitHistoryWrites
        val reports = listOf(first, second, first).map { it.sync() }
        assertEquals("nichts geht hin und her", writes, server.limitHistoryWrites)
        assertEquals(0, reports.sumOf { it.uploaded })

        val data = BackupCodec.export(first.store, { null }, BackupProfile("Anna"), zone, Instant.now())
        val third = phone(server())
        BackupCodec.apply(BackupCodec.parse(data, zone), third.store)
        assertEquals(amounts(100, 120, 150, 150), third.limits())

        // Eine ältere Sicherung ohne das Feld lädt; dann gilt das heutige Limit für alle Monate.
        val older = String(data, Charsets.UTF_8).replace(Regex("\"limitHistory\"\\s*:\\s*\"[^\"]*\"\\s*,?"), "")
            .replace(Regex(",(\\s*})"), "$1")
        assertFalse("limitHistory" in older)
        val fourth = phone(server())
        BackupCodec.apply(BackupCodec.parse(older.toByteArray(), zone), fourth.store)
        assertEquals(amounts(150, 150, 150, 150), fourth.limits())
    }

    /** Ein Server ohne die Spalte: Alles andere läuft weiter, nichts geht verloren, der Verlauf kommt später an. */
    @Test
    fun aServerWithoutTheColumnGetsTheHistoryLater() = runTest {
        val server = server()
        server.supportsLimitHistory = false
        val first = device(server)
        first.sync()
        first.changeLimit("120", -1)
        first.save("150", name = "Lebensmittel")

        val report = first.sync()
        assertEquals(emptyList<String>(), report.problems)
        assertEquals("Lebensmittel", serverRow(server).str("name"))
        assertEquals(money("150"), BigDecimal(serverRow(server).str("spending_limit")!!))
        assertNull(serverRow(server)["limit_history"])

        // Das andere Gerät sieht die Änderung und behält das alte Limit selbst.
        val second = phone(server)
        second.sync()
        first.save("170")
        first.sync()
        second.sync()
        assertEquals(amounts(100, 120, 170, 170), first.limits())
        assertEquals(amounts(150, 150, 170, 170), second.limits())

        // Nicht bei jedem Abgleich gefragt.
        val requests = server.limitHistoryRequests
        first.sync()
        assertEquals(requests, server.limitHistoryRequests)

        // Die Spalte kommt; hier ändert sich derweil nichts.
        server.supportsLimitHistory = true
        first.clock = first.clock.plusSeconds(4_000)
        second.clock = second.clock.plusSeconds(4_000)
        first.sync()
        assertEquals("0:100;${number(-1)}:120;${number(0)}:170", serverHistory(server))
        second.sync()
        assertEquals(amounts(100, 120, 170, 170), second.limits())
    }

    @Test
    fun anOlderAppNeitherDeletesNorBreaksTheHistory() = runTest {
        val server = server()
        val first = device(server)
        first.changeLimit("120", -1)
        first.sync()
        assertEquals("0:100;${number(-1)}:120", serverHistory(server))

        oldAppSets("120", server)
        assertEquals("0:100;${number(-1)}:120", serverHistory(server))
        oldAppSets("200", server)
        first.sync()
        assertEquals(money("200"), first.budget().limit)
        assertEquals(amounts(100, 120, 200, 200), first.limits())
    }

    /** Der Server weiß, seit wann; ein Gerät, das spät davon hört, übernimmt das. */
    @Test
    fun aChangeByAnOlderAppCountsFromItsMonth() = runTest {
        val server = server()
        val first = device(server)
        first.sync()
        server.limitMonth = number(-1)
        oldAppSets("200", server)
        first.sync()
        assertEquals(amounts(100, 200, 200, 200), first.limits())
    }

    /** Östlich des Servers, früh am Ersten: Es zählt der Monat des Geräts, nicht der des Triggers (#538). */
    @Test
    fun theDevicesMonthCountsWhenTheServerIsStillInTheOldOne() = runTest {
        val server = server()
        val first = device(server)
        first.sync()
        first.save("150")
        first.sync()
        server.limitMonth = number(-1)
        first.save("200")
        first.sync()
        assertEquals("0:100;${number(0)}:200", serverHistory(server))
    }

    @Test
    fun aPausedAreaIsLeftAlone() = runTest {
        val server = server()
        val first = device(server)
        first.sync()
        first.save("150")
        val status = SharingStatus(State.PAUSED, canSync = false)
        val backend = server.backend("anna")
        val refusing = object : SyncBackend by backend {
            // Wie der Server in der Pause: `household_seq` lehnt ab, bevor etwas gesendet wird.
            override suspend fun sequence(household: String): Long = throw HttpFailure(403, "42501", "sharing paused")
            override suspend fun upsert(rows: List<Row>, table: Table) = throw HttpFailure(403, "42501", "row-level security")
            override suspend fun sharingStatus(household: String) = status
        }
        val report = first.sync(refusing)
        assertEquals(emptyList<String>(), report.problems)
        assertEquals(0, server.limitHistoryWrites)

        first.sync()
        assertEquals("0:100;${number(0)}:150", serverHistory(server))
    }

    /** Der Verlauf ist keine Änderung des Budgets: Was jemand vorher ohne Netz geändert hat, darf nicht gegen ihn verlieren. */
    @Test
    fun theHistoryDoesNotBeatAChangeMadeOffline() = runTest {
        val server = server()
        server.supportsLimitHistory = false
        val first = device(server)
        first.changeLimit("120", -1)
        first.sync()
        val second = phone(server)
        second.sync()

        second.save("120", name = "Lebensmittel")
        second.noteChanges()
        server.supportsLimitHistory = true
        server.clock = server.clock.plusSeconds(4_000)
        first.clock = first.clock.plusSeconds(4_000)
        second.clock = second.clock.plusSeconds(4_000)
        first.sync()
        assertEquals(1, server.limitHistoryWrites)
        second.sync()
        assertEquals("Lebensmittel", serverRow(server).str("name"))
    }

    // MARK: Gespeicherte Stände

    /** Eine Zeile aus der Zeit vor dem Verlauf: ohne die Spalte, und sie gilt weiter als abgeglichen. */
    @Test
    fun anOlderStoreNeedsNoUpload() = runTest {
        val server = server()
        val first = device(server)
        first.sync()
        val row = first.row()
        assertEquals(SyncEngine.fingerprint(row), SyncEngine.fingerprint(row - BudgetLimits.COLUMN))
        assertEquals(SyncEngine.fingerprint(row), SyncEngine.fingerprint(row + (BudgetLimits.COLUMN to JsonNull)))
        first.store.put(Table.BUDGETS, row - BudgetLimits.COLUMN)

        assertEquals("", first.budget().limitHistory)
        assertEquals(amounts(100, 100, 100, 100), first.limits())
        assertEquals(0, first.sync().uploaded)
    }

    /** Eine Seite ohne „von Anfang an“ hat das Budget angelegt, dann gibt es auch im Ergebnis keinen solchen Eintrag. */
    @Test fun aSideThatCreatedTheBudgetWinsOverAnAssumedBeginning() {
        assertEquals("23999:90", de.pasukistudio.elyrabudget.data.BudgetLimits.merged("0:80;23999:90", "24000:90"))
        assertEquals("24000:90", de.pasukistudio.elyrabudget.data.BudgetLimits.merged("0:80;24000:90", "24000:80"))
    }
}
