package de.pasukistudio.elyrabudget.data

import androidx.annotation.StringRes
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import java.math.BigDecimal
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId

/** Typisierte Sicht auf die Zeilen. Geschrieben wird immer über das `Repository`. */
data class Household(
    val id: String,
    val name: String,
    val iconName: String,
    val colorHex: String,
    val sortOrder: Int,
    val isArchived: Boolean,
    val standardMonthlyBudget: BigDecimal,
    val greenThreshold: Int,
    val orangeThreshold: Int,
    val roundUpEnabled: Boolean = false,
    /** Die Währung, in der alles im Bereich geführt wird (ISO-Code); nie umgerechnet. Ein Code, den diese Version nicht kennt, bleibt, wie er ist. */
    val currency: String = Currencies.DEFAULT,
) {
    /** Nur der Name; für den Bereich selbst [isPersonal] mit allen Bereichen (ein älterer Bereich „Personal“ kann ein gewöhnlicher sein). */
    val hasPersonalName get() = isPersonalName(name)

    /** Der Bereich für einen selbst; er wird nicht zum Teilen angeboten. */
    fun isPersonal(among: List<Household>): Boolean = personalAreas(among).any { it.id == id }

    /** Die Währung als Eintrag der Tabelle; `null`, wenn diese Version sie nicht kennt. */
    val knownCurrency: String? get() = Currencies.valid(currency)

    companion object {
        /**
         * Der Name steht so, wie er beim Anlegen in der Gerätesprache gesetzt wurde; darum zählen beide
         * Schreibweisen, auf jedem Gerät (wie iOS `BudgetGroup.personalNames`).
         */
        val personalNames = listOf("Persönlich", "Personal")

        /** Der Bereich für einen selbst, am Namen erkannt (ohne Leerraum am Rand, Groß-/Kleinschreibung egal). */
        fun isPersonalName(name: String): Boolean {
            val trimmed = name.trim()
            return personalNames.any { it.equals(trimmed, ignoreCase = true) }
        }

        /**
         * Die Bereiche für einen selbst. „Persönlich“ legt die App an; „Personal“ zählt nur, wo das Gerät kein
         * „Persönlich“ hat, denn der eigene Bereich heißt nie beides. Ein gewöhnlicher Bereich, den eine frühere
         * Version „Personal“ nennen ließ, bleibt neben dem echten ein gewöhnlicher (wie iOS `personalAreas`).
         */
        fun personalAreas(all: List<Household>): List<Household> {
            val named = all.filter { it.hasPersonalName }
            val german = named.filter { it.name.trim().equals(personalNames[0], ignoreCase = true) }
            return german.ifEmpty { named }
        }

        /** „Persönlich“ behält seinen Namen; gibt es zwei, muss einer umbenannt werden können (wie iOS `keepsName`). */
        fun keepsName(area: Household?, among: List<Household>): Boolean =
            area != null && area.isPersonal(among) && personalAreas(among).all { it.id == area.id }

        /** Nur ein Bereich kann „Persönlich“ sein; ein Bereich behält seinen Namen (wie iOS `isNameTaken`). */
        fun isNameTaken(name: String, area: Household?, among: List<Household>): Boolean {
            if (!isPersonalName(name) || area?.isPersonal(among) == true) return false
            if (area != null && area.name.trim() == name.trim()) return false
            return personalAreas(among.filter { it.id != area?.id }).isNotEmpty()
        }

        fun of(row: Row) = Household(
            id = row.id(),
            name = row.str("name").orEmpty(),
            iconName = row.str("icon_name") ?: "person.2.fill",
            colorHex = row.str("icon_color_hex") ?: "#1D5C43",
            sortOrder = row.int("sort_order") ?: 0,
            isArchived = row.bool("is_archived") ?: false,
            standardMonthlyBudget = row.dec("standard_monthly_budget") ?: BigDecimal.ZERO,
            greenThreshold = row.int("green_budget_threshold") ?: 70,
            orangeThreshold = row.int("orange_budget_threshold") ?: 100,
            roundUpEnabled = row.bool("round_up_enabled") ?: false,
            currency = row.str("currency")?.takeIf { it.isNotEmpty() } ?: Currencies.DEFAULT,
        )
    }
}

