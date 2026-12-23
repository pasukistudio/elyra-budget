package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Budget
import de.pasukistudio.elyrabudget.data.Contribution
import de.pasukistudio.elyrabudget.data.FixedCost
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Goal
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.Tx
import de.pasukistudio.elyrabudget.notify.NotificationPlanner
import de.pasukistudio.elyrabudget.notify.NotifyConfig
import de.pasukistudio.elyrabudget.notify.PlannedNotification
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId

class NotificationPlannerTest {
    private val zone = ZoneId.systemDefault()
    private val all = NotifyConfig(
        budget = true, savingsContribution = true, syncError = true, goalCompletion = true, bookingFailure = true,
        monthlySummary = true, forecastRisk = true, overdueFixedCost = true, syncRecovery = true,
        unusualExpense = true, dailyDigest = true,
    )
    private val area = Household("h", "Persönlich", "person.fill", "#000000", 0, false, BigDecimal.ZERO, 70, 100)

    private fun at(y: Int, m: Int, d: Int, h: Int = 12, min: Int = 0) = LocalDateTime.of(y, m, d, h, min)

    private fun budget(limit: Int = 100, id: String = "b1", name: String = "Essen") =
        Budget(id, "h", name, "cart.fill", "#FF9500", BigDecimal(limit), true, 0, false)

    private fun tx(
        id: String, amount: Int, day: LocalDate, type: TransactionType = TransactionType.EXPENSE, budgetId: String? = "b1",
        title: String = "Einkauf", fixedCostId: String? = null, goalId: String? = null, goalDay: LocalDate? = null,
        fixedDay: LocalDate? = null, createdAt: java.time.Instant? = null,
    ) = Tx(
        id, "h", budgetId, title, BigDecimal(amount), day.atTime(10, 0).atZone(zone).toInstant(), "", type,
        fixedCostId, fixedDay, null, null, null, savingsGoalId = goalId, savingsGoalOccurrence = goalDay, createdAt = createdAt,
    )

    private fun cost(
        id: String = "c1", automatic: Boolean = false, reminder: Boolean = true, anchor: LocalDate = LocalDate.of(2026, 1, 15),
        title: String = "Miete", paused: Boolean = false, skipped: String = "",
    ) = FixedCost(
        id, "h", null, title, BigDecimal(500), Frequency.MONTHLY, Schedule.FIXED_DAY, anchor, null, anchor.dayOfMonth,
        automatic, paused, null, "", skipped, reminder,
    )

    private fun goal(
        id: String = "g1", target: Int? = 1000, targetDate: LocalDate? = null, saved: Int = 0, automatic: Boolean = false,
        amount: Int = 0, anchor: LocalDate = LocalDate.of(2026, 1, 10), archived: Boolean = false, name: String = "Urlaub",
        frequency: Frequency = Frequency.MONTHLY,
    ) = Goal(
        id, "h", null, null, name, false, target?.let { BigDecimal(it) }, targetDate, BigDecimal(amount), automatic, frequency,
        anchor, "banknote", "#34C759", 0, archived,
        if (saved > 0) listOf(Contribution("k$id", "h", id, BigDecimal(saved), LocalDate.of(2026, 6, 1).atStartOfDay(zone).toInstant(), "", false)) else emptyList(),
        dayOfMonth = anchor.dayOfMonth,
    )

    private fun plan(s: Snapshot, now: LocalDateTime, config: NotifyConfig = all, pro: Boolean = true, done: Set<String> = emptySet()) =
        NotificationPlanner.plan(s, config, pro, now, done::contains)

    private fun List<PlannedNotification>.titled(title: String) = filter { it.title == title }

    // MARK: Ruhezeiten

    @Test fun quietHoursDeferToEnd() {
        val c = NotifyConfig()
        assertEquals(at(2026, 12, 3, 7), NotificationPlanner.deliveryTime(at(2026, 12, 2, 23), c))
        assertEquals(at(2026, 12, 2, 7), NotificationPlanner.deliveryTime(at(2026, 12, 2, 3), c))
        assertEquals(at(2026, 12, 2, 12), NotificationPlanner.deliveryTime(at(2026, 12, 2, 12), c))
        assertEquals(at(2026, 12, 2, 7), NotificationPlanner.deliveryTime(at(2026, 12, 2, 7), c))
        assertEquals(at(2026, 12, 3, 7), NotificationPlanner.deliveryTime(at(2026, 12, 2, 22), c))
    }

    @Test fun quietHoursOffOrEqualNeverDefer() {
        val night = at(2026, 12, 2, 23)
        assertEquals(night, NotificationPlanner.deliveryTime(night, NotifyConfig(quietEnabled = false)))
        assertEquals(night, NotificationPlanner.deliveryTime(night, NotifyConfig(quietStart = 5, quietEnd = 5)))
    }

    @Test fun quietHoursWithoutMidnightWrap() {
        val c = NotifyConfig(quietStart = 13, quietEnd = 15)
        assertEquals(at(2026, 12, 2, 15), NotificationPlanner.deliveryTime(at(2026, 12, 2, 14), c))
        assertEquals(at(2026, 12, 2, 16), NotificationPlanner.deliveryTime(at(2026, 12, 2, 16), c))
    }

    // MARK: Monatsbudget

