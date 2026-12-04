package de.pasukistudio.elyrabudget.data

import java.math.BigDecimal
import java.time.LocalDate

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
}
