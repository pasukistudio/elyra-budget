package de.pasukistudio.elyrabudget.notify

import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.Currencies
import de.pasukistudio.elyrabudget.data.CurrencyTotals
import de.pasukistudio.elyrabudget.data.DeterministicId
import de.pasukistudio.elyrabudget.data.Recurrence
import de.pasukistudio.elyrabudget.data.SavingsPlan
import de.pasukistudio.elyrabudget.data.Skipped
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.Tx
import de.pasukistudio.elyrabudget.data.plannedPayments
import androidx.annotation.StringRes
import java.math.BigDecimal
import java.math.RoundingMode
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.YearMonth

/** Die Kanäle, entsprechend den Threads der iOS-App. */
enum class Channel(val id: String, @StringRes private val titleRes: Int, @StringRes private val descriptionRes: Int) {
    BUDGET("budget", R.string.system_channel_budget, R.string.system_channel_budget_desc),
    SAVINGS("savings", R.string.system_channel_savings, R.string.system_channel_savings_desc),
    FIXED_COSTS("fixed-costs", R.string.system_channel_fixed_costs, R.string.system_channel_fixed_costs_desc),
    SUMMARY("summary", R.string.system_channel_summary, R.string.system_channel_summary_desc),
    TRANSACTIONS("transactions", R.string.system_channel_transactions, R.string.system_channel_transactions_desc),
    BOOKINGS("bookings", R.string.system_channel_bookings, R.string.system_channel_bookings_desc),
    SYNC("sync", R.string.system_channel_sync, R.string.system_channel_sync_desc),
    ;

    /** Name und Beschreibung folgen der Sprache des Geräts. */
    val title: String get() = Texts.s(titleRes)
    val description: String get() = Texts.s(descriptionRes)
}

/** Die Schalter der Benachrichtigungen, mit den Vorgaben der iOS-App. */
data class NotifyConfig(
    val budget: Boolean = true,
    val savingsContribution: Boolean = false,
    val syncError: Boolean = true,
    val goalCompletion: Boolean = true,
    val bookingFailure: Boolean = true,
    val monthlySummary: Boolean = false,
    val forecastRisk: Boolean = false,
    val overdueFixedCost: Boolean = true,
    val syncRecovery: Boolean = false,
    val unusualExpense: Boolean = false,
    val dailyDigest: Boolean = false,
    val quietEnabled: Boolean = true,
    val quietStart: Int = 22,
    val quietEnd: Int = 7,
    /** Die Währung der Einstellungen; Mitteilungen laufen auch ohne Oberfläche. */
    val currency: String = Currencies.DEFAULT,
) {
    /** In der Reihenfolge der Liste, wie `notificationSummary` in der iOS-App. */
    val toggles: List<Boolean>
        get() = listOf(
            budget, savingsContribution, syncError, goalCompletion, bookingFailure, monthlySummary,
            forecastRisk, overdueFixedCost, syncRecovery, unusualExpense, dailyDigest,
        )

    /** Wie iOS zählen die beiden Abgleich-Schalter nicht mit, sonst springt die Zahl beim Anmelden. */
    val activeCount: Int get() = toggles.count { it } - listOf(syncError, syncRecovery).count { it }
    val summary: String get() = if (activeCount == 0) Texts.s(R.string.system_notify_off) else Texts.s(R.string.system_notify_active_count, activeCount)
}

/**
 * Eine Benachrichtigung, die zu `at` erscheinen soll. `onceKey` verhindert eine Wiederholung,
 * sobald sie gezeigt wurde; `repeatsMonthly` plant nach dem Zeigen den nächsten Monatsersten.
 */
data class PlannedNotification(
    val id: String,
    val channel: Channel,
    val title: String,
    val body: String,
    val at: LocalDateTime,
    val onceKey: String? = null,
    val repeatsMonthly: Boolean = false,
    /** Weitere Schlüssel, die mit dieser gebündelten Meldung als gezeigt gelten (iOS `coveredKeys`). */
    val coveredKeys: List<String> = emptyList(),
) {
    /** Alle Schlüssel, die nach dem Zeigen vermerkt werden. */
    val allKeys: List<String> get() = listOfNotNull(onceKey) + coveredKeys.filter { it != onceKey }
}