    @Test fun monthlyReminderIsNextFirstAt9() {
        val s = Snapshot(households = listOf(area))
        val first = plan(s, at(2026, 12, 2)).titled("Neuer Monat, neues Budget").single()
        assertEquals(at(2027, 1, 1, 9), first.at)
        assertTrue(first.repeatsMonthly)
        val onFirstEarly = plan(s, at(2026, 12, 1, 8)).titled("Neuer Monat, neues Budget").single()
        assertEquals(at(2026, 12, 1, 9), onFirstEarly.at)
        assertEquals(at(2027, 1, 1, 9), plan(s, at(2026, 12, 1, 9)).titled("Neuer Monat, neues Budget").single().at)
        assertTrue(plan(s, at(2026, 12, 2), NotifyConfig(budget = false)).isEmpty())
    }

    // MARK: Budgetwarnung

    @Test fun budgetWarningsAtThresholds() {
        val now = at(2026, 12, 10)
        val s = Snapshot(
            households = listOf(area), budgets = listOf(budget()),
            transactions = listOf(tx("t1", 69, now.toLocalDate())),
        )
        assertTrue(plan(s, now).titled("Budgetwarnung").isEmpty())

        val s70 = s.copy(transactions = listOf(tx("t1", 70, now.toLocalDate())))
        val one = plan(s70, now).titled("Budgetwarnung").single()
        assertEquals("Essen hat 70 % des Monatsbudgets erreicht.", one.body)
        assertEquals(now, one.at)

        val s100 = s.copy(transactions = listOf(tx("t1", 120, now.toLocalDate())))
        // Beide Schwellen zugleich: nur die höhere.
        assertEquals(listOf(100), plan(s100, now).titled("Budgetwarnung").map { it.body.substringAfter("hat ").substringBefore(" %").toInt() })
    }

    @Test fun budgetWarningOncePerThresholdAndMonth() {
        val now = at(2026, 12, 10)
        val s = Snapshot(households = listOf(area), budgets = listOf(budget()), transactions = listOf(tx("t1", 120, now.toLocalDate())))
        val first = plan(s, now).titled("Budgetwarnung").single()
        assertEquals("budget.b1.2026-12.100", first.onceKey)
        val done = setOf(first.onceKey!!)
        // Später am selben Monat und an anderen Tagen kommt nichts mehr, auch nicht die niedrigere Schwelle.
        assertTrue(plan(s, now, done = done).titled("Budgetwarnung").isEmpty())
        assertTrue(plan(s, now.plusDays(5), done = done).titled("Budgetwarnung").isEmpty())
        // Im nächsten Monat gilt es neu (hier ohne Ausgaben: nichts).
        val january = Snapshot(households = listOf(area), budgets = listOf(budget()), transactions = listOf(tx("t2", 120, LocalDate.of(2027, 1, 3))))
        assertEquals(1, plan(january, at(2027, 1, 4), done = done).titled("Budgetwarnung").size)
    }

    @Test fun budgetWarningHigherThresholdWinsAndLowerOneStillOpen() {
        val now = at(2026, 12, 10)
        fun spent(amount: Int) = Snapshot(households = listOf(area), budgets = listOf(budget()), transactions = listOf(tx("t", amount, now.toLocalDate())))
        // 70 % gezeigt, später 100 % erreicht: die 100 kommt.
        val after = plan(spent(110), now, done = setOf("budget.b1.2026-12.70")).titled("Budgetwarnung").single()
        assertEquals("budget.b1.2026-12.100", after.onceKey)
        // 100 % gezeigt: die 70 meldet sich nicht nachträglich.
        assertTrue(plan(spent(110), now, done = setOf("budget.b1.2026-12.100")).titled("Budgetwarnung").isEmpty())
        // Der Schlüssel der alten Version (mit Tag) zählt im selben Monat.
        assertTrue(plan(spent(80), now, done = setOf("budget.b1.2026-12-3.70")).titled("Budgetwarnung").isEmpty())
    }

    @Test fun budgetWarningUsesAreaThresholdsAndSkipsArchivedAndUnlimited() {
        val now = at(2026, 12, 10)
        val custom = area.copy(greenThreshold = 50, orangeThreshold = 80)
        val txs = listOf(tx("t1", 60, now.toLocalDate()))
        val s = Snapshot(households = listOf(custom), budgets = listOf(budget()), transactions = txs)
        assertEquals(1, plan(s, now).titled("Budgetwarnung").size)
        assertTrue(plan(s.copy(budgets = listOf(budget().copy(isArchived = true))), now).titled("Budgetwarnung").isEmpty())
        assertTrue(plan(s.copy(budgets = listOf(budget(limit = 0))), now).titled("Budgetwarnung").isEmpty())
    }

    @Test fun budgetWarningCountsOnlyThisMonth() {
        val now = at(2026, 12, 10)
        val s = Snapshot(households = listOf(area), budgets = listOf(budget()), transactions = listOf(tx("t1", 500, LocalDate.of(2026, 11, 30))))
        assertTrue(plan(s, now).titled("Budgetwarnung").isEmpty())
    }

    // MARK: Sparbeitrag