data class Budget(
    val id: String,
    val householdId: String,
    val name: String,
    val iconName: String,
    val colorHex: String,
    val limit: BigDecimal,
    val includesFixedCosts: Boolean,
    val sortOrder: Int,
    val isArchived: Boolean,
    val archivedAt: java.time.Instant? = null,
    /** Lücken zwischen Beenden und Wiederherstellen, siehe [BudgetPauses]; leer, wenn es nie zurückkam. */
    val pausedPeriods: String = "",
    /**
     * Von der Person gelöscht: weg aus Archiv und Angeboten, aber behalten, solange noch etwas darauf zeigt,
     * damit frühere Monate es zeigen wie zuvor.
     */
    val isHidden: Boolean = false,
    /** Die Limits früherer Monate, siehe [BudgetLimits]; leer, solange nichts aufgezeichnet ist. */
    val limitHistory: String = "",
) {
    /** Das Limit, das in [month] galt. Der laufende Monat und spätere haben das heutige [limit]. */
    fun limitIn(month: YearMonth, now: YearMonth = YearMonth.now()): BigDecimal =
        BudgetLimits.limit(month, limitHistory, limit, now)

    companion object {
        fun of(row: Row) = Budget(
            id = row.id(),
            householdId = row.str("household_id").orEmpty(),
            name = row.str("name").orEmpty(),
            iconName = row.str("icon_name") ?: "cart.fill",
            colorHex = row.str("icon_color_hex") ?: "#FF9500",
            limit = row.dec("spending_limit") ?: BigDecimal.ZERO,
            includesFixedCosts = row.bool("includes_fixed_costs") ?: true,
            sortOrder = row.int("sort_order") ?: 0,
            isArchived = row.bool("is_archived") ?: false,
            archivedAt = F.instant(row.str("archived_at")),
            pausedPeriods = row.str("paused_periods").orEmpty(),
            isHidden = row.bool("is_hidden") ?: false,
            limitHistory = row.str(BudgetLimits.COLUMN).orEmpty(),
        )
    }
}

/**
 * Die Monate, in denen ein Budget zwischen Beenden und Wiederherstellen nicht zählte, wie `BudgetPauses` in iOS:
 * `von:bis;von:bis` mit Monatsnummern (Jahr * 12 + Monat - 1), `bis` ausgenommen.
 */
object BudgetPauses {
    fun number(month: YearMonth): Int = month.year * 12 + month.monthValue - 1

    fun contains(stored: String, month: YearMonth): Boolean = number(month).let { n -> periods(stored).any { n in it } }

    /** Hängt eine Lücke an; eine leere (`from >= until`) ändert nichts. */
    fun adding(stored: String, from: Int, until: Int): String =
        if (from >= until) stored else text(periods(stored) + listOf(from until until))

    /** Die Lücken beider Seiten, jede einmal. */
    fun merging(first: String, second: String): String = text((periods(first) + periods(second)).distinct())

    /** Unlesbare Teile fallen weg. */
    fun periods(stored: String): List<IntRange> = stored.split(";").mapNotNull { part ->
        val bounds = part.split(":").mapNotNull { it.toIntOrNull() }
        if (bounds.size == 2) bounds[0] until bounds[1] else null
    }

    private fun text(periods: List<IntRange>) = periods.joinToString(";") { "${it.first}:${it.last + 1}" }
}

enum class TransactionType(val raw: String, @StringRes private val titleRes: Int) {
    EXPENSE("expense", R.string.data_expense),
    INCOME("income", R.string.data_income),
    REFUND("refund", R.string.data_refund);

    /** Der Name für die Anzeige und die Spalte „Typ“ der CSV-Datei, in der Sprache der App. */
    val title: String get() = Texts.s(titleRes)

    companion object {
        fun from(raw: String?) = entries.firstOrNull { it.raw == raw } ?: EXPENSE
    }
}