/**
 * Welche Benachrichtigungen zu einem Stand existieren sollen. Rein rechnend: die Regeln
 * von `AppNotificationScheduler` und `FixedCostNotificationScheduler` der iOS-App.
 */
object NotificationPlanner {
    const val REMINDER_HOUR = 9
    const val DIGEST_HOUR = 18
    const val MAX_SCHEDULED = 60

    fun dayKey(date: LocalDate) = "${date.year}-${date.monthValue}-${date.dayOfMonth}"

    /** „A“, „A und B“, „A, B und C“ wie `NotificationPlanning.listed` in iOS. */
    fun listed(names: List<String>): String = when {
        names.isEmpty() -> ""
        names.size == 1 -> names.single()
        names.size == 2 -> Texts.s(R.string.system_list_two, names[0], names[1])
        else -> Texts.s(R.string.system_list_many, names.dropLast(1).joinToString(", "), names.last())
    }

    /** „1 Buchung“ oder „n Buchungen“ wie `bookingCount` in iOS. */
    fun bookingCount(count: Int) = Texts.n(R.plurals.system_bookings_count, count)

    fun money(value: BigDecimal, currency: String = Currencies.DEFAULT): String = Currencies.format(value, currency)

    /** Ruhezeiten: Sofortige Meldungen warten bis zum Ende der Ruhezeit. */
    fun deliveryTime(now: LocalDateTime, config: NotifyConfig): LocalDateTime {
        if (!config.quietEnabled) return now
        val start = config.quietStart
        val end = config.quietEnd
        val hour = now.hour
        val quiet = when {
            start == end -> false
            start > end -> hour >= start || hour < end
            else -> hour in start until end
        }
        if (!quiet) return now
        val quietEnd = now.toLocalDate().atTime(end, 0)
        return if (quietEnd > now) quietEnd else quietEnd.plusDays(1)
    }

    /** Eine Meldung für jetzt, nach den Ruhezeiten. */
    fun immediate(
        id: String, channel: Channel, title: String, body: String, config: NotifyConfig, now: LocalDateTime,
        onceKey: String? = null,
    ) = PlannedNotification(id, channel, title, body, deliveryTime(now, config), onceKey)

    /**
     * Wann nach `now` das nächste Mal zum Monatsanfang erinnert wird: am Ersten um 9 Uhr, in den Ruhezeiten erst an
     * deren Ende. Eine Erinnerung, die auf das Ende der Ruhezeit wartet, bleibt die nächste.
     */
    fun nextMonthReminder(now: LocalDateTime, config: NotifyConfig): LocalDateTime {
        val thisMonth = now.toLocalDate().withDayOfMonth(1).atTime(REMINDER_HOUR, 0)
        val delivery = deliveryTime(thisMonth, config)
        return if (delivery > now) delivery else deliveryTime(thisMonth.plusMonths(1), config)
    }

    fun plan(
        snapshot: Snapshot,
        config: NotifyConfig,
        isPro: Boolean,
        now: LocalDateTime,
        isDone: (String) -> Boolean = { false },
    ): List<PlannedNotification> {
        val result = mutableListOf<PlannedNotification>()
        result += fixedCostDue(snapshot, config, now)
        if (config.budget) {
            result += monthlyBudgetReminder(config, now)
            result += budgetWarnings(snapshot, config, now, isDone)
        }
        if (config.savingsContribution) result += savingsContributions(snapshot, config, now)
        if (config.goalCompletion) result += completedGoals(snapshot, config, now, isDone)
        if (config.monthlySummary) result += monthlySummary(snapshot, config, now, isDone)
        if (isPro && config.forecastRisk) result += forecastRisks(snapshot, config, now, isDone)
        if (config.overdueFixedCost) result += overdueFixedCosts(snapshot, config, now, isDone)
        if (config.unusualExpense) result += unusualExpenses(snapshot, config, now, isDone)
        if (config.dailyDigest) result += dailyDigest(snapshot, config, now)
        return result
    }

    // MARK: - Regeln

    private fun monthlyBudgetReminder(config: NotifyConfig, now: LocalDateTime) = listOf(
        PlannedNotification(
            "monthly-budget-reminder-recurring", Channel.BUDGET, Texts.s(R.string.system_notify_month_title),
            Texts.s(R.string.system_notify_month_body), nextMonthReminder(now, config),
            repeatsMonthly = true,
        ),
    )