    @Test fun savingsContributionAt9OnBookingDay() {
        val now = at(2026, 12, 2)
        val s = Snapshot(households = listOf(area), goals = listOf(goal(target = null, automatic = true, amount = 50)))
        val items = plan(s, now).titled("Sparbeitrag steht an")
        assertEquals(at(2026, 12, 10, 9), items.first().at)
        assertEquals("Der Sparbeitrag für Urlaub wird heute gebucht.", items.first().body)
        assertEquals(12, items.size) // 10.12.2026 bis 10.11.2027 liegt innerhalb eines Jahres
    }

    @Test fun savingsContributionSkipsBookedAndOffAndPastNine() {
        val booked = tx("t", 50, LocalDate.of(2026, 12, 10), goalId = "g1", goalDay = LocalDate.of(2026, 12, 10))
        val s = Snapshot(households = listOf(area), goals = listOf(goal(automatic = true, amount = 50)), transactions = listOf(booked))
        assertEquals(at(2027, 1, 10, 9), plan(s, at(2026, 12, 2)).titled("Sparbeitrag steht an").first().at)
        assertTrue(plan(s, at(2026, 12, 2), all.copy(savingsContribution = false)).titled("Sparbeitrag steht an").isEmpty())
        // Am Buchungstag nach 9 Uhr gibt es nichts mehr für heute.
        val fresh = s.copy(transactions = emptyList())
        assertEquals(at(2027, 1, 10, 9), plan(fresh, at(2026, 12, 10, 9)).titled("Sparbeitrag steht an").first().at)
        assertEquals(at(2026, 12, 10, 9), plan(fresh, at(2026, 12, 10, 8)).titled("Sparbeitrag steht an").first().at)
        assertTrue(plan(fresh.copy(goals = listOf(goal(automatic = false, amount = 50))), at(2026, 12, 2)).titled("Sparbeitrag steht an").isEmpty())
        assertTrue(plan(fresh.copy(goals = listOf(goal(automatic = true, amount = 50, archived = true))), at(2026, 12, 2)).titled("Sparbeitrag steht an").isEmpty())
        assertEquals("Ein automatischer Sparbeitrag wird heute gebucht.",
            plan(fresh.copy(goals = listOf(goal(automatic = true, amount = 50, name = ""))), at(2026, 12, 2)).titled("Sparbeitrag steht an").first().body)
    }

    @Test fun savingsContributionCappedAt60() {
        val daily = goal(automatic = true, amount = 1, frequency = Frequency.DAILY, anchor = LocalDate.of(2026, 1, 1))
        val items = plan(Snapshot(households = listOf(area), goals = listOf(daily)), at(2026, 12, 2)).titled("Sparbeitrag steht an")
        assertEquals(60, items.size)
        assertEquals(at(2026, 12, 3, 9), items.first().at)
    }

    @Test fun savingsReminderIgnoresDatesPassedWhileTheGoalWasFull() {
        // Voll seit dem 1. Juni, am 1. Dezember ausgezahlt: Die Termine dazwischen zählen nicht auf den Rest.
        val full = goal(target = 200, saved = 200, automatic = true, amount = 50, anchor = LocalDate.of(2026, 6, 10))
        val paid = Contribution("aus", "h", "g1", BigDecimal(-200), LocalDate.of(2026, 12, 1).atStartOfDay(zone).toInstant(), "", false)
        val s = Snapshot(households = listOf(area), goals = listOf(full.copy(contributions = full.contributions + paid)))
        val items = plan(s, at(2026, 12, 2)).titled("Sparbeitrag steht an")
        assertEquals((0L..3L).map { at(2026, 12, 10, 9).plusMonths(it) }, items.map { it.at })
    }

    @Test fun savingsReminderStopsAtTheTarget() {
        val now = at(2026, 12, 2)
        fun reminders(target: Int?, saved: Int) = plan(
            Snapshot(households = listOf(area), goals = listOf(goal(target = target, saved = saved, automatic = true, amount = 50, anchor = LocalDate.of(2026, 12, 10)))), now,
        ).titled("Sparbeitrag steht an")
        // Gedeckt: keine Meldung mehr.
        assertTrue(reminders(100, 100).isEmpty())
        // Es fehlen 40: der letzte Beitrag deckt den Rest, danach nichts mehr.
        assertEquals(1, reminders(100, 60).size)
        // Ohne Zielbetrag läuft die Rücklage weiter.
        assertTrue(reminders(null, 100).size > 5)
    }

    // MARK: Sparziel erreicht

    @Test fun goalReachedOncePerGoal() {
        val now = at(2026, 12, 2)
        val s = Snapshot(households = listOf(area), goals = listOf(goal(target = 100, saved = 100)))
        val item = plan(s, now).titled("Sparziel erreicht").single()
        assertEquals("Du hast dein Sparziel Urlaub erreicht.", item.body)
        assertTrue(plan(s, now, done = setOf(item.onceKey!!)).titled("Sparziel erreicht").isEmpty())
        assertTrue(plan(s.copy(goals = listOf(goal(target = 100, saved = 99))), now).titled("Sparziel erreicht").isEmpty())
        assertTrue(plan(s.copy(goals = listOf(goal(target = null, saved = 100))), now).titled("Sparziel erreicht").isEmpty())
        assertTrue(plan(s.copy(goals = listOf(goal(target = 100, saved = 100, archived = true))), now).titled("Sparziel erreicht").isEmpty())
    }