data class Tx(
    val id: String,
    val householdId: String,
    val budgetId: String?,
    val title: String,
    val amount: BigDecimal,
    val bookedAt: Instant,
    val note: String,
    val type: TransactionType,
    val fixedCostId: String?,
    val fixedCostOccurrence: LocalDate?,
    val fixedCostAutomatic: Boolean?,
    val goalCovered: BigDecimal?,
    val receiptPath: String?,
    val savingsGoalId: String? = null,
    val savingsGoalOccurrence: LocalDate? = null,
    /** Wann die Buchung angelegt wurde (`created_at` des Servers); null, solange sie nur lokal liegt. */
    val createdAt: Instant? = null,
    val savingsContributionId: String? = null,
    val roundUpContributionId: String? = null,
    /** Betrag vor dem Aufrunden; null, wenn die Buchung nicht aufgerundet wurde. */
    val roundUpOriginal: BigDecimal? = null,
) {
    val hasReceipt: Boolean get() = receiptPath != null
    /** Hängt eine Einzahlung in ein Sparziel oder in die Aufrundungs-Rücklage an dieser Buchung? */
    val hasLinkedContribution: Boolean get() = savingsContributionId != null || roundUpContributionId != null
    val date: LocalDate get() = date(ZoneId.systemDefault())

    /** Der Tag der Buchung in [zone], siehe [OccurrenceDay.ofBooking]. */
    fun date(zone: ZoneId): LocalDate = OccurrenceDay.ofBooking(bookedAt, zone, fixedCostOccurrence, savingsGoalOccurrence)
    private val absolute: BigDecimal get() = amount.abs()

    /** Vorzeichen für die Anzeige: Ausgaben negativ. */
    val signed: BigDecimal get() = if (type == TransactionType.EXPENSE) absolute.negate() else absolute

    /** Wie stark die Buchung das Budget belastet, wie `Transaction.budgetImpact`. */
    val impact: BigDecimal
        get() = when (type) {
            TransactionType.EXPENSE -> (absolute - (goalCovered ?: BigDecimal.ZERO)).max(BigDecimal.ZERO)
            TransactionType.REFUND -> absolute.negate()
            TransactionType.INCOME -> BigDecimal.ZERO
        }

    companion object {
        fun of(row: Row) = Tx(
            id = row.id(),
            householdId = row.str("household_id").orEmpty(),
            budgetId = row.str("budget_id"),
            title = row.str("title").orEmpty(),
            amount = row.dec("amount") ?: BigDecimal.ZERO,
            bookedAt = F.instant(row.str("booked_at")) ?: Instant.EPOCH,
            note = row.str("note").orEmpty(),
            type = TransactionType.from(row.str("type")),
            fixedCostId = row.str("fixed_cost_id"),
            fixedCostOccurrence = F.date(row.str("fixed_cost_occurrence_date")),
            fixedCostAutomatic = row.bool("fixed_cost_booking_automatic"),
            goalCovered = row.dec("savings_goal_covered_amount"),
            receiptPath = row.str("receipt_path"),
            savingsGoalId = row.str("savings_goal_id"),
            savingsGoalOccurrence = F.date(row.str("savings_goal_occurrence_date")),
            createdAt = F.instant(row.str("created_at")),
            savingsContributionId = row.str("savings_contribution_id"),
            roundUpContributionId = row.str("round_up_contribution_id"),
            roundUpOriginal = row.dec("round_up_original_amount"),
        )
    }
}