    /** Eine Warnung je Budget, Schwelle und Monat, wie `budgetWarningKey` in iOS. */
    fun budgetKey(budgetId: String, threshold: Int, month: YearMonth) =
        "budget.$budgetId.${month.year}-${month.monthValue}.$threshold"

    /** Auch der Schlüssel bis Version 1.6 (mit Tag) zählt, wenn er im Monat schon gezeigt wurde. */
    private fun sent(budgetId: String, threshold: Int, month: YearMonth, isDone: (String) -> Boolean): Boolean =
        isDone(budgetKey(budgetId, threshold, month)) ||
            (1..month.lengthOfMonth()).any { isDone("budget.$budgetId.${month.year}-${month.monthValue}-$it.$threshold") }

    private fun budgetWarnings(snapshot: Snapshot, config: NotifyConfig, now: LocalDateTime, isDone: (String) -> Boolean): List<PlannedNotification> {
        val month = YearMonth.from(now)
        val warnings = mutableListOf<Triple<de.pasukistudio.elyrabudget.data.Budget, Int, String>>()
        for (budget in snapshot.budgets) {
            if (budget.isArchived || budget.limit.signum() <= 0) continue
            val household = snapshot.household(budget.householdId)
            val thresholds = listOf(household?.greenThreshold ?: 70, household?.orangeThreshold ?: 100)
                .filter { it > 0 }.sorted().distinct()
            val spent = snapshot.budgetUsage(budget.id, month)
            // Eine Warnung je Schwelle und Monat. Zwei zugleich erreichte Schwellen ergeben nur die höhere;
            // ihr Schlüssel deckt die niedrigeren, auch wenn nur der höhere als gezeigt vermerkt ist.
            val reached = thresholds.filter { spent * BigDecimal(100) >= budget.limit * BigDecimal(it) }
            val open = reached.filter { threshold -> thresholds.none { it >= threshold && sent(budget.id, it, month, isDone) } }
            val highest = open.lastOrNull() ?: continue
            warnings += Triple(budget, highest, budgetKey(budget.id, highest, month))
        }
        if (warnings.isEmpty()) return emptyList()
        // Mehrere Budgets zugleich ergeben eine Meldung, keine Salve (wie iOS).
        val (first, highest, key) = warnings.first()
        if (warnings.size == 1) {
            return listOf(
                immediate(
                    "budget-warning-${first.id}-$highest", Channel.BUDGET, Texts.s(R.string.system_notify_budget_title),
                    Texts.s(R.string.system_notify_budget_one, first.name, highest), config, now, key,
                ),
            )
        }
        return listOf(
            immediate(
                "budget-warning-several-${dayKey(now.toLocalDate())}", Channel.BUDGET, Texts.s(R.string.system_notify_budget_title),
                Texts.s(R.string.system_notify_budget_several, listed(warnings.map { it.first.name })), config, now, key,
            ).copy(coveredKeys = warnings.map { it.third }),
        )
    }

    private fun bookedGoalMarkers(transactions: List<Tx>): Set<String> =
        transactions.mapNotNull { t ->
            val goal = t.savingsGoalId ?: return@mapNotNull null
            val day = t.savingsGoalOccurrence ?: return@mapNotNull null
            DeterministicId.marker(goal, day)
        }.toSet()

