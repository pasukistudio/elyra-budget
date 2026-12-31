package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.AreaMoveError
import de.pasukistudio.elyrabudget.data.Contribution
import de.pasukistudio.elyrabudget.data.FixedCost
import de.pasukistudio.elyrabudget.data.FixedCostFigures
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Goal
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.SavingsFigures
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.activeGoal
import de.pasukistudio.elyrabudget.ui.dueDetail
import de.pasukistudio.elyrabudget.ui.fixedCostSubtitle
import de.pasukistudio.elyrabudget.ui.goalRhythm
import de.pasukistudio.elyrabudget.ui.installmentSubtitle
import de.pasukistudio.elyrabudget.ui.signedMoney
import java.math.BigDecimal
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import java.time.ZoneOffset
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test

/** Zahlen und Texte der Seiten unter „Planen“. */
class PlanFiguresTest {
    private val today = LocalDate.of(2026, 12, 15)

    private fun assertAmount(expected: String, actual: BigDecimal) = assertEquals("$expected statt $actual", 0, BigDecimal(expected).compareTo(actual))
    private fun String.plainSpaces() = replace('\u00A0', ' ')

    private fun goal(
        amount: String = "0", automatic: Boolean = false, frequency: Frequency = Frequency.MONTHLY, target: String? = null,
        entries: List<Pair<LocalDate, String>> = emptyList(),
    ) = Goal(
        "g", "h", null, null, "Urlaub", false, target?.let(::BigDecimal), null, BigDecimal(amount), automatic, frequency, today, "banknote", "#34C759", 0, false,
        entries.mapIndexed { index, (day, value) ->
            Contribution("c$index", "h", "g", BigDecimal(value), day.atTime(12, 0).toInstant(ZoneOffset.UTC), "", false)
        },
    )

    private fun cost(id: String, day: LocalDate, amount: String = "10", total: String? = null, paused: Boolean = false, before: String = "0") = FixedCost(
        id, "h", null, id, BigDecimal(amount), Frequency.MONTHLY, Schedule.FIXED_DAY, day, null, day.dayOfMonth, false, paused, null, "", "",
        installmentTotal = total?.let(::BigDecimal), paidBeforeAmount = BigDecimal(before),
    )

    @Test
    fun monthlyRateCountsRunningPlansOnly() {
        assertAmount("50", SavingsFigures.monthlyRate(goal("50", automatic = true)))
        assertAmount("0", SavingsFigures.monthlyRate(goal("50")))
        assertAmount("10", SavingsFigures.monthlyRate(goal("120", true, Frequency.YEARLY)))
        assertAmount("0", SavingsFigures.monthlyRate(goal("50", true, target = "100", entries = listOf(today to "100"))))
    }

    @Test
    fun historyBeginsOneMonthBeforeTheFirstDeposit() {
        val entries = listOf(LocalDate.of(2026, 10, 2) to "100", LocalDate.of(2026, 12, 20) to "-30")
        val points = SavingsFigures.history(goal(entries = entries), YearMonth.of(2026, 12), zone = ZoneId.of("UTC"))
        assertEquals((9..12).map { YearMonth.of(2026, it) }, points.map { it.month })
        listOf("0", "100", "100", "70").zip(points).forEach { (expected, point) -> assertAmount(expected, point.total) }
        assertEquals(emptyList<SavingsFigures.Point>(), SavingsFigures.history(goal(), YearMonth.of(2026, 12)))
    }

    @Test
    fun historyShowsSixMonthsAtMost() {
        val points = SavingsFigures.history(goal(entries = listOf(LocalDate.of(2025, 1, 2) to "100")), YearMonth.of(2026, 12), zone = ZoneId.of("UTC"))
        assertEquals(6, points.size)
        assertAmount("100", points.first().total)
    }

    @Test
    fun fixedCostsAreGroupedAndActiveOnesSortedByDate() {
        val late = cost("a", LocalDate.of(2026, 12, 20))
        val soon = cost("b", LocalDate.of(2026, 12, 1))
        val paused = cost("c", LocalDate.of(2026, 12, 1), paused = true)
        val plan = cost("d", LocalDate.of(2026, 12, 1), amount = "40", total = "100")
        val paid = cost("e", LocalDate.of(2026, 12, 1), total = "100", before = "100")
        val figures = FixedCostFigures(listOf(late, soon, paused, plan, paid), emptyList(), listOf(soon to soon.anchorDate, cost("x", today) to today), today)
        assertEquals(listOf(soon, late), figures.active)
        assertEquals(listOf(paused), figures.paused)
        assertEquals(listOf(plan), figures.plans)
        assertEquals(listOf(paid), figures.paidOff)
        assertAmount("60", figures.monthly)
        assertAmount("340", figures.yearly)
        assertAmount("100", figures.openInPlans)
        assertAmount("100", figures.amount(paid))
        // Nur Termine der gezeigten Fixkosten.
        assertEquals(listOf(soon), figures.due.map { it.cost })
        assertEquals("10,00 € · überfällig", dueDetail(figures.due.single(), today).plainSpaces())
        assertEquals("10,00 € · heute fällig", dueDetail(figures.due.single(), soon.anchorDate).plainSpaces())
        assertEquals("Monatlich · 1. Dez. · überfällig", fixedCostSubtitle(soon, null, figures.nextDate(soon), today))
        assertEquals("0 von 3 Raten · am 1. Dez. · überfällig", installmentSubtitle(figures.schedule(plan)!!, figures.nextDate(plan), today))
    }

    @Test
    fun textsInBothLanguages() {
        assertEquals("50,00 € monatlich", goalRhythm(goal("50", true)).plainSpaces())
        assertEquals("Automatisch jährlich", goalRhythm(goal("50", true, Frequency.YEARLY)))
        assertEquals("Manuell einzahlen", goalRhythm(goal("50")))
        assertEquals("+5,00 €", signedMoney(BigDecimal(5)).plainSpaces())
        assertEquals("-5,00 €", signedMoney(BigDecimal(-5)).plainSpaces())
        TestTextSource.language = "en"
        try {
            assertEquals("Automatic, yearly", goalRhythm(goal("50", true, Frequency.YEARLY)))
            assertEquals("Deposit Manually", goalRhythm(goal()))
        } finally {
            TestTextSource.language = "de"
        }
    }

    @Test
    fun aFixedCostHasOneActiveGoalAtMost() {
        val repo = Repository(MemoryStore()) { ZoneId.of("Europe/Berlin") }
        repo.ensureDefaultHousehold()
        val household = repo.snapshot().households.single().id
        repo.saveFixedCost(null, household, null, "Versicherung", BigDecimal(120), Frequency.YEARLY, Schedule.FIXED_DAY, today, false, "")
        val cost = repo.snapshot().fixedCosts.single()
        fun save(existing: Goal? = null) = repo.saveGoal(
            existing, household, "Rücklage", false, BigDecimal(120), null, BigDecimal.ZERO, "banknote", "#34C759", false, today,
            Frequency.MONTHLY, Schedule.FIXED_DAY, fixedCostId = cost.id,
        )
        assertNull(repo.snapshot().activeGoal(cost))
        save()
        val goal = repo.snapshot().activeGoal(cost)!!
        assertThrows(AreaMoveError::class.java) { save() }
        save(goal)
        assertEquals(1, repo.snapshot().goals.size)
        // Ein archiviertes gibt die Fixkoste wieder frei.
        repo.archiveGoal(goal.id, true)
        save()
        assertEquals(2, repo.snapshot().goals.size)
    }
}