data class FixedCost(
    val id: String,
    val householdId: String,
    val budgetId: String?,
    val title: String,
    val amount: BigDecimal,
    val frequency: Frequency,
    val schedule: Schedule,
    val anchorDate: LocalDate,
    val effectiveDate: LocalDate?,
    val dayOfMonth: Int,
    val automatic: Boolean,
    val isPaused: Boolean,
    val pauseUntil: LocalDate?,
    val note: String,
    val skipped: String,
    val reminderEnabled: Boolean = true,
    /** Wann die Fixkosten angelegt wurden; null bei älteren Einträgen ohne Angabe. */
    val createdAt: Instant? = null,
    /** Gesetzt bei einer Ratenzahlung: was insgesamt zu zahlen ist. [amount] ist dann die Rate. */
    val installmentTotal: BigDecimal? = null,
    /** Bezahlt, bevor die Ratenzahlung hier angelegt wurde. */
    val paidBeforeAmount: BigDecimal = BigDecimal.ZERO,
    val paidBeforeCount: Int = 0,
) {
    val isInstallment: Boolean get() = installmentTotal != null

    /** Auf einen Monat umgerechnet, wie `FixedCost.monthlyEquivalent`. */
    val monthlyEquivalent: BigDecimal
        get() = when (frequency) {
            Frequency.DAILY -> (amount * BigDecimal(365)).divide(BigDecimal(12), MC)
            Frequency.WEEKLY -> (amount * BigDecimal(52)).divide(BigDecimal(12), MC)
            Frequency.MONTHLY -> amount
            Frequency.QUARTERLY -> amount.divide(BigDecimal(3), MC)
            Frequency.HALF_YEARLY -> amount.divide(BigDecimal(6), MC)
            Frequency.YEARLY -> amount.divide(BigDecimal(12), MC)
        }

    fun isActive(on: LocalDate): Boolean {
        if (!isPaused) return true
        val until = pauseUntil ?: return false
        return on > until
    }

    /** Fällige Termine zwischen `from` und `through`. */
    fun occurrences(through: LocalDate, from: LocalDate? = null): List<LocalDate> {
        val lower = listOfNotNull(anchorDate, effectiveDate ?: anchorDate, from).max()
        return Recurrence.dates(anchorDate, frequency, schedule, dayOfMonth, lower, through) {
            isActive(it) && !Skipped.contains(skipped, it)
        }
    }

    /** Läuft die Pause noch? Eine abgelaufene Pause zählt als aktiv, wie `isCurrentlyPaused` in iOS. */
    fun isCurrentlyPaused(on: LocalDate): Boolean = isPaused && !isActive(on)

    /**
     * Nächster Termin ab `after`, der aktiv, nicht übersprungen und nicht gebucht ist.
     * `booked` sind die bereits gebuchten Termine dieser Fixkost.
     */
    fun nextDue(after: LocalDate, booked: Set<LocalDate> = emptySet()): LocalDate? {
        var occurrence = Recurrence.first(anchorDate, frequency, schedule, dayOfMonth)
        repeat(5000) {
            if (occurrence >= after && isActive(occurrence) &&
                !Skipped.contains(skipped, occurrence) && occurrence !in booked
            ) return occurrence
            occurrence = Recurrence.next(occurrence, frequency, schedule, dayOfMonth)
        }
        return null
    }

    /**
     * Der nächste Termin ab `after` wie `nextDueDate` in iOS: Gebuchte zählen mit, übersprungene und solche vor dem
     * Wirksamkeitsdatum nicht.
     */
    fun nextDueDate(after: LocalDate): LocalDate? {
        var occurrence = Recurrence.first(anchorDate, frequency, schedule, dayOfMonth)
        val lower = maxOf(after, anchorDate, effectiveDate ?: anchorDate)
        repeat(5000) {
            if (occurrence >= lower && isActive(occurrence) && !Skipped.contains(skipped, occurrence)) return occurrence
            occurrence = Recurrence.next(occurrence, frequency, schedule, dayOfMonth)
        }
        return null
    }

    /** Der früheste Termin, der weder gebucht noch übersprungen ist; liegt er in der Vergangenheit, ist er überfällig. */
    fun nextOpenDue(booked: Set<LocalDate>): LocalDate? =
        nextDue(maxOf(anchorDate, effectiveDate ?: anchorDate), booked)

    /** Gibt es vor [today] fällige, noch nicht gebuchte Termine? Eine Pause lässt sie entfallen. */
    fun hasOverdue(transactions: List<Tx>, today: LocalDate): Boolean {
        val booked = transactions.filter { it.fixedCostId.equals(id, ignoreCase = true) }.mapNotNull { it.fixedCostOccurrence }.toSet()
        return plannedPayments(today.minusDays(1), transactions).any { it.date !in booked }
    }

    /**
     * Geht die Termine durch, die weder gebucht noch übersprungen noch pausiert sind, früheste zuerst,
     * bis [body] false liefert. Bei einer Pause ohne Ende gibt es keinen.
     */
    fun forEachOpenOccurrence(booked: Set<LocalDate>, body: (LocalDate) -> Boolean) {
        if (isPaused && pauseUntil == null) return
        val lower = maxOf(anchorDate, effectiveDate ?: anchorDate)
        var occurrence = Recurrence.first(anchorDate, frequency, schedule, dayOfMonth)
        repeat(5000) {
            if (occurrence >= lower && isActive(occurrence) && !Skipped.contains(skipped, occurrence) &&
                occurrence !in booked && !body(occurrence)
            ) return
            occurrence = Recurrence.next(occurrence, frequency, schedule, dayOfMonth)
        }
    }

    companion object {
        fun of(row: Row) = FixedCost(
            id = row.id(),
            householdId = row.str("household_id").orEmpty(),
            budgetId = row.str("budget_id"),
            title = row.str("title").orEmpty(),
            amount = row.dec("amount") ?: BigDecimal.ZERO,
            frequency = Frequency.from(row.str("frequency")),
            schedule = Schedule.from(row.str("schedule")),
            anchorDate = F.date(row.str("anchor_date")) ?: LocalDate.now(),
            effectiveDate = F.date(row.str("configuration_effective_date")),
            dayOfMonth = row.int("day_of_month") ?: 1,
            automatic = row.bool("automatic_booking") ?: true,
            isPaused = row.bool("is_paused") ?: false,
            pauseUntil = F.date(row.str("pause_until")),
            note = row.str("note").orEmpty(),
            skipped = row.str("skipped_occurrences").orEmpty(),
            reminderEnabled = row.bool("reminder_enabled") ?: true,
            createdAt = F.instant(row.str("created_at")),
            installmentTotal = row.dec("total_amount"),
            paidBeforeAmount = row.dec("paid_before_amount") ?: BigDecimal.ZERO,
            paidBeforeCount = row.int("paid_before_count") ?: 0,
        )
    }
}