    // MARK: Monatsüberblick

    @Test fun monthlySummaryOnlyOnFirstWithTransactions() {
        val txs = listOf(
            tx("a", 40, LocalDate.of(2026, 11, 5)),
            tx("b", 10, LocalDate.of(2026, 11, 20)),
            tx("c", 200, LocalDate.of(2026, 11, 21), type = TransactionType.INCOME),
        )
        val s = Snapshot(households = listOf(area), transactions = txs)
        val item = plan(s, at(2026, 12, 1, 12)).titled("Dein Monatsüberblick").single()
        assertEquals(
            "Letzten Monat: Ausgaben ${NotificationPlanner.money(BigDecimal(50))}, Einnahmen ${NotificationPlanner.money(BigDecimal(200))}.",
            item.body,
        )
        assertTrue(plan(s, at(2026, 12, 2)).titled("Dein Monatsüberblick").isEmpty())
        assertTrue(plan(s.copy(transactions = emptyList()), at(2026, 12, 1)).titled("Dein Monatsüberblick").isEmpty())
        assertTrue(plan(s, at(2026, 12, 1), done = setOf(item.onceKey!!)).titled("Dein Monatsüberblick").isEmpty())
        // Am Januar ersten ist der Vormonat der Dezember des Vorjahres.
        val dec = Snapshot(households = listOf(area), transactions = listOf(tx("d", 5, LocalDate.of(2026, 12, 31))))
        assertEquals(1, plan(dec, at(2027, 1, 1)).titled("Dein Monatsüberblick").size)
    }

    @Test fun monthlySummaryDeferredByQuietHours() {
        val s = Snapshot(households = listOf(area), transactions = listOf(tx("a", 40, LocalDate.of(2026, 11, 5))))
        assertEquals(at(2026, 12, 2, 7), plan(s, at(2026, 12, 1, 23)).titled("Dein Monatsüberblick").single().at)
    }

    // MARK: Prognose

    @Test fun forecastRiskOnlyForProAndOffTrack() {
        val now = at(2026, 12, 2)
        // 100 gespart, 1000 Ziel bis Januar, Rate 100/Monat: bis Januar nicht erreichbar.
        val risky = goal(target = 1000, targetDate = LocalDate.of(2027, 1, 31), saved = 100)
        val s = Snapshot(households = listOf(area), goals = listOf(risky))
        val item = plan(s, now).titled("Sparziel-Prognose prüfen").single()
        assertEquals("Urlaub wird voraussichtlich nicht rechtzeitig erreicht.", item.body)
        assertTrue(plan(s, now, pro = false).titled("Sparziel-Prognose prüfen").isEmpty())
        assertTrue(plan(s, now, all.copy(forecastRisk = false)).titled("Sparziel-Prognose prüfen").isEmpty())
        assertTrue(plan(s, now, done = setOf(item.onceKey!!)).titled("Sparziel-Prognose prüfen").isEmpty())
        // Ohne Zieldatum oder mit unbekannter Rate keine Meldung.
        assertTrue(plan(s.copy(goals = listOf(goal(target = 1000, saved = 100))), now).titled("Sparziel-Prognose prüfen").isEmpty())
        assertTrue(plan(s.copy(goals = listOf(goal(target = 1000, targetDate = LocalDate.of(2027, 1, 31)))), now).titled("Sparziel-Prognose prüfen").isEmpty())
        // Rechtzeitig.
        assertTrue(plan(s.copy(goals = listOf(goal(target = 1000, targetDate = LocalDate.of(2030, 1, 1), saved = 100))), now).titled("Sparziel-Prognose prüfen").isEmpty())
    }

    // MARK: Fixkosten

    @Test fun overdueFixedCostOncePerOccurrence() {
        val now = at(2026, 12, 20)
        val s = Snapshot(households = listOf(area), fixedCosts = listOf(cost(anchor = LocalDate.of(2026, 11, 15))))
        // 15.11. und 15.12. ergeben eine gebündelte Meldung.
        val items = plan(s, now).titled("Fixkosten überfällig")
        assertEquals(listOf("2 manuelle Fixkostenbuchungen sind noch offen."), items.map { it.body })
        val booked = tx("t", 500, LocalDate.of(2026, 11, 15), fixedCostId = "c1", fixedDay = LocalDate.of(2026, 11, 15))
        assertEquals(listOf("Miete ist noch nicht gebucht."), plan(s.copy(transactions = listOf(booked)), now).titled("Fixkosten überfällig").map { it.body })
        assertTrue(plan(s, now, done = items.flatMap { it.allKeys }.toSet()).titled("Fixkosten überfällig").isEmpty())
        // Heute fällige zählen noch nicht als überfällig.
        assertTrue(plan(s, at(2026, 12, 15)).titled("Fixkosten überfällig").size == 1)
    }

