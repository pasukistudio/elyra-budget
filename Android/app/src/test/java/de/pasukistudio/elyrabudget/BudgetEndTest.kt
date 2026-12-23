package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.BackupCodec
import de.pasukistudio.elyrabudget.data.BackupProfile
import de.pasukistudio.elyrabudget.data.Budget
import de.pasukistudio.elyrabudget.data.BudgetPauses
import de.pasukistudio.elyrabudget.data.CsvImportRow
import de.pasukistudio.elyrabudget.data.F
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionCsv
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.bool
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.data.str
import de.pasukistudio.elyrabudget.sync.SyncEngine
import java.math.BigDecimal
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Beenden, Löschen und Wiederherstellen ändern frühere Monate nicht (#424), wie `BudgetBeendenTests` in iOS. */
class BudgetEndTest {
    private val zone = ZoneId.of("Europe/Berlin")
    private val server = FakeServer()
    private val phone = Device(server, "anna")
    private val area = phone.repo.saveHousehold(null, "Haushalt", "house.fill", "#34C759", BigDecimal.ZERO)
    private val food = phone.add("Lebensmittel")

    private fun Device.add(name: String): String {
        // Ohne Anfang im Verlauf: ein Budget, das es in den geprüften Monaten schon gab.
        repo.saveBudget(null, area, name, "cart.fill", "#FF9500", BigDecimal("400"), true, recordsStart = false)
        return repo.snapshot().budgets.single { it.name == name }.id
    }
    private fun Device.budget(id: String = food): Budget = repo.snapshot().budget(id)!!
    private fun Device.row(id: String = food) = store.get(Table.BUDGETS, id)!!
    private fun Device.edit(id: String = food, name: String) = budget(id).let {
        repo.saveBudget(it, it.householdId, name, it.iconName, it.colorHex, it.limit, it.includesFixedCosts)
    }
    private fun serverRow(id: String = food) = server.tables.getValue(Table.BUDGETS).getValue(id)
    private fun noon(date: String): Instant = LocalDate.parse(date).atTime(12, 0).atZone(zone).toInstant()
    private fun book(date: String, budget: String = food) =
        phone.repo.saveTransaction(null, area, budget, "Einkauf", BigDecimal("10"), LocalDate.parse(date), "", TransactionType.EXPENSE)
    private fun counts(vararg months: String) = phone.repo.snapshot().let { s ->
        months.map { s.countsTowardsLimit(s.budget(food)!!, YearMonth.parse(it), zone) }
    }

    /** Der Stand einer App, die beide Spalten nicht kannte: Die Zeile ist abgeglichen, der Zähler steht dahinter. */
    private fun forgetEnds(id: String = food) {
        phone.store.put(Table.BUDGETS, phone.row(id) - SyncEngine.BUDGET_END_COLUMNS)
        val known = phone.state.households.getValue(area)
        known.hasBudgetEnds = false
        known.fingerprints["budgets/$id"] = SyncEngine.fingerprint(phone.row(id))
    }

    // Beenden und Wiederherstellen

    @Test
    fun endingWithABookingThisMonthCountsUntilTheMonthEnds() {
        book("2026-05-03")
        phone.repo.archiveBudget(food, true, noon("2026-05-20"))
        assertEquals(noon("2026-05-20"), phone.budget().archivedAt)
        assertEquals(listOf(true, true, false), counts("2026-04", "2026-05", "2026-06"))
    }

    @Test
    fun endingWithoutABookingRemovesItAtOnceEvenInJanuary() {
        phone.repo.archiveBudget(food, true, noon("2026-01-20"))
        assertEquals(LocalDate.of(2025, 12, 15), phone.budget().archivedAt!!.atZone(zone).toLocalDate())
        assertEquals(listOf(true, false), counts("2025-12", "2026-01"))
    }

    @Test
    fun endingTwiceKeepsTheFirstDate() {
        phone.repo.archiveBudget(food, true, noon("2026-03-20"))
        val before = phone.row()
        phone.repo.archiveBudget(food, true, noon("2026-06-20"))
        assertEquals(before, phone.row())
    }

    @Test
    fun aBudgetCanBeEndedAndRestoredSeveralTimes() {
        phone.repo.archiveBudget(food, true, noon("2026-02-10"))
        phone.repo.restoreBudget(food, noon("2026-04-10"))
        phone.repo.archiveBudget(food, true, noon("2026-07-10"))
        phone.repo.restoreBudget(food, noon("2026-09-10"))
        assertEquals("24313:24315;24318:24320", phone.budget().pausedPeriods)
        assertEquals(
            listOf(true, false, false, true, true, true, false, false, true),
            counts("2026-01", "2026-02", "2026-03", "2026-04", "2026-05", "2026-06", "2026-07", "2026-08", "2026-09"),
        )
    }

    @Test
    fun aBookingInTheGapStillCounts() {
        phone.repo.archiveBudget(food, true, noon("2026-02-10"))
        phone.repo.restoreBudget(food, noon("2026-05-10"))
        book("2026-03-04")
        assertEquals(listOf(false, true, false), counts("2026-02", "2026-03", "2026-04"))
    }

    @Test
    fun restoringInTheSameMonthLeavesNoGapAndGoesToTheEnd() {
        val other = phone.add("Freizeit")
        book("2026-05-03")
        phone.repo.archiveBudget(food, true, noon("2026-05-10"))
        phone.repo.archiveBudget(food, false, noon("2026-05-20"))
        assertEquals("", phone.budget().pausedPeriods)
        assertNull(phone.budget().archivedAt)
        assertTrue(phone.budget().sortOrder > phone.budget(other).sortOrder)
    }

    @Test
    fun anEndedBudgetOfTheSameNameIsFoundInItsArea() {
        assertNull(phone.repo.archivedBudget("lebensmittel", area))
        phone.repo.archiveBudget(food, true)
        assertEquals(food, phone.repo.archivedBudget("  LEBENSMITTEL ", area)?.id)
        assertNull(phone.repo.archivedBudget("Lebensmittel", "anderer"))
        assertNull(phone.repo.archivedBudget("  ", area))
    }

    @Test
    fun gapsSurviveGarbage() {
        assertEquals("24300:24303", BudgetPauses.adding("", 24300, 24303))
        assertEquals("24300:24303", BudgetPauses.adding("24300:24303", 5, 5))
        assertEquals("1:2", BudgetPauses.merging("x;1:2;3", ";;1:2"))
        assertTrue(BudgetPauses.contains("24300:24303;24310:24312", YearMonth.of(2025, 11)))
        assertFalse(BudgetPauses.contains("24300:24303;24310:24312", YearMonth.of(2025, 4)))
        assertFalse(BudgetPauses.contains("kaputt", YearMonth.of(2025, 4)))
    }

    // Löschen

    @Test
    fun aUsedBudgetIsHiddenAndKeepsItsBookings() {
        book("2026-03-04")
        phone.repo.deleteBudget(food, noon("2026-05-10"))
        val snapshot = phone.repo.snapshot()
        assertTrue(phone.budget().isHidden && phone.budget().isArchived)
        assertEquals(food, snapshot.transactions.single().budgetId)
        assertEquals(listOf(true, true, false), counts("2026-03", "2026-04", "2026-05"))
        assertEquals(emptyList<Budget>(), snapshot.archivedBudgets(area))
        assertNull(phone.repo.archivedBudget("Lebensmittel", area))
        assertEquals(listOf(food), snapshot.budgetsIn(YearMonth.of(2026, 3), area, zone).map { it.id })
        assertEquals(0, phone.repo.purgeHidden())
        phone.repo.deleteTransaction(snapshot.transactions.single().id)
        assertEquals(1, phone.repo.purgeHidden())
        assertTrue(phone.repo.snapshot().budgets.isEmpty())
    }

    @Test
    fun onlyAFixedCostAlsoKeepsIt() {
        phone.repo.saveFixedCost(
            null, area, food, "Abo", BigDecimal("5"), Frequency.MONTHLY, Schedule.FIXED_DAY, LocalDate.of(2026, 1, 1), false, "",
        )
        phone.repo.deleteBudget(food)
        assertTrue(phone.budget().isHidden)
        assertEquals(food, phone.repo.snapshot().fixedCosts.single().budgetId)
    }

    @Test
    fun anUnusedBudgetGoesForGood() {
        phone.repo.deleteBudget(food)
        assertNull(phone.store.get(Table.BUDGETS, food))
    }

    /** Vor dem Archivdatum beendet: Das Löschen macht nicht den heutigen Tag zum Ende. */
    @Test
    fun deletingAnOldEndedBudgetKeepsItsEnd() {
        book("2026-03-04")
        phone.store.put(Table.BUDGETS, phone.row() + ("is_archived" to F.b(true)) + ("archived_at" to F.nul))
        phone.repo.deleteBudget(food, noon("2026-08-10"))
        assertEquals(listOf(true, false), counts("2026-03", "2026-04"))
        assertNotNull(phone.budget().archivedAt)
    }

    // Abgleich

    @Test
    fun gapAndDeletionReachOtherDevicesAndNothingGoesBackAndForth() = runTest {
        val fun_ = phone.add("Freizeit")
        phone.repo.archiveBudget(food, true, noon("2026-02-10"))
        phone.repo.restoreBudget(food, noon("2026-04-10"))
        book("2026-03-04", fun_)
        phone.repo.deleteBudget(fun_)
        phone.sync()
        val second = Device(server, "anna")
        second.sync()
        assertEquals("24313:24315", second.budget().pausedPeriods)
        assertTrue(second.budget(fun_).isHidden)
        assertEquals(0, second.sync().uploaded)
        assertEquals(0, phone.sync().uploaded)
    }

    @Test
    fun valuesBehindTheCounterAreFetchedOnceWithoutAnUpload() = runTest {
        book("2026-03-04")
        phone.sync()
        serverRow()["paused_periods"] = JsonPrimitive("24300:24303;24310:24312")
        serverRow()["is_hidden"] = JsonPrimitive(true)
        forgetEnds()

        assertEquals(0, phone.sync().uploaded)

        assertEquals("24300:24303;24310:24312", phone.budget().pausedPeriods)
        assertTrue(phone.budget().isHidden)
        assertTrue(phone.state.households.getValue(area).hasBudgetEnds)
    }

    /** Eine Änderung zwischen Update und erstem Abgleich darf die Werte anderer Geräte nicht ersetzen. */
    @Test
    fun anEditBeforeTheFirstFetchLeavesTheServerValues() = runTest {
        phone.sync()
        serverRow()["paused_periods"] = JsonPrimitive("24300:24303")
        serverRow()["is_hidden"] = JsonPrimitive(true)
        forgetEnds()
        phone.edit(name = "Essen")
        assertNull(phone.row().str("paused_periods"))
        assertNull(phone.row().bool("is_hidden"))

        phone.sync()

        assertEquals("Essen", serverRow().str("name"))
        assertEquals("24300:24303", serverRow().str("paused_periods"))
        assertEquals(true, serverRow().bool("is_hidden"))
        assertEquals("24300:24303", phone.budget().pausedPeriods)
    }

    @Test
    fun aRestoreBeforeTheFirstFetchAddsItsGapToTheServers() = runTest {
        phone.repo.archiveBudget(food, true, noon("2026-02-10"))
        phone.sync()
        serverRow()["paused_periods"] = JsonPrimitive("24300:24303")
        forgetEnds()
        phone.repo.restoreBudget(food, noon("2026-04-10"))

        phone.sync()

        assertEquals("24300:24303;24313:24315", serverRow().str("paused_periods"))
        assertEquals(false, serverRow().bool("is_archived"))
    }

    @Test
    fun unknownValuesAreNeverSentAsNull() = runTest {
        // Ein Bereich, der erst nach dem Update zum ersten Mal hochgeht; der Server im Test lehnt null ab.
        phone.store.put(Table.BUDGETS, phone.row() - SyncEngine.BUDGET_END_COLUMNS)
        assertEquals(emptyList<String>(), phone.sync().problems)
        assertEquals("", phone.row().str("paused_periods"))
        assertEquals(false, phone.row().bool("is_hidden"))
    }

    @Test
    fun renamingKeepsBothValues() = runTest {
        book("2026-03-04")
        phone.repo.archiveBudget(food, true, noon("2026-02-10"))
        phone.repo.restoreBudget(food, noon("2026-05-10"))
        phone.repo.deleteBudget(food)
        phone.sync()
        phone.edit(name = "Essen")
        phone.sync()
        assertEquals("Essen", serverRow().str("name"))
        assertEquals("24313:24316", serverRow().str("paused_periods"))
        assertEquals(phone.budget().pausedPeriods, serverRow().str("paused_periods"))
        assertEquals(true, serverRow().bool("is_hidden"))
    }

    @Test
    fun aServerWithoutTheColumnsKeepsTheValuesOnTheDevice() = runTest {
        server.supportsBudgetEnds = false
        phone.repo.archiveBudget(food, true, noon("2026-02-10"))
        phone.repo.restoreBudget(food, noon("2026-04-10"))
        assertEquals(emptyList<String>(), phone.sync().problems)
        assertEquals("24313:24315", phone.budget().pausedPeriods)
        assertFalse(phone.state.households.getValue(area).hasBudgetEnds)
        assertEquals(0, phone.sync().uploaded)
    }

    // Sicherung

    @Test
    fun theBackupCarriesBothValues() {
        book("2026-03-04")
        phone.repo.archiveBudget(food, true, noon("2026-04-10"))
        phone.repo.restoreBudget(food, noon("2026-06-10"))
        phone.repo.deleteBudget(food)
        val copy = Device(FakeServer(), "anna")
        BackupCodec.apply(BackupCodec.parse(export(), zone), copy.store)
        assertEquals(phone.budget().pausedPeriods, copy.budget().pausedPeriods)
        assertTrue(copy.budget().pausedPeriods.isNotEmpty())
        assertTrue(copy.budget().isHidden)
    }

    @Test
    fun anOlderBackupWithoutThemLeavesTheServerValues() = runTest {
        phone.sync()
        serverRow()["paused_periods"] = JsonPrimitive("24300:24303")
        phone.store.put(Table.BUDGETS, phone.row() - SyncEngine.BUDGET_END_COLUMNS)
        val old = export()
        assertFalse(String(old).contains("pausedPeriods"))
        BackupCodec.apply(BackupCodec.parse(old, zone), phone.store)
        assertEquals("", phone.budget().pausedPeriods)
        phone.sync()
        assertEquals("24300:24303", phone.budget().pausedPeriods)
        assertEquals("24300:24303", serverRow().str("paused_periods"))
    }

    private fun export() = BackupCodec.export(phone.store, { null }, BackupProfile("Anna"), zone, Instant.parse("2030-01-01T00:00:00Z"))

    /** Ein gelöschtes Budget bleibt als Zeile; der Import ordnet ihm trotzdem nichts zu. */
    @Test
    fun theCsvImportPrefersTheActiveBudgetAndSkipsADeletedOne() {
        fun target() = TransactionCsv.drafts(
            listOf(CsvImportRow(noon("2026-03-04"), "Brot", TransactionType.EXPENSE, BigDecimal("2"), "Lebensmittel", null, "")),
            phone.repo.snapshot(), area,
        ).single().budgetId
        book("2026-03-04")
        phone.repo.deleteBudget(food)
        assertNull(target())
        phone.repo.saveBudget(null, area, "Lebensmittel", "cart.fill", "#FF9500", BigDecimal("300"), true)
        assertEquals(phone.repo.snapshot().budgets.single { !it.isHidden }.id, target())
    }

    // Vorlagen

    @Test
    fun aTemplateBudgetCountsFixedCosts() {
        phone.repo.addTemplateBudget(area, "Wohnen", "house.fill", "#007AFF", BigDecimal("1000"))
        assertTrue(phone.repo.snapshot().budgets.single { it.name == "Wohnen" }.includesFixedCosts)
    }
}
