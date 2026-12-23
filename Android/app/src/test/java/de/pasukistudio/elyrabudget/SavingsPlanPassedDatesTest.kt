package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.F
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Goal
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.SavingsPlan
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionType
import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Termine, die ein Sparplan ausgelassen hat, werden nie nachgebucht (iOS `ElyraBudgetTests+SparplanNachbuchung`). */
class SavingsPlanPassedDatesTest {
    private val zone = ZoneId.of("Europe/Berlin")
    private val today = LocalDate.now(zone)
    private val store = MemoryStore()
    private val repo = Repository(store) { zone }.also { it.ensureDefaultHousehold() }
    private val household = repo.snapshot().households.single().id
    private val dueToday = if (today.dayOfMonth == 1) 1 else 0

    private fun month(offset: Long): LocalDate = today.withDayOfMonth(1).plusMonths(offset)
    private fun goal(): Goal = repo.snapshot().goals.single()
    private fun deposits(): List<LocalDate> =
        goal().contributions.filter { it.amount.signum() > 0 }.map { it.bookedAt.atZone(zone).toLocalDate() }.sorted()

    private fun save(
        existing: Goal?, target: Int, automatic: Boolean, anchor: LocalDate, fixedCostId: String? = null,
        amount: Int = 120,
    ) = repo.saveGoal(
        existing, household, "Versicherung", false, BigDecimal(target), null, BigDecimal(amount), "banknote", "#34C759",
        automatic, anchor, Frequency.MONTHLY, Schedule.FIXED_DAY, fixedCostId,
    )

    /** 600 mit 120 im Monat seit zehn Monaten: nach fünf Buchungen voll. */
    private fun reachedGoal(fixedCostId: String? = null): Goal {
        save(null, 600, true, month(-10), fixedCostId)
        assertEquals(5, deposits().size)
        return goal()
    }

    @Test
    fun paymentFromReachedGoalBooksNoPassedDates() {
        val goal = reachedGoal()
        // Auf anderem Weg geschrieben, wie nach einem Abgleich: Nichts wurde festgehalten.
        store.put(
            Table.CONTRIBUTIONS,
            mapOf(
                "id" to F.s("auszahlung"), "household_id" to F.s(household), "savings_goal_id" to F.s(goal.id),
                "amount" to F.n(BigDecimal(-600)), "booked_at" to F.timestamp(month(0).atStartOfDay(zone).toInstant()),
                "note" to F.s(""), "automatic" to F.b(false),
            ),
        )
        repo.processAutomaticBookings()
        // Nur der Termin am Tag der Auszahlung selbst.
        assertEquals((-10L..-6L).map(::month) + month(0), deposits())
    }

    @Test
    fun fixedCostPaidFromReachedGoalBooksNoPassedDates() {
        repo.saveFixedCost(null, household, null, "Versicherung", BigDecimal(600), Frequency.MONTHLY, Schedule.FIXED_DAY, month(0), true, "")
        reachedGoal(repo.snapshot().fixedCosts.single().id)
        repo.processAutomaticBookings()
        assertEquals("die Fixkosten sind aus dem Ziel bezahlt", 1, goal().contributions.count { it.amount.signum() < 0 })
        repo.processAutomaticBookings()
        // Wie iOS (#554): In der Automatik wird nichts gestrichen; der Termin am Tag der Auszahlung wird gebucht.
        assertEquals((-10L..-6L).map(::month) + month(0), deposits())
    }

    @Test
    fun withdrawalBooksNoPassedDates() {
        // Zurückdatiert in die Zeit, in der das Ziel voll war.
        repo.addContribution(reachedGoal(), BigDecimal(-600), month(-4), "")
        repo.processAutomaticBookings()
        assertEquals(emptyList<LocalDate>(), deposits().filter { it > month(-6) && it < today })
    }

    @Test
    fun raisingTargetOfReachedGoalBooksNoPassedDates() {
        save(reachedGoal(), 1_200, true, month(-10))
        repo.processAutomaticBookings()
        assertEquals(5 + dueToday, deposits().size)
    }

    @Test
    fun deletingDepositOfReachedGoalBooksNoPassedDates() {
        reachedGoal()
        repo.deleteTransaction(repo.snapshot().transactions.single { it.savingsGoalOccurrence == month(-8) }.id)
        repo.processAutomaticBookings()
        assertEquals(4 + dueToday, deposits().size)
    }

    @Test
    fun loweringDepositOfReachedGoalBooksNoPassedDates() {
        reachedGoal()
        val tx = repo.snapshot().transactions.single { it.savingsGoalOccurrence == month(-8) }
        repo.saveTransaction(tx, household, null, tx.title, BigDecimal(20), month(-8), "", TransactionType.EXPENSE)
        repo.processAutomaticBookings()
        assertEquals(5 + dueToday, deposits().size)
    }

    @Test
    fun planBehindScheduleStillCatchesUp() {
        save(null, 600, true, month(-2), amount = 100)
        assertEquals(3, deposits().size)
    }

    @Test
    fun switchingAutomationOnBooksNoPastMonths() {
        save(null, 5_000, false, month(-6))
        save(goal(), 5_000, true, month(-6))
        repo.processAutomaticBookings()
        assertEquals(dueToday, deposits().size)
        assertEquals(if (dueToday == 1) month(0) else month(1), goal().anchorDate)
    }

    @Test
    fun switchingAutomationOnKeepsTheDayOfThePlan() {
        // Tag 31: Der nächste Termin kann in einem kurzen Monat auf den Letzten fallen.
        val anchor = LocalDate.of(today.year - 1, 1, 31)
        save(null, 5_000, false, anchor)
        save(goal(), 5_000, true, anchor)
        assertEquals(31, goal().dayOfMonth)
        assertTrue(goal().anchorDate >= today)
        // Auch ein weiteres Speichern ohne Änderung lässt Tag und Start, wie sie sind.
        val before = goal()
        save(before, 5_000, true, before.anchorDate)
        assertEquals(31, goal().dayOfMonth)
        assertEquals(before.anchorDate, goal().anchorDate)
    }

    @Test
    fun switchingOnWithTheSuggestedStartKeepsTheDayOfThePlan() {
        val anchor = LocalDate.of(today.year - 1, 1, 31)
        save(null, 5_000, false, anchor)
        val start = SavingsPlan.startWhenSwitchedOn(goal(), anchor, Frequency.MONTHLY, Schedule.FIXED_DAY, today)
        save(goal(), 5_000, true, start)
        assertEquals(31, goal().dayOfMonth)
        assertEquals(start, goal().anchorDate)
    }

    @Test
    fun editorSuggestsTheNextDateOnlyWhenSwitchingOn() {
        val day = LocalDate.of(2027, 2, 10)
        val old = LocalDate.of(2026, 1, 31)
        fun start(existing: Goal?, anchor: LocalDate) =
            SavingsPlan.startWhenSwitchedOn(existing, anchor, Frequency.MONTHLY, Schedule.FIXED_DAY, day)
        save(null, 5_000, false, old)
        val manual = goal()
        assertEquals(LocalDate.of(2027, 2, 28), start(manual, old))
        assertEquals(day.plusDays(3), start(manual, day.plusDays(3)))
        assertEquals(old, start(manual.copy(automatic = true), old))
        assertEquals(old, start(null, old))
    }
}