    @Test fun overdueSkipsAutomaticReminderOffAndSkipped() {
        val now = at(2026, 12, 20)
        val base = Snapshot(households = listOf(area))
        assertTrue(plan(base.copy(fixedCosts = listOf(cost(automatic = true))), now).titled("Fixkosten überfällig").isEmpty())
        assertTrue(plan(base.copy(fixedCosts = listOf(cost(reminder = false))), now).titled("Fixkosten überfällig").isEmpty())
        assertTrue(plan(base.copy(fixedCosts = listOf(cost(anchor = LocalDate.of(2026, 12, 1), skipped = "2026-12-01"))), now).titled("Fixkosten überfällig").isEmpty())
        assertTrue(plan(base.copy(fixedCosts = listOf(cost())), now, all.copy(overdueFixedCost = false)).titled("Fixkosten überfällig").isEmpty())
    }

    @Test fun fixedCostDueAt9ForManualWithReminder() {
        val now = at(2026, 12, 2)
        val s = Snapshot(households = listOf(area), fixedCosts = listOf(cost()))
        val items = plan(s, now).titled("Fixkosten fällig")
        assertEquals(at(2026, 12, 15, 9), items.first().at)
        assertEquals("Miete ist heute fällig.", items.first().body)
        assertEquals(12, items.size)
        assertTrue(plan(s.copy(fixedCosts = listOf(cost(automatic = true))), now).titled("Fixkosten fällig").isEmpty())
        assertTrue(plan(s.copy(fixedCosts = listOf(cost(reminder = false))), now).titled("Fixkosten fällig").isEmpty())
        assertTrue(plan(s.copy(fixedCosts = listOf(cost(paused = true))), now).titled("Fixkosten fällig").isEmpty())
        // Ohne den Schalter "Überfällige Fixkosten" bleibt die Erinnerung (eigene Steuerung je Regel).
        assertEquals(12, plan(s, now, NotifyConfig(overdueFixedCost = false)).titled("Fixkosten fällig").size)
    }

    @Test fun fixedCostDueSkipsBookedAndPastNine() {
        val booked = tx("t", 500, LocalDate.of(2026, 12, 15), fixedCostId = "c1", fixedDay = LocalDate.of(2026, 12, 15))
        val s = Snapshot(households = listOf(area), fixedCosts = listOf(cost()), transactions = listOf(booked))
        assertEquals(at(2027, 1, 15, 9), plan(s, at(2026, 12, 2)).titled("Fixkosten fällig").first().at)
        val fresh = s.copy(transactions = emptyList())
        assertEquals(at(2027, 1, 15, 9), plan(fresh, at(2026, 12, 15, 9)).titled("Fixkosten fällig").first().at)
        assertEquals("Eine manuelle Fixkostenbuchung ist heute fällig.",
            plan(fresh.copy(fixedCosts = listOf(cost(title = ""))), at(2026, 12, 2)).titled("Fixkosten fällig").first().body)
    }

    @Test fun fixedCostDueCappedAt60() {
        val daily = cost().copy(frequency = Frequency.DAILY, anchorDate = LocalDate.of(2026, 1, 1))
        val items = plan(Snapshot(households = listOf(area), fixedCosts = listOf(daily)), at(2026, 12, 2)).titled("Fixkosten fällig")
        assertEquals(60, items.size)
    }

    // MARK: Ungewöhnliche Ausgabe

    /** Zehn Ausgaben im Vormonat, je `amount`. */
    private fun history(amount: Int, count: Int = 10) = (1..count).map { tx("h$it", amount, LocalDate.of(2026, 11, it)) }

    private fun fresh(now: LocalDateTime) = now.minusHours(2).atZone(zone).toInstant()

    @Test fun unusualExpenseThreshold() {
        val now = at(2026, 12, 10)
        val today = now.toLocalDate()
        // Schnitt 30, 90-%-Perzentil 30: Schwelle 60.
        val s = Snapshot(
            households = listOf(area),
            transactions = history(30) + tx("big", 61, today, title = "Fernseher", createdAt = fresh(now)) + tx("small", 60, today, createdAt = fresh(now)),
        )
        val item = plan(s, now).titled("Ungewöhnlich hohe Ausgabe").single()
        assertEquals("Fernseher ist deutlich höher als deine üblichen Ausgaben.", item.body)
        assertTrue(plan(s, now, done = setOf(item.onceKey!!)).titled("Ungewöhnlich hohe Ausgabe").isEmpty())
    }

    @Test fun unusualExpenseWithoutCreatedAtOnlyCountsWhenBookedRecently() {
        // Nach dem Abgleich kennt eine Buchung kein Anlegedatum: Dann entscheidet der Buchungstag.
        val now = at(2026, 12, 20)
        val old = tx("old", 500, LocalDate.of(2026, 12, 2), title = "Alt")
        val recent = tx("new", 500, now.toLocalDate(), title = "Neu")
        val s = Snapshot(households = listOf(area), transactions = history(30) + old + recent)
        assertEquals(listOf("unusual-expense-new"), plan(s, now).titled("Ungewöhnlich hohe Ausgabe").map { it.id })
    }

    @Test fun unusualExpenseNeedsTenEarlierExpenses() {
        val now = at(2026, 12, 10)
        val today = now.toLocalDate()
        val big = tx("big", 900, today, createdAt = fresh(now))
        assertTrue(plan(Snapshot(households = listOf(area), transactions = history(30, 9) + big), now).titled("Ungewöhnlich hohe Ausgabe").isEmpty())
        assertEquals(1, plan(Snapshot(households = listOf(area), transactions = history(30, 10) + big), now).titled("Ungewöhnlich hohe Ausgabe").size)
        // Älter als sechs Monate zählt nicht zur Vorgeschichte.
        val old = (1..10).map { tx("o$it", 30, LocalDate.of(2026, 5, it)) }
        assertTrue(plan(Snapshot(households = listOf(area), transactions = old + big), now).titled("Ungewöhnlich hohe Ausgabe").isEmpty())
    }

