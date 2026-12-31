package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.SavingsPlan
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.dec
import de.pasukistudio.elyrabudget.data.str
import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class SavingsPlanTest {
    private val zone = ZoneId.of("Europe/Berlin")
    private val today get() = LocalDate.now(zone)

    private fun setup(): Triple<MemoryStore, Repository, String> {
        val store = MemoryStore()
        val repo = Repository(store) { zone }
        repo.ensureDefaultHousehold()
        return Triple(store, repo, store.all(Table.HOUSEHOLDS).single().let { it["id"].toString().trim('"') })
    }

    private fun Repository.plan(
        household: String, target: Int?, amount: Int, anchor: LocalDate, reserve: Boolean = false,
    ): String {
        saveGoal(
            null, household, "Urlaub", reserve, target?.let { BigDecimal(it) }, null, BigDecimal(amount), "banknote", "#34C759",
            true, anchor, Frequency.MONTHLY, Schedule.FIXED_DAY,
        )
        return snapshot().goals.single().id
    }

    private fun Repository.booked(store: MemoryStore) =
        store.all(Table.CONTRIBUTIONS).map { it.dec("amount")!! }.fold(BigDecimal.ZERO, BigDecimal::add)

    @Test
    fun planBooksDueInstallmentsWhenSaved() {
        val (store, repo, household) = setup()
        repo.plan(household, target = 100, amount = 40, anchor = today.minusMonths(1))
        // ohne weiteren Lauf: der Plan hat beim Speichern schon gebucht (heute und letzter Monat)
        assertEquals(2, store.all(Table.CONTRIBUTIONS).size)
        assertEquals(2, store.all(Table.TRANSACTIONS).size)
        assertEquals(0, repo.processAutomaticBookings())
    }

    @Test
    fun manualPlanDoesNotBookWhenSaved() {
        val (store, repo, household) = setup()
        repo.saveGoal(
            null, household, "Urlaub", false, BigDecimal(100), null, BigDecimal(40), "banknote", "#34C759",
            false, today.minusMonths(1), Frequency.MONTHLY, Schedule.FIXED_DAY,
        )
        assertEquals(0, store.all(Table.CONTRIBUTIONS).size)
    }

    @Test
    fun planStopsAtTheTargetAndLastInstallmentCoversTheRest() {
        val (store, repo, household) = setup()
        repo.plan(household, target = 100, amount = 40, anchor = today.minusMonths(6))
        repo.processAutomaticBookings()
        // 40 + 40 + Rest 20, danach nichts mehr.
        assertEquals(listOf(20, 40, 40), store.all(Table.CONTRIBUTIONS).map { it.dec("amount")!!.toInt() }.sorted())
        assertEquals(0, repo.processAutomaticBookings())
        assertEquals(3, store.all(Table.TRANSACTIONS).size)
    }

    @Test
    fun existingContributionsCountTowardTheTarget() {
        val (store, repo, household) = setup()
        // erst von Hand anlegen und 90 einzahlen, dann den Plan einschalten: er bucht beim Speichern den heutigen Termin, aber nur den Rest
        repo.saveGoal(
            null, household, "Urlaub", false, BigDecimal(100), null, BigDecimal(40), "banknote", "#34C759",
            false, today.minusWeeks(6), Frequency.WEEKLY, Schedule.FIXED_DAY,
        )
        val goal = repo.snapshot().goals.single()
        repo.addContribution(goal, BigDecimal(90), today.minusMonths(7), "")
        repo.saveGoal(
            goal, household, goal.name, false, BigDecimal(100), null, BigDecimal(40), "banknote", "#34C759",
            true, today.minusWeeks(6), Frequency.WEEKLY, Schedule.FIXED_DAY,
        )
        repo.processAutomaticBookings()
        assertEquals(0, BigDecimal(100).compareTo(repo.booked(store)))
        assertEquals(goal.id, store.all(Table.CONTRIBUTIONS).first().str("savings_goal_id"))
    }

    @Test
    fun reserveWithoutTargetKeepsGoing() {
        val (store, repo, household) = setup()
        repo.plan(household, target = null, amount = 40, anchor = today.minusMonths(5), reserve = true)
        repo.processAutomaticBookings()
        assertEquals(6, store.all(Table.CONTRIBUTIONS).size)
    }

    @Test
    fun goalWithoutTargetAmountKeepsGoing() {
        val (store, repo, household) = setup()
        repo.plan(household, target = null, amount = 40, anchor = today.minusMonths(3))
        repo.processAutomaticBookings()
        assertEquals(4, store.all(Table.CONTRIBUTIONS).size)
    }

    @Test
    fun changingTheRhythmBooksNothingBackdated() {
        val (store, repo, household) = setup()
        repo.plan(household, target = null, amount = 40, anchor = today.minusMonths(3), reserve = true)
        val goal = repo.snapshot().goals.single()
        repo.saveGoal(
            goal, household, goal.name, true, null, null, BigDecimal(40), "banknote", "#34C759",
            true, today.minusMonths(3), Frequency.WEEKLY, Schedule.FIXED_DAY,
        )
        val anchor = repo.snapshot().goals.single().anchorDate
        assertTrue(anchor >= today)
        // nach dem Speichern der neuen Regel kommt nichts rückwirkend dazu (4 monatliche Buchungen von vorher)
        assertEquals(4, store.all(Table.CONTRIBUTIONS).size)
        assertEquals(0, repo.processAutomaticBookings(today.minusDays(1)))
    }

    @Test
    fun unchangedPlanKeepsItsAnchor() {
        val (_, repo, household) = setup()
        val anchor = today.minusMonths(3)
        repo.plan(household, target = null, amount = 40, anchor = anchor, reserve = true)
        val goal = repo.snapshot().goals.single()
        repo.saveGoal(
            goal, household, goal.name, true, null, null, BigDecimal(55), "banknote", "#34C759",
            true, anchor, Frequency.MONTHLY, Schedule.FIXED_DAY,
        )
        assertEquals(anchor, repo.snapshot().goals.single().anchorDate)
    }

    @Test
    fun restoredGoalBooksNothingForThePause() {
        val (store, repo, household) = setup()
        val id = repo.plan(household, target = null, amount = 40, anchor = today.minusMonths(3), reserve = true)
        val before = store.all(Table.CONTRIBUTIONS).size
        repo.archiveGoal(id, true)
        repo.archiveGoal(id, false)
        assertTrue(repo.snapshot().goals.single().anchorDate >= today)
        assertEquals(0, repo.processAutomaticBookings(today.minusDays(1)))
        assertEquals(before, store.all(Table.CONTRIBUTIONS).size)
    }

    @Test
    fun nextAnchorIsFirstDueDateFromToday() {
        val day = LocalDate.of(2026, 12, 4)
        val next = SavingsPlan.nextAnchor(LocalDate.of(2026, 9, 10), Frequency.MONTHLY, Schedule.FIXED_DAY, 10, day)
        assertEquals(LocalDate.of(2026, 12, 10), next)
        assertEquals(day, SavingsPlan.nextAnchor(LocalDate.of(2026, 9, 4), Frequency.MONTHLY, Schedule.FIXED_DAY, 4, day))
        // Ein Anker in der Zukunft bleibt.
        assertEquals(LocalDate.of(2027, 2, 10), SavingsPlan.nextAnchor(LocalDate.of(2027, 2, 10), Frequency.MONTHLY, Schedule.FIXED_DAY, 10, day))
    }
}