    private fun savingsContributions(snapshot: Snapshot, config: NotifyConfig, now: LocalDateTime): List<PlannedNotification> {
        val booked = bookedGoalMarkers(snapshot.transactions)
        val horizon = now.toLocalDate().plusYears(1)
        val result = mutableListOf<PlannedNotification>()
        for (goal in snapshot.goals) {
            if (goal.isArchived || !goal.automatic || goal.contributionAmount.signum() <= 0) continue
            val dates = Recurrence.dates(goal.anchorDate, goal.frequency, goal.schedule, goal.dayOfMonth, goal.anchorDate, horizon)
            // Wie die Buchung: ist das Ziel gedeckt, kommt nichts mehr; der letzte Beitrag deckt den Rest.
            val resume = SavingsPlan.resumeDate(goal, now.toLocalDate(), ZoneId.systemDefault())
            var remaining = SavingsPlan.remaining(goal.isReserve, goal.targetAmount, goal.saved)
            for (occurrence in dates) {
                // Übersprungene und bei vollem Ziel ausgelassene Termine bucht die App nicht; also keine Meldung.
                if (resume != null && occurrence < resume) continue
                if (DeterministicId.marker(goal.id, occurrence) in booked || Skipped.contains(goal.skipped, occurrence)) continue
                remaining?.let { left ->
                    if (left.signum() <= 0) break
                    remaining = left - goal.contributionAmount
                }
                val at = reminderDate(occurrence, now, config) ?: continue
                result += PlannedNotification(
                    "savings-contribution-${goal.id}-${dayKey(occurrence)}", Channel.SAVINGS, Texts.s(R.string.system_notify_contribution_title),
                    if (goal.name.isEmpty()) Texts.s(R.string.system_notify_contribution_unnamed)
                    else Texts.s(R.string.system_notify_contribution_named, goal.name),
                    at,
                )
            }
        }
        return result.sortedBy { it.at }.take(MAX_SCHEDULED)
    }

    private fun completedGoals(snapshot: Snapshot, config: NotifyConfig, now: LocalDateTime, isDone: (String) -> Boolean): List<PlannedNotification> =
        snapshot.goals.filter { goal ->
            val target = goal.targetAmount
            !goal.isArchived && target != null && target.signum() > 0 && goal.saved >= target && !isDone("goal-completed.${goal.id}")
        }.map { goal ->
            immediate(
                "savings-goal-completed-${goal.id}", Channel.SAVINGS, Texts.s(R.string.system_notify_goal_title),
                if (goal.name.isEmpty()) Texts.s(R.string.system_notify_goal_unnamed) else Texts.s(R.string.system_notify_goal_named, goal.name),
                config, now, "goal-completed.${goal.id}",
            )
        }

    private fun absolute(t: Tx) = t.amount.abs()

    /** Ausgaben minus Rückerstattungen, nicht unter 0, wie `netExpenses` in iOS. */
    fun netExpenses(transactions: List<Tx>): BigDecimal {
        val spent = transactions.filter { it.type == TransactionType.EXPENSE }.fold(BigDecimal.ZERO) { s, t -> s + absolute(t) }
        val refunded = transactions.filter { it.type == TransactionType.REFUND }.fold(BigDecimal.ZERO) { s, t -> s + absolute(t) }
        return (spent - refunded).max(BigDecimal.ZERO)
    }

    private fun monthlySummary(snapshot: Snapshot, config: NotifyConfig, now: LocalDateTime, isDone: (String) -> Boolean): List<PlannedNotification> {
        if (now.dayOfMonth != 1) return emptyList()
        val previous = YearMonth.from(now).minusMonths(1)
        val transactions = snapshot.transactions.filter { YearMonth.from(it.date) == previous }
        if (transactions.isEmpty()) return emptyList()
        val monthKey = dayKey(previous.atDay(1))
        val key = "monthly-summary.$monthKey"
        if (isDone(key)) return emptyList()
        // Jeder Bereich zählt in seiner Währung: eine Summe je Währung, nie eine gemischte.
        val expenses = CurrencyTotals.text(transactions, snapshot, config.currency) { netExpenses(it) }
        val income = CurrencyTotals.text(transactions, snapshot, config.currency) { group ->
            group.filter { it.type == TransactionType.INCOME }.fold(BigDecimal.ZERO) { s, t -> s + absolute(t) }
        }
        return listOf(
            immediate(
                "monthly-summary-$monthKey", Channel.SUMMARY, Texts.s(R.string.system_notify_monthly_title),
                Texts.s(R.string.system_notify_monthly_body, expenses, income), config, now, key,
            ),
        )
    }