    @Test fun unusualExpenseUsesDoubleAverageOrPercentile() {
        val now = at(2026, 12, 10)
        val today = now.toLocalDate()
        // Schnitt 200 -> Schwelle 400.
        val s = Snapshot(households = listOf(area), transactions = history(200) + tx("a", 400, today, createdAt = fresh(now)) + tx("b", 401, today, createdAt = fresh(now)))
        assertEquals(listOf("unusual-expense-b"), plan(s, now).titled("Ungewöhnlich hohe Ausgabe").map { it.id })
        // Neun Kleine und ein Ausreißer: Schnitt 28, Perzentil (Index 9) 190 liegt über 2 × Schnitt.
        val skewed = (1..9).map { tx("k$it", 10, LocalDate.of(2026, 11, it)) } + tx("x", 190, LocalDate.of(2026, 11, 20))
        val s2 = Snapshot(households = listOf(area), transactions = skewed + tx("a", 190, today, createdAt = fresh(now)) + tx("b", 191, today, createdAt = fresh(now)))
        assertEquals(listOf("unusual-expense-b"), plan(s2, now).titled("Ungewöhnlich hohe Ausgabe").map { it.id })
    }

    @Test fun unusualExpenseOnlyForNewBookings() {
        val now = at(2026, 12, 10)
        val today = now.toLocalDate()
        val old = now.minusDays(4).atZone(zone).toInstant()
        val recent = now.minusDays(2).atZone(zone).toInstant()
        val s = Snapshot(
            households = listOf(area),
            transactions = history(30) + tx("old", 900, today, createdAt = old) + tx("new", 900, today, createdAt = recent) + tx("local", 900, today),
        )
        val item = plan(s, now).titled("Ungewöhnlich hohe Ausgabe").single()
        assertEquals("2 Ausgaben sind deutlich höher als deine üblichen Ausgaben.", item.body)
        assertEquals(setOf("unusual-expense.new", "unusual-expense.local"), item.allKeys.toSet())
    }

    @Test fun unusualExpenseIgnoresFixedCostsSavingsIncomeAndOtherMonths() {
        val now = at(2026, 12, 10)
        val today = now.toLocalDate()
        val s = Snapshot(
            households = listOf(area),
            transactions = history(30) + listOf(
                tx("f", 900, today, fixedCostId = "c1"), tx("g", 900, today, goalId = "g1"),
                tx("i", 900, today, type = TransactionType.INCOME), tx("o", 900, LocalDate.of(2026, 11, 30)),
            ),
        )
        assertTrue(plan(s, now).titled("Ungewöhnlich hohe Ausgabe").isEmpty())
        assertTrue(plan(s.copy(transactions = s.transactions + tx("x", 900, today)), now, NotifyConfig()).titled("Ungewöhnlich hohe Ausgabe").isEmpty())
    }

    // MARK: Tagesüberblick

    @Test fun dailyDigestAt18() {
        val now = at(2026, 12, 2, 12)
        val s = Snapshot(households = listOf(area), transactions = listOf(tx("a", 10, now.toLocalDate()), tx("b", 5, now.toLocalDate(), type = TransactionType.INCOME)))
        val item = plan(s, now).titled("Dein Tagesüberblick").single()
        assertEquals(at(2026, 12, 2, 18), item.at)
        assertEquals("Heute: 2 Buchungen, Ausgaben ${NotificationPlanner.money(BigDecimal(10))}.", item.body)
        assertTrue(plan(s, at(2026, 12, 2, 19)).titled("Dein Tagesüberblick").isEmpty())
        assertTrue(plan(s.copy(transactions = emptyList()), now).titled("Dein Tagesüberblick").isEmpty())
        assertTrue(plan(s, now, NotifyConfig()).titled("Dein Tagesüberblick").isEmpty())
    }

    // MARK: Ruhezeiten für alle Arten

    @Test fun quietHoursApplyToEveryKind() {
        // Ruhezeit 8 bis 12: die 9-Uhr-Erinnerungen warten bis 12 Uhr.
        val c = all.copy(quietStart = 8, quietEnd = 12)
        val now = at(2026, 12, 2, 6)
        val s = Snapshot(
            households = listOf(area), fixedCosts = listOf(cost()),
            goals = listOf(goal(target = null, automatic = true, amount = 50, anchor = LocalDate.of(2026, 12, 10))),
        )
        assertEquals(at(2026, 12, 15, 12), plan(s, now, c).titled("Fixkosten fällig").first().at)
        assertEquals(at(2026, 12, 10, 12), plan(s, now, c).titled("Sparbeitrag steht an").first().at)
        assertEquals(at(2027, 1, 1, 12), plan(Snapshot(), now, c).titled("Neuer Monat, neues Budget").single().at)
        // Ohne Ruhezeiten bleibt es bei 9 Uhr.
        assertEquals(at(2026, 12, 15, 9), plan(s, now, c.copy(quietEnabled = false)).titled("Fixkosten fällig").first().at)
        // Tagesüberblick um 18 Uhr in einer Ruhezeit 17 bis 20: 20 Uhr.
        val digest = Snapshot(households = listOf(area), transactions = listOf(tx("a", 10, now.toLocalDate())))
        assertEquals(at(2026, 12, 2, 20), plan(digest, at(2026, 12, 2, 12), all.copy(quietStart = 17, quietEnd = 20)).titled("Dein Tagesüberblick").single().at)
    }

