package de.pasukistudio.elyrabudget.notify

import de.pasukistudio.elyrabudget.data.Currencies
import de.pasukistudio.elyrabudget.data.DeterministicId
import de.pasukistudio.elyrabudget.data.Recurrence
import de.pasukistudio.elyrabudget.data.SavingsPlan
import de.pasukistudio.elyrabudget.data.Skipped
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.Tx
import java.math.BigDecimal
import java.math.RoundingMode
import java.time.LocalDate
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.YearMonth

/** Die Kanäle, entsprechend den Threads der iOS-App. */
enum class Channel(val id: String, val title: String) {
    BUDGET("budget", "Budget"),
    SAVINGS("savings", "Sparen"),
    FIXED_COSTS("fixed-costs", "Fixkosten"),
    SUMMARY("summary", "Überblick"),
    TRANSACTIONS("transactions", "Ausgaben"),
    BOOKINGS("bookings", "Automatische Buchungen"),
    SYNC("sync", "Abgleich"),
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

    val activeCount: Int get() = toggles.count { it }
    val summary: String get() = if (activeCount == 0) "Aus" else "$activeCount aktiv"

    /**
     * Die Kurzfassung der Einstellungen. Die beiden Abgleich-Schalter gibt es nur mit Konto (iOS kennt
     * sie nicht); ohne Konto zählen sie nicht mit, sonst stünde dort „5 aktiv“ gegen „4 aktiv“ auf iOS.
     */
    fun summaryFor(signedIn: Boolean): String {
        if (signedIn) return summary
        val count = toggles.count { it } - listOf(syncError, syncRecovery).count { it }
        return if (count == 0) "Aus" else "$count aktiv"
    }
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
        else -> names.dropLast(1).joinToString(", ") + " und " + names.last()
    }

    /** „1 Buchung“ oder „n Buchungen“ wie `bookingCount` in iOS. */
    fun bookingCount(count: Int) = if (count == 1) "1 Buchung" else "$count Buchungen"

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

    /** Der nächste Monatserste um 9 Uhr nach `now`. */
    fun nextMonthStart(now: LocalDateTime): LocalDateTime {
        val thisMonth = now.toLocalDate().withDayOfMonth(1).atTime(REMINDER_HOUR, 0)
        return if (thisMonth > now) thisMonth else thisMonth.plusMonths(1)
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
            "monthly-budget-reminder-recurring", Channel.BUDGET, "Neuer Monat, neues Budget",
            "Vergiss nicht, dein Monatsbudget für diesen Monat festzulegen.", deliveryTime(nextMonthStart(now), config),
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
                    "budget-warning-${first.id}-$highest", Channel.BUDGET, "Budgetwarnung",
                    "${first.name} hat $highest % des Monatsbudgets erreicht.", config, now, key,
                ),
            )
        }
        return listOf(
            immediate(
                "budget-warning-several-${dayKey(now.toLocalDate())}", Channel.BUDGET, "Budgetwarnung",
                "${listed(warnings.map { it.first.name })} haben ihre Warnschwelle erreicht.", config, now, key,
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
            var remaining = SavingsPlan.remaining(goal.isReserve, goal.targetAmount, goal.saved)
            for (occurrence in dates) {
                // Übersprungene Termine bucht die App nicht; also keine Meldung.
                if (DeterministicId.marker(goal.id, occurrence) in booked || Skipped.contains(goal.skipped, occurrence)) continue
                remaining?.let { left ->
                    if (left.signum() <= 0) break
                    remaining = left - goal.contributionAmount
                }
                val at = reminderDate(occurrence, now, config) ?: continue
                result += PlannedNotification(
                    "savings-contribution-${goal.id}-${dayKey(occurrence)}", Channel.SAVINGS, "Sparbeitrag steht an",
                    if (goal.name.isEmpty()) "Ein automatischer Sparbeitrag wird heute gebucht."
                    else "Der Sparbeitrag für ${goal.name} wird heute gebucht.",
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
                "savings-goal-completed-${goal.id}", Channel.SAVINGS, "Sparziel erreicht",
                if (goal.name.isEmpty()) "Du hast dein Sparziel erreicht." else "Du hast dein Sparziel ${goal.name} erreicht.",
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
        val expenses = netExpenses(transactions)
        val income = transactions.filter { it.type == TransactionType.INCOME }.fold(BigDecimal.ZERO) { s, t -> s + absolute(t) }
        return listOf(
            immediate(
                "monthly-summary-$monthKey", Channel.SUMMARY, "Dein Monatsüberblick",
                "Letzten Monat: Ausgaben ${money(expenses, config.currency)}, Einnahmen ${money(income, config.currency)}.", config, now, key,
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
                "savings-forecast-risk-${goal.id}", Channel.SAVINGS, "Sparziel-Prognose prüfen",
                if (goal.name.isEmpty()) "Dein Sparziel wird voraussichtlich nicht rechtzeitig erreicht."
                else "${goal.name} wird voraussichtlich nicht rechtzeitig erreicht.",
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
            for (due in cost.occurrences(today)) {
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
                    "fixed-cost-overdue-${cost.id}-${dayKey(due)}", Channel.FIXED_COSTS, "Fixkosten überfällig",
                    if (cost.title.isEmpty()) "Eine manuelle Fixkostenbuchung ist noch offen." else "${cost.title} ist noch nicht gebucht.",
                    config, now, key,
                ),
            )
        }
        return listOf(
            immediate(
                "fixed-cost-overdue-several-${dayKey(today)}", Channel.FIXED_COSTS, "Fixkosten überfällig",
                "${open.size} manuelle Fixkostenbuchungen sind noch offen.", config, now, key,
            ).copy(coveredKeys = open.map { it.third }),
        )
    }

    /**
     * Wie `unusualExpenses` in iOS: mindestens zehn Ausgaben in den sechs Monaten vor diesem Monat,
     * Schwelle max(2 × Durchschnitt, 90-%-Perzentil), nur Buchungen der letzten drei Tage.
     */
    private fun unusualExpenses(snapshot: Snapshot, config: NotifyConfig, now: LocalDateTime, isDone: (String) -> Boolean): List<PlannedNotification> {
        val month = YearMonth.from(now)
        val historyStart = month.minusMonths(6)
        fun regular(t: Tx) = t.type == TransactionType.EXPENSE && t.fixedCostId == null && t.savingsGoalId == null
        val history = snapshot.transactions
            .filter { regular(it) && YearMonth.from(it.date) >= historyStart && YearMonth.from(it.date) < month }
            .map { absolute(it) }.sorted()
        if (history.size < 10) return emptyList()
        val average = history.fold(BigDecimal.ZERO) { s, v -> s + v }.divide(BigDecimal(history.size), 10, RoundingMode.HALF_UP)
        val percentile = history[minOf(history.size * 9 / 10, history.size - 1)]
        val threshold = (average * BigDecimal(2)).max(percentile)
        val recent = now.minusDays(3).atZone(ZoneId.systemDefault()).toInstant()
        val due = snapshot.transactions
            // Der Abgleich bringt kein Anlegedatum mit: Dann gilt der Buchungstag, sonst löst jede Altbuchung aus.
            .filter { regular(it) && YearMonth.from(it.date) == month && (it.createdAt ?: it.bookedAt) >= recent && absolute(it) > threshold && !isDone("unusual-expense.${it.id}") }
        val first = due.firstOrNull() ?: return emptyList()
        // Mehrere ergeben eine Meldung (wie iOS).
        return listOf(
            immediate(
                if (due.size == 1) "unusual-expense-${first.id}" else "unusual-expense-several-${dayKey(now.toLocalDate())}",
                Channel.TRANSACTIONS, "Ungewöhnlich hohe Ausgabe",
                if (due.size == 1) "${first.title} ist deutlich höher als deine üblichen Ausgaben."
                else "${due.size} Ausgaben sind deutlich höher als deine üblichen Ausgaben.",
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
        val expenses = netExpenses(transactions)
        return listOf(
            PlannedNotification(
                "daily-digest", Channel.SUMMARY, "Dein Tagesüberblick",
                "Heute: ${bookingCount(transactions.size)}, Ausgaben ${money(expenses, config.currency)}.", delivery,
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
            for (occurrence in cost.occurrences(horizon, from = today)) {
                if (DeterministicId.marker(cost.id, occurrence) in booked) continue
                val at = reminderDate(occurrence, now, config) ?: continue
                result += PlannedNotification(
                    "fixed-cost-due-${cost.id}-${dayKey(occurrence)}", Channel.FIXED_COSTS, "Fixkosten fällig",
                    if (cost.title.isEmpty()) "Eine manuelle Fixkostenbuchung ist heute fällig." else "${cost.title} ist heute fällig.",
                    at,
                )
            }
        }
        return result.sortedBy { it.at }.take(MAX_SCHEDULED)
    }

    /** 9 Uhr am Tag des Termins, nur wenn das noch bevorsteht; in den Ruhezeiten erst an deren Ende. */
    fun reminderDate(occurrence: LocalDate, now: LocalDateTime, config: NotifyConfig = NotifyConfig(quietEnabled = false)): LocalDateTime? =
        occurrence.atTime(REMINDER_HOUR, 0).takeIf { it > now }?.let { deliveryTime(it, config) }
}
