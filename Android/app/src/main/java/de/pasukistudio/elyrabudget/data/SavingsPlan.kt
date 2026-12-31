package de.pasukistudio.elyrabudget.data

import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId

/** Regeln des automatischen Sparplans, wie `SavingsGoalScheduler` und `SavingsRepository` in der iOS-App. */
object SavingsPlan {
    /**
     * Was bis zum Ziel noch fehlt, oder null, wenn der Plan unbegrenzt läuft
     * (Rücklage oder Sparziel ohne Zielbetrag).
     */
    fun remaining(isReserve: Boolean, target: BigDecimal?, saved: BigDecimal): BigDecimal? =
        if (!isReserve && target != null && target.signum() > 0) target - saved else null

    /**
     * Der erste Termin ab heute (und nicht vor `anchor`): Ein geänderter oder
     * wiederhergestellter Plan läuft ab dem nächsten Termin weiter und bucht
     * nichts rückwirkend nach.
     */
    fun nextAnchor(anchor: LocalDate, frequency: Frequency, schedule: Schedule, dayOfMonth: Int, today: LocalDate): LocalDate {
        val lowerBound = maxOf(anchor, today)
        var date = Recurrence.first(anchor, frequency, schedule, dayOfMonth)
        var guard = 0
        while (date < lowerBound && guard < 5000) {
            guard++
            date = Recurrence.next(date, frequency, schedule, dayOfMonth)
        }
        return maxOf(date, lowerBound)
    }

    /**
     * Termine vor diesem Tag werden nicht mehr gebucht, weil das Ziel nach ihnen voll war: heute, solange es
     * voll ist, sonst der Tag, an dem der Stand zuletzt unter den Zielbetrag fiel. Null, wenn es nie voll war.
     */
    fun resumeDate(goal: Goal, today: LocalDate, zone: ZoneId): LocalDate? {
        val target = goal.targetAmount?.takeIf { !goal.isReserve && it.signum() > 0 } ?: return null
        var saved = BigDecimal.ZERO
        var full = false
        var resume: LocalDate? = null
        for ((day, contributions) in goal.contributions.groupBy { it.bookedAt.localDate(zone) }.toSortedMap()) {
            if (day > today) break
            saved = contributions.fold(saved) { sum, c -> sum + c.amount }
            if (full && saved < target) resume = day
            full = saved >= target
        }
        return if (full) today else resume
    }

    /**
     * Die übersprungenen Termine des Ziels samt denen, die [resumeDate] ausschließt. Vor jeder Änderung an Zielbetrag
     * oder Sparverlauf festhalten: Danach könnten sie wieder offen aussehen.
     */
    fun skippedWithPassed(goal: Goal, today: LocalDate, zone: ZoneId): String {
        val resume = resumeDate(goal, today, zone) ?: return goal.skipped
        val booked = goal.contributions.filter { it.amount.signum() > 0 }.mapNotNull { it.occurrenceDate }.toSet()
        val passed = Recurrence.dates(
            goal.anchorDate, goal.frequency, goal.schedule, goal.dayOfMonth, goal.anchorDate, resume.minusDays(1),
        ) { it !in booked && !Skipped.contains(goal.skipped, it) }
        return if (passed.isEmpty()) goal.skipped else Skipped.adding(goal.skipped, passed)
    }

    /**
     * Der Start, den der Editor beim Einschalten von „Automatisch sparen“ zeigt: der Termin, der als erster gebucht
     * wird, statt des alten Starts in der Vergangenheit.
     */
    fun startWhenSwitchedOn(existing: Goal?, anchor: LocalDate, frequency: Frequency, schedule: Schedule, today: LocalDate): LocalDate =
        if (existing == null || existing.automatic || anchor >= today) anchor
        else nextAnchor(anchor, frequency, schedule, existing.dayOfMonth, today)
}