    private fun forecastRisks(snapshot: Snapshot, config: NotifyConfig, now: LocalDateTime, isDone: (String) -> Boolean): List<PlannedNotification> {
        val today = now.toLocalDate()
        val result = mutableListOf<PlannedNotification>()
        for (goal in snapshot.goals) {
            val target = goal.targetAmount
            val completed = target != null && target.signum() > 0 && goal.saved >= target
            val targetDate = goal.targetDate
            if (goal.isArchived || completed || targetDate == null) continue
            if (SavingsForecast.calculate(goal, today, bookedOccurrences = SavingsForecast.bookedOccurrences(goal.id, snapshot.transactions)).isOnTrack != false) continue
            val key = "forecast-risk.${goal.id}.${dayKey(targetDate)}"
            if (isDone(key)) continue
            result += immediate(
                "savings-forecast-risk-${goal.id}", Channel.SAVINGS, Texts.s(R.string.system_notify_forecast_title),
                if (goal.name.isEmpty()) Texts.s(R.string.system_notify_forecast_unnamed)
                else Texts.s(R.string.system_notify_forecast_named, goal.name),
                config, now, key,
            )
        }
        return result
    }

    private fun bookedCostMarkers(transactions: List<Tx>): Set<String> =
        transactions.mapNotNull { t ->
            val cost = t.fixedCostId ?: return@mapNotNull null
            val day = t.fixedCostOccurrence ?: return@mapNotNull null
            DeterministicId.marker(cost, day)
        }.toSet()

    private fun overdueFixedCosts(snapshot: Snapshot, config: NotifyConfig, now: LocalDateTime, isDone: (String) -> Boolean): List<PlannedNotification> {
        val today = now.toLocalDate()
        val booked = bookedCostMarkers(snapshot.transactions)
        val open = mutableListOf<Triple<de.pasukistudio.elyrabudget.data.FixedCost, LocalDate, String>>()
        for (cost in snapshot.fixedCosts) {
            if (cost.automatic || !cost.reminderEnabled) continue
            for ((due, _) in cost.plannedPayments(today, snapshot.transactions)) {
                if (!due.isBefore(today) || DeterministicId.marker(cost.id, due) in booked) continue
                val key = "overdue-fixed-cost.${cost.id}.${dayKey(due)}"
                if (isDone(key)) continue
                open += Triple(cost, due, key)
            }
        }
        if (open.isEmpty()) return emptyList()
        // Mehrere offene Buchungen ergeben eine Meldung, nicht je eine (wie iOS).
        val (cost, due, key) = open.first()
        if (open.size == 1) {
            return listOf(
                immediate(
                    "fixed-cost-overdue-${cost.id}-${dayKey(due)}", Channel.FIXED_COSTS, Texts.s(R.string.system_notify_overdue_title),
                    if (cost.title.isEmpty()) Texts.s(R.string.system_notify_overdue_unnamed) else Texts.s(R.string.system_notify_overdue_named, cost.title),
                    config, now, key,
                ),
            )
        }
        return listOf(
            immediate(
                "fixed-cost-overdue-several-${dayKey(today)}", Channel.FIXED_COSTS, Texts.s(R.string.system_notify_overdue_title),
                Texts.n(R.plurals.system_notify_overdue_several, open.size), config, now, key,
            ).copy(coveredKeys = open.map { it.third }),
        )
    }

