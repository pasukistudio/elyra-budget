package de.pasukistudio.elyrabudget.data

import java.math.BigDecimal
import java.math.RoundingMode
import java.time.LocalDate

/** Eine noch zu buchende Zahlung einer Fixkoste. */
data class PlannedPayment(val date: LocalDate, val amount: BigDecimal)

/**
 * Was von einer Ratenzahlung (Fixkoste mit Gesamtbetrag) offen ist, wie `InstallmentSchedule` in iOS.
 * Nichts davon wird gespeichert: Es folgt aus Gesamtbetrag, vorher Bezahltem und den Buchungen, die auf
 * den Plan zeigen. Eine gelöschte oder geänderte Buchung zählt also sofort und auf jedem Gerät.
 */
data class InstallmentSchedule(
    val total: BigDecimal,
    /** Vorher bezahlt plus jede gebuchte Ausgabe des Plans, Raten und Sonderzahlungen. */
    val paid: BigDecimal,
    /** Gebuchte Raten plus die vorher bezahlten; Sonderzahlungen sind keine Rate. */
    val paidCount: Int,
    val bookedCount: Int,
    val bookedAmount: BigDecimal,
    val specialAmount: BigDecimal,
    /**
     * Die noch zu buchenden Raten, früheste zuerst, überfällige eingeschlossen. Die letzte ist nur der Rest.
     * Leer, wenn abbezahlt, und während einer Pause ohne Ende.
     */
    val upcoming: List<PlannedPayment>,
) {
    val open: BigDecimal get() = (total - paid).max(BigDecimal.ZERO)
    /** Mehr als der Gesamtbetrag, etwa nachdem zwei Geräte offline gebucht haben. */
    val overpaid: BigDecimal get() = (paid - total).max(BigDecimal.ZERO)
    val isPaidOff: Boolean get() = open.signum() == 0
    val endDate: LocalDate? get() = upcoming.lastOrNull()?.date
    /** Raten insgesamt; null, solange sich kein Ende nennen lässt. */
    val totalCount: Int? get() = if (isPaidOff || upcoming.isNotEmpty()) paidCount + upcoming.size else null

    companion object {
        /** Null ohne Gesamtbetrag. [additionalPayment] zeigt, was eine Sonderzahlung ändern würde. */
        fun of(cost: FixedCost, transactions: List<Tx>, additionalPayment: BigDecimal = BigDecimal.ZERO): InstallmentSchedule? {
            val total = cost.installmentTotal ?: return null
            val bookings = transactions.filter { it.fixedCostId.equals(cost.id, ignoreCase = true) }
            val expenses = bookings.filter { it.type == TransactionType.EXPENSE }
            val paid = expenses.fold(cost.paidBeforeAmount + additionalPayment) { sum, t -> sum + t.amount.abs() }
            val booked = bookings.mapNotNull { it.fixedCostOccurrence }.toSet()

            val upcoming = mutableListOf<PlannedPayment>()
            var remaining = (total - paid).max(BigDecimal.ZERO)
            if (remaining.signum() > 0 && cost.amount.signum() > 0) {
                cost.forEachOpenOccurrence(booked) { date ->
                    val amount = cost.amount.min(remaining)
                    upcoming += PlannedPayment(date, amount)
                    remaining -= amount
                    remaining.signum() > 0
                }
            }
            val rates = expenses.filter { it.fixedCostOccurrence != null }
            fun sum(items: List<Tx>) = items.fold(BigDecimal.ZERO) { sum, t -> sum + t.amount.abs() }
            return InstallmentSchedule(
                total = total, paid = paid,
                paidCount = cost.paidBeforeCount + rates.size,
                bookedCount = rates.size,
                bookedAmount = sum(rates),
                specialAmount = sum(expenses.filter { it.fixedCostOccurrence == null }),
                upcoming = upcoming,
            )
        }

        /** Die Rate bei vorgegebener Anzahl: auf Cent aufgerundet, die letzte ist die kleinere. */
        fun rate(total: BigDecimal, count: Int): BigDecimal =
            if (count <= 0 || total.signum() <= 0) BigDecimal.ZERO
            else total.divide(BigDecimal(count), 2, RoundingMode.UP)
    }
}

/**
 * Die Zahlungen von [from] bis [through] mit ihren Beträgen. Eine Fixkoste wiederholt sich ohne Ende und
 * nennt auch gebuchte Termine; eine Ratenzahlung nennt nur Offenes und endet, wenn alles bezahlt ist.
 */
fun FixedCost.plannedPayments(through: LocalDate, transactions: List<Tx>, from: LocalDate? = null): List<PlannedPayment> {
    val plan = InstallmentSchedule.of(this, transactions)
        ?: return occurrences(through, from).map { PlannedPayment(it, amount) }
    return plan.upcoming.filter { it.date <= through && (from == null || it.date >= from) }
}

/** Der früheste Termin, der weder gebucht noch übersprungen ist; liegt er in der Vergangenheit, ist er überfällig. */
fun FixedCost.nextOpenDue(transactions: List<Tx>): LocalDate? {
    InstallmentSchedule.of(this, transactions)?.let { return it.upcoming.firstOrNull()?.date }
    return nextOpenDue(transactions.filter { it.fixedCostId.equals(id, ignoreCase = true) }.mapNotNull { it.fixedCostOccurrence }.toSet())
}

/** [FixedCost.monthlyEquivalent], aber nichts für Abbezahltes und nie mehr als der Rest. */
fun FixedCost.monthlyAmount(transactions: List<Tx>): BigDecimal {
    val plan = InstallmentSchedule.of(this, transactions) ?: return monthlyEquivalent
    return monthlyEquivalent.min(plan.open)
}

/** Was die nächsten zwölf Monate kosten; bei einer Ratenzahlung höchstens der Rest. */
fun FixedCost.yearlyAmount(transactions: List<Tx>): BigDecimal {
    val yearly = monthlyEquivalent * BigDecimal(12)
    val plan = InstallmentSchedule.of(this, transactions) ?: return yearly
    return yearly.min(plan.open)
}