data class Contribution(
    val id: String,
    val householdId: String,
    val goalId: String,
    val amount: BigDecimal,
    val bookedAt: Instant,
    val note: String,
    val automatic: Boolean,
    /** Der Termin des Sparplans, den die Einzahlung deckt (`occurrence_date`); null bei einer freien Einzahlung. */
    val occurrenceDate: LocalDate? = null,
) {
    /** Der Tag der Einzahlung in [zone], siehe [OccurrenceDay.ofBooking]. */
    fun date(zone: ZoneId = ZoneId.systemDefault()): LocalDate = OccurrenceDay.ofBooking(bookedAt, zone, occurrenceDate)

    companion object {
        fun of(row: Row) = Contribution(
            id = row.id(),
            householdId = row.str("household_id").orEmpty(),
            goalId = row.str("savings_goal_id").orEmpty(),
            amount = row.dec("amount") ?: BigDecimal.ZERO,
            bookedAt = F.instant(row.str("booked_at")) ?: Instant.EPOCH,
            note = row.str("note").orEmpty(),
            automatic = row.bool("automatic") ?: false,
            occurrenceDate = F.date(row.str("occurrence_date")),
        )
    }
}

data class Goal(
    val id: String,
    val householdId: String,
    val budgetId: String?,
    val fixedCostId: String?,
    val name: String,
    val isReserve: Boolean,
    val targetAmount: BigDecimal?,
    val targetDate: LocalDate?,
    val contributionAmount: BigDecimal,
    val automatic: Boolean,
    val frequency: Frequency,
    val anchorDate: LocalDate,
    val iconName: String,
    val colorHex: String,
    val sortOrder: Int,
    val isArchived: Boolean,
    val contributions: List<Contribution>,
    val schedule: Schedule = Schedule.FIXED_DAY,
    val dayOfMonth: Int = 1,
    val skipped: String = "",
    val note: String = "",
) {
    val saved: BigDecimal get() = contributions.fold(BigDecimal.ZERO) { sum, c -> sum + c.amount }

    fun saved(asOf: LocalDate, zone: ZoneId = ZoneId.systemDefault()): BigDecimal =
        contributions.filter { it.date(zone) <= asOf }.fold(BigDecimal.ZERO) { sum, c -> sum + c.amount }

    /**
     * Was von diesem Sparziel eine Fixkoste zum Termin [due] decken kann: der Stand am Termin, höchstens der heutige
     * Gesamtstand, nie unter null. So macht eine nachträgliche Buchung das Ziel nicht negativ, wenn inzwischen
     * ausgezahlt wurde.
     */
    fun coverable(due: LocalDate, zone: ZoneId = ZoneId.systemDefault()): BigDecimal =
        saved(due, zone).min(saved).max(BigDecimal.ZERO)

    val progress: Double
        get() = targetAmount?.takeIf { it.signum() > 0 }?.let { (saved.toDouble() / it.toDouble()).coerceIn(0.0, 1.0) } ?: 0.0

    companion object {
        fun of(row: Row, contributions: List<Contribution>) = Goal(
            id = row.id(),
            householdId = row.str("household_id").orEmpty(),
            budgetId = row.str("budget_id"),
            fixedCostId = row.str("fixed_cost_id"),
            name = row.str("name").orEmpty(),
            isReserve = row.str("type") == "reserve",
            targetAmount = row.dec("target_amount"),
            targetDate = F.date(row.str("target_date")),
            contributionAmount = row.dec("contribution_amount") ?: BigDecimal.ZERO,
            automatic = row.bool("automatic_booking") ?: false,
            frequency = Frequency.from(row.str("frequency")),
            anchorDate = F.date(row.str("anchor_date")) ?: LocalDate.now(),
            iconName = row.str("icon_name") ?: "banknote",
            colorHex = row.str("icon_color_hex") ?: "#34C759",
            sortOrder = row.int("sort_order") ?: 0,
            isArchived = row.bool("is_archived") ?: false,
            contributions = contributions,
            schedule = Schedule.from(row.str("schedule")),
            dayOfMonth = row.int("day_of_month") ?: 1,
            skipped = row.str("skipped_occurrences").orEmpty(),
            note = row.str("note").orEmpty(),
        )
    }
}

