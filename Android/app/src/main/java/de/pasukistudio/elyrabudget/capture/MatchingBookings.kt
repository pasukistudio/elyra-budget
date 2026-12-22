package de.pasukistudio.elyrabudget.capture

import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.Tx
import java.math.BigDecimal
import java.time.LocalDate
import java.time.temporal.ChronoUnit
import kotlin.math.abs

/** Buchungen, die der Kauf auf einem geteilten Beleg schon sein können. */
object MatchingBookings {
    /** Ausgaben über diesen Betrag, höchstens drei Tage entfernt, die nächste zuerst. */
    fun find(amount: BigDecimal, date: LocalDate, currency: String, snapshot: Snapshot): List<Tx> {
        val areas = snapshot.households.filter { !it.isArchived && it.currency == currency }.map { it.id }.toSet()
        fun distance(tx: Tx) = abs(ChronoUnit.DAYS.between(date, tx.date))
        return snapshot.transactions
            // Beim Aufrunden steht der bezahlte Betrag daneben.
            .filter { it.type == TransactionType.EXPENSE && it.householdId in areas && (it.roundUpOriginal ?: it.amount).abs().compareTo(amount) == 0 && distance(it) <= 3 }
            .sortedBy(::distance)
    }
}