    // MARK: Tagesüberblick nach 18 Uhr, Rückerstattungen

    @Test fun dailyDigestIsDroppedAfterSixAndWhenQuietHoursPushItToTomorrow() {
        val day = at(2026, 12, 2).toLocalDate()
        val s = Snapshot(households = listOf(area), transactions = listOf(tx("a", 10, day)))
        assertTrue(plan(s, at(2026, 12, 2, 18)).titled("Dein Tagesüberblick").isEmpty())
        assertTrue(plan(s, at(2026, 12, 2, 19)).titled("Dein Tagesüberblick").isEmpty())
        // Ruhezeit 17 bis 7 schiebt 18 Uhr auf morgen früh: entfällt für heute.
        assertTrue(plan(s, at(2026, 12, 2, 12), all.copy(quietStart = 17, quietEnd = 7)).titled("Dein Tagesüberblick").isEmpty())
    }

    @Test fun summariesSubtractRefunds() {
        val day = LocalDate.of(2026, 12, 2)
        val s = Snapshot(
            households = listOf(area),
            transactions = listOf(tx("a", 50, day), tx("r", 20, day, type = TransactionType.REFUND)),
        )
        assertEquals("Heute: 2 Buchungen, Ausgaben ${NotificationPlanner.money(BigDecimal(30))}.", plan(s, at(2026, 12, 2, 12)).titled("Dein Tagesüberblick").single().body)
        // Mehr Rückerstattungen als Ausgaben: nicht unter 0.
        val more = s.copy(transactions = listOf(tx("a", 10, day), tx("r", 20, day, type = TransactionType.REFUND)))
        assertEquals("Heute: 2 Buchungen, Ausgaben ${NotificationPlanner.money(BigDecimal.ZERO)}.", plan(more, at(2026, 12, 2, 12)).titled("Dein Tagesüberblick").single().body)
        val november = LocalDate.of(2026, 11, 5)
        val month = Snapshot(households = listOf(area), transactions = listOf(tx("a", 50, november), tx("r", 20, november, type = TransactionType.REFUND)))
        assertEquals(
            "Letzten Monat: Ausgaben ${NotificationPlanner.money(BigDecimal(30))}, Einnahmen ${NotificationPlanner.money(BigDecimal.ZERO)}.",
            plan(month, at(2026, 12, 1, 12)).titled("Dein Monatsüberblick").single().body,
        )
    }

    // MARK: Pause

    @Test fun pausedFixedCostKeepsRemindersAfterThePause() {
        val now = at(2026, 12, 2)
        val paused = cost(paused = true).copy(pauseUntil = LocalDate.of(2027, 2, 10))
        val items = plan(Snapshot(households = listOf(area), fixedCosts = listOf(paused)), now).titled("Fixkosten fällig")
        // 15.12., 15.1. und 15.2. liegen in der Pause (bis 10.2.): erst der 15.2. ist wieder dran.
        assertEquals(at(2027, 2, 15, 9), items.first().at)
        val dueAfter = items.map { it.at.toLocalDate() }
        assertFalse(LocalDate.of(2027, 1, 15) in dueAfter)
        assertTrue(items.size >= 9)
    }



    @Test fun defaultsMatchIos() {
        val d = NotifyConfig()
        assertEquals(listOf(true, false, true, true, true, false, false, true, false, false, false), d.toggles)
        // Die Abgleich-Schalter zählen nie mit (wie die 4 auf iOS), angemeldet oder nicht.
        assertEquals("4 aktiv", d.summary)
        assertEquals("Aus", NotifyConfig(false, false, false, false, false, false, false, false, false, false, false).summary)
        assertTrue(d.quietEnabled)
        assertEquals(22, d.quietStart)
        assertEquals(7, d.quietEnd)
    }

    @Test fun emptyDataPlansOnlyMonthlyReminder() {
        val items = plan(Snapshot(), at(2026, 12, 2))
        assertEquals(listOf("Neuer Monat, neues Budget"), items.map { it.title })
        assertNull(items.single().onceKey)
        assertFalse(items.isEmpty())
    }

    // MARK: Bündeln (iOS AppNotificationScheduler)

    @Test fun severalBudgetWarningsGiveOneNotificationThatCoversEveryKey() {
        val now = at(2026, 12, 10)
        val day = now.toLocalDate()
        val s = Snapshot(
            households = listOf(area),
            budgets = listOf(budget(id = "b1", name = "Essen"), budget(id = "b2", name = "Wohnen"), budget(id = "b3", name = "Auto")),
            transactions = listOf(tx("t1", 80, day, budgetId = "b1"), tx("t2", 80, day, budgetId = "b2"), tx("t3", 80, day, budgetId = "b3")),
        )
        val item = plan(s, now).titled("Budgetwarnung").single()
        assertEquals("Essen, Wohnen und Auto haben ihre Warnschwelle erreicht.", item.body)
        assertEquals(3, item.allKeys.size)
        // Nach dem Zeigen kommt keine der drei Warnungen wieder.
        assertTrue(plan(s, now, done = item.allKeys.toSet()).titled("Budgetwarnung").isEmpty())
    }