    /**
     * Wie `unusualExpenses` in iOS: mindestens zehn Ausgaben in den sechs Monaten vor diesem Monat,
     * Schwelle max(2 × Durchschnitt, 90-%-Perzentil), nur Buchungen der letzten drei Tage. Verglichen wird nur
     * innerhalb einer Währung; die Mindestzahl gilt je Währung.
     */
    private fun unusualExpenses(snapshot: Snapshot, config: NotifyConfig, now: LocalDateTime, isDone: (String) -> Boolean): List<PlannedNotification> {
        val month = YearMonth.from(now)
        val historyStart = month.minusMonths(6)
        fun regular(t: Tx) = t.type == TransactionType.EXPENSE && t.fixedCostId == null && t.savingsGoalId == null
        fun code(t: Tx) = CurrencyTotals.code(t, snapshot, config.currency)
        val thresholds = snapshot.transactions
            .filter { regular(it) && YearMonth.from(it.date) >= historyStart && YearMonth.from(it.date) < month }
            .groupBy(::code)
            .filterValues { it.size >= 10 }
            .mapValues { (_, earlier) ->
                val amounts = earlier.map { absolute(it) }.sorted()
                val average = amounts.fold(BigDecimal.ZERO) { s, v -> s + v }.divide(BigDecimal(amounts.size), 10, RoundingMode.HALF_UP)
                val percentile = amounts[minOf(amounts.size * 9 / 10, amounts.size - 1)]
                (average * BigDecimal(2)).max(percentile)
            }
        if (thresholds.isEmpty()) return emptyList()
        val recent = now.minusDays(3).atZone(ZoneId.systemDefault()).toInstant()
        val due = snapshot.transactions
            // Der Abgleich bringt kein Anlegedatum mit: Dann gilt der Buchungstag, sonst löst jede Altbuchung aus.
            .filter { regular(it) && YearMonth.from(it.date) == month && (it.createdAt ?: it.bookedAt) >= recent && thresholds[code(it)]?.let { limit -> absolute(it) > limit } == true && !isDone("unusual-expense.${it.id}") }
        val first = due.firstOrNull() ?: return emptyList()
        // Mehrere ergeben eine Meldung (wie iOS).
        return listOf(
            immediate(
                if (due.size == 1) "unusual-expense-${first.id}" else "unusual-expense-several-${dayKey(now.toLocalDate())}",
                Channel.TRANSACTIONS, Texts.s(R.string.system_notify_unusual_title),
                if (due.size == 1) Texts.s(R.string.system_notify_unusual_one, first.title)
                else Texts.n(R.plurals.system_notify_unusual_several, due.size),
                config, now, "unusual-expense.${first.id}",
            ).copy(coveredKeys = due.map { "unusual-expense.${it.id}" }),
        )
    }

    private fun dailyDigest(snapshot: Snapshot, config: NotifyConfig, now: LocalDateTime): List<PlannedNotification> {
        val today = now.toLocalDate()
        val transactions = snapshot.transactions.filter { it.date == today }
        if (transactions.isEmpty()) return emptyList()
        // Nach 18 Uhr (mit Ruhezeiten) entfällt er: einer für morgen zeigte die Zahlen von heute.
        val delivery = deliveryTime(today.atTime(DIGEST_HOUR, 0), config)
        if (!delivery.isAfter(now) || delivery.toLocalDate() != today) return emptyList()
        val expenses = CurrencyTotals.text(transactions, snapshot, config.currency) { netExpenses(it) }
        return listOf(
            PlannedNotification(
                "daily-digest", Channel.SUMMARY, Texts.s(R.string.system_notify_digest_title),
                Texts.s(R.string.system_notify_digest_body, bookingCount(transactions.size), expenses), delivery,
            ),
        )
    }

    /** Fixkosten fällig: 9 Uhr am Fälligkeitstag, bis zu einem Jahr voraus, höchstens 60. */
    private fun fixedCostDue(snapshot: Snapshot, config: NotifyConfig, now: LocalDateTime): List<PlannedNotification> {
        val today = now.toLocalDate()
        val booked = bookedCostMarkers(snapshot.transactions)
        val horizon = today.plusYears(1)
        val result = mutableListOf<PlannedNotification>()
        for (cost in snapshot.fixedCosts) {
            if (cost.automatic || !cost.reminderEnabled) continue
            // Ab gestern: Endet die Ruhezeit erst am Folgetag, steht die Erinnerung von gestern noch aus.
            for ((occurrence, _) in cost.plannedPayments(horizon, snapshot.transactions, today.minusDays(1))) {
                if (DeterministicId.marker(cost.id, occurrence) in booked) continue
                val at = reminderDate(occurrence, now, config) ?: continue
                result += PlannedNotification(
                    "fixed-cost-due-${cost.id}-${dayKey(occurrence)}", Channel.FIXED_COSTS, Texts.s(R.string.system_notify_due_title),
                    if (cost.title.isEmpty()) Texts.s(R.string.system_notify_due_unnamed) else Texts.s(R.string.system_notify_due_named, cost.title),
                    at,
                )
            }
        }
        return result.sortedBy { it.at }.take(MAX_SCHEDULED)
    }

    /** 9 Uhr am Tag des Termins, in den Ruhezeiten erst an deren Ende; null, wenn auch das vorbei ist. */
    fun reminderDate(occurrence: LocalDate, now: LocalDateTime, config: NotifyConfig = NotifyConfig(quietEnabled = false)): LocalDateTime? =
        deliveryTime(occurrence.atTime(REMINDER_HOUR, 0), config).takeIf { it > now }
}