/** Alles, was die Oberfläche anzeigt, in einem Stand. */
data class Snapshot(
    val households: List<Household> = emptyList(),
    val budgets: List<Budget> = emptyList(),
    val fixedCosts: List<FixedCost> = emptyList(),
    val goals: List<Goal> = emptyList(),
    val transactions: List<Tx> = emptyList(),
    val allocations: Map<Pair<String, YearMonth>, BigDecimal> = emptyMap(),
) {
    fun household(id: String?) = households.firstOrNull { it.id == id }
    fun budget(id: String?) = budgets.firstOrNull { it.id == id }
    fun goal(id: String?) = goals.firstOrNull { it.id == id }
    fun fixedCost(id: String?) = fixedCosts.firstOrNull { it.id == id }

    /** Das Monatsbudget eines Bereichs: Monatswert, sonst der Standardwert. */
    fun monthlyBudget(household: Household, month: YearMonth): BigDecimal =
        allocations[household.id to month] ?: household.standardMonthlyBudget

    /** Das wirksame Monatsbudget: ohne eigenen Wert die Summe der Limits. */
    fun effectiveMonthlyBudget(household: Household, month: YearMonth): BigDecimal {
        val configured = monthlyBudget(household, month)
        if (configured.signum() > 0) return configured
        return budgets.filter { it.householdId == household.id && countsTowardsLimit(it, month) }
            .fold(BigDecimal.ZERO) { sum, b -> sum + b.limitIn(month) }
    }

    /**
     * Ob das Limit eines Budgets in den Monat zählt. Das Beenden ändert die Vergangenheit nicht: Es zählt in Monaten
     * mit eigenen Buchungen, sonst bis zu dem Monat, in dem es beendet wurde, und nach dem Wiederherstellen nicht in
     * der Lücke dazwischen. Ohne Archivdatum zählen nur die Buchungen. Ein neues zählt ab dem Monat, in dem es
     * angelegt wurde.
     */
    fun countsTowardsLimit(budget: Budget, month: YearMonth, zone: ZoneId = ZoneId.systemDefault()): Boolean {
        val paused = BudgetPauses.contains(budget.pausedPeriods, month)
        if (hasBookings(budget.id, month, zone)) return true
        if (paused) return false
        if (!BudgetLimits.exists(month, budget.limitHistory, YearMonth.now(zone))) return false
        if (!budget.isArchived) return true
        return budget.archivedAt?.let { month <= YearMonth.from(it.atZone(zone)) } == true
    }

    /** Hat das Budget Buchungen in diesem Monat? Davon hängt ab, ab wann ein beendetes fehlt. */
    fun hasBookings(budgetId: String, month: YearMonth, zone: ZoneId = ZoneId.systemDefault()): Boolean =
        transactions.any { it.budgetId == budgetId && YearMonth.from(it.date(zone)) == month }

    /** Zeigt eine Buchung, Fixkoste, Ratenzahlung oder ein Sparziel auf das Budget? Nur ein unbenutztes wird ganz gelöscht. */
    fun isBudgetUsed(budgetId: String): Boolean =
        transactions.any { it.budgetId == budgetId } || fixedCosts.any { it.budgetId == budgetId } || goals.any { it.budgetId == budgetId }

    /** Die Budgets eines Monats, in früheren also auch beendete und gelöschte; ohne [household] alle Bereiche. */
    fun budgetsIn(month: YearMonth, household: String? = null, zone: ZoneId = ZoneId.systemDefault()): List<Budget> =
        budgets.filter { (household == null || it.householdId == household) && countsTowardsLimit(it, month, zone) }

    /** Das Archiv: beendete Budgets ohne die gelöschten, zuletzt beendete zuerst. */
    fun archivedBudgets(household: String? = null): List<Budget> =
        budgets.filter { it.isArchived && !it.isHidden && (household == null || it.householdId == household) }
            .sortedByDescending { it.archivedAt ?: Instant.EPOCH }

    fun used(householdId: String?, month: YearMonth): BigDecimal =
        transactions.filter { (householdId == null || it.householdId == householdId) && YearMonth.from(it.date) == month }
            .fold(BigDecimal.ZERO) { sum, t -> sum + impact(t) }

    /** Fixkosten-Buchungen zählen nicht, wenn das Budget sie ausnimmt. */
    fun impact(t: Tx): BigDecimal = budget(t.budgetId).impact(t)

    fun budgetUsage(budgetId: String, month: YearMonth): BigDecimal =
        transactions.filter { it.budgetId == budgetId && YearMonth.from(it.date) == month }
            .fold(BigDecimal.ZERO) { sum, t -> sum + impact(t) }
}

private val MC = java.math.MathContext.DECIMAL128

/**
 * Die nächsten Fixkosten-Termine eines Monats für die Übersicht, ohne gebuchte Termine.
 * `booked` sind Paare aus Fixkosten-ID und Termin.
 */
fun upcomingFixedCosts(
    costs: List<FixedCost>,
    booked: Set<Pair<String, LocalDate?>>,
    month: java.time.YearMonth,
    limit: Int = 3,
    transactions: List<Tx> = emptyList(),
): List<Pair<FixedCost, LocalDate>> =
    // `occurrences` lässt Termine in einer laufenden Pause schon aus; eine abgelaufene Pause zählt nicht mehr.
    costs
        .flatMap { c ->
            c.plannedPayments(month.atEndOfMonth(), transactions, month.atDay(1))
                .filter { (c.id to it.date) !in booked }
                // Mit dem Betrag dieses Termins: Die letzte Rate ist kleiner.
                .map { c.copy(amount = it.amount) to it.date }
        }
        .sortedBy { it.second }.take(limit)