    @Test fun namesAreListedLikeInIos() {
        assertEquals("A", NotificationPlanner.listed(listOf("A")))
        assertEquals("A und B", NotificationPlanner.listed(listOf("A", "B")))
        assertEquals("A, B und C", NotificationPlanner.listed(listOf("A", "B", "C")))
    }

    @Test fun bookingCountUsesTheSingular() {
        assertEquals("1 Buchung", NotificationPlanner.bookingCount(1))
        assertEquals("3 Buchungen", NotificationPlanner.bookingCount(3))
    }

    /** Eine Buchung am Ersten um 00:00 gehört nicht in die Zusammenfassung des Vormonats (#492). */
    @Test fun aBookingAtMidnightOfTheFirstIsNotInTheLastMonthsSummary() {
        val booking = tx("t", 20, LocalDate.of(2026, 12, 1)).copy(
            bookedAt = LocalDate.of(2026, 12, 1).atStartOfDay(zone).toInstant(),
        )
        val s = Snapshot(households = listOf(area), transactions = listOf(booking))
        assertTrue(plan(s, at(2026, 12, 1, 12)).titled("Dein Monatsüberblick").isEmpty())
    }

    // MARK: Ruhezeit um 9 Uhr

    private val late = all.copy(quietStart = 22, quietEnd = 10)

    private fun reminded(c: NotifyConfig, now: LocalDateTime) = plan(
        Snapshot(
            households = listOf(area), fixedCosts = listOf(cost()),
            goals = listOf(goal(target = null, automatic = true, amount = 50, anchor = LocalDate.of(2026, 12, 15))),
        ),
        now, c,
    ).filter { it.at.toLocalDate() == now.toLocalDate() && (it.id.startsWith("fixed-cost-due") || it.id.startsWith("savings-contribution")) }

    @Test fun remindersWaitingForTheEndOfTheQuietHoursStayPlanned() {
        assertEquals(listOf(at(2026, 12, 15, 10), at(2026, 12, 15, 10)), reminded(late, at(2026, 12, 15, 9, 30)).map { it.at })
        // Danach sind sie gezeigt.
        assertTrue(reminded(late, at(2026, 12, 15, 10, 30)).isEmpty())
    }

    @Test fun theMonthStartWaitingForTheEndOfTheQuietHoursStaysPlanned() {
        assertEquals(at(2026, 12, 1, 10), plan(Snapshot(), at(2026, 12, 1, 9, 30), late).titled("Neuer Monat, neues Budget").single().at)
        assertEquals(at(2027, 1, 1, 10), plan(Snapshot(), at(2026, 12, 1, 10, 30), late).titled("Neuer Monat, neues Budget").single().at)
    }

    @Test fun aReminderPushedToTheNextMorningStaysPlanned() {
        val c = all.copy(quietStart = 8, quietEnd = 7)
        val s = Snapshot(households = listOf(area), fixedCosts = listOf(cost()))
        assertEquals(at(2026, 12, 16, 7), plan(s, at(2026, 12, 16, 6), c).titled("Fixkosten fällig").first().at)
        assertEquals(at(2027, 1, 2, 7), plan(Snapshot(), at(2027, 1, 2, 6), c).titled("Neuer Monat, neues Budget").single().at)
    }

    // MARK: Währungen

    private val yen = Household("y", "Japan", "person.fill", "#000000", 1, false, BigDecimal.ZERO, 70, 100, currency = "JPY")

    private fun history(household: String, amount: Int, count: Int) =
        (1..count).map { tx("$household$it", amount, LocalDate.of(2026, 10, it), budgetId = null).copy(householdId = household) }

    private fun unusual(history: List<Tx>, vararg recent: Tx): List<String> {
        val s = Snapshot(households = listOf(area, yen), transactions = history + recent)
        return plan(s, at(2026, 12, 4)).titled("Ungewöhnlich hohe Ausgabe").flatMap { it.allKeys }
    }

    private fun spent(id: String, household: String, amount: Int) =
        tx(id, amount, LocalDate.of(2026, 12, 4), budgetId = null).copy(householdId = household)

    @Test fun unusualExpensesCompareWithinOneCurrency() {
        val both = history("h", 10, 10) + history("y", 1000, 10)
        assertTrue(unusual(both, spent("a", "y", 1100)).isEmpty())
        assertEquals(listOf("unusual-expense.b"), unusual(both, spent("b", "h", 50)))
        assertEquals(listOf("unusual-expense.c", "unusual-expense.d"), unusual(both, spent("c", "y", 9000), spent("d", "h", 30)))
    }

    @Test fun aCurrencyWithTooLittleHistoryDoesNotWarn() {
        assertTrue(unusual(history("h", 10, 10) + history("y", 1000, 9), spent("a", "y", 9000)).isEmpty())
    }
}
