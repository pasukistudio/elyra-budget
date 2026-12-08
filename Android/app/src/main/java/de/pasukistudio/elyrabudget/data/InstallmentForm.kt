package de.pasukistudio.elyrabudget.data

import java.math.BigDecimal
import java.time.LocalDate

/** Was jemand für eine Ratenzahlung eingibt und was daraus folgt, wie `InstallmentForm` in iOS. */
data class InstallmentForm(
    val total: BigDecimal? = null,
    val mode: Mode = Mode.RATE,
    val rateInput: BigDecimal? = null,
    /** Raten insgesamt, die vorher bezahlten eingeschlossen. */
    val countInput: Int? = null,
    val paidBeforeCount: Int = 0,
    /** Bei einem bestehenden Plan Anzahl und Betrag, wie gespeichert; gilt, solange die Anzahl gleich bleibt. */
    val storedPaidBefore: Pair<Int, BigDecimal>? = null,
) {
    enum class Mode(val title: String) { RATE("Rate"), COUNT("Anzahl") }

    val rate: BigDecimal?
        get() = when (mode) {
            Mode.RATE -> rateInput
            Mode.COUNT -> if (total == null || countInput == null || countInput <= 0) null else InstallmentSchedule.rate(total, countInput)
        }

    val paidBeforeAmount: BigDecimal
        get() = storedPaidBefore?.takeIf { it.first == paidBeforeCount }?.second
            ?: (rate ?: BigDecimal.ZERO) * BigDecimal(paidBeforeCount)

    /** Warum sich das nicht speichern lässt, oder null. Leere Felder werden hier nicht genannt. */
    val problem: String?
        get() {
            val total = total ?: return null
            val rate = rate ?: return null
            return when {
                total.signum() <= 0 -> "Der Gesamtbetrag muss über null liegen."
                rate.signum() <= 0 -> "Die Rate muss über null liegen."
                rate > total -> "Die Rate ist höher als der Gesamtbetrag."
                paidBeforeAmount >= total -> "Damit wäre schon alles bezahlt."
                total - paidBeforeAmount > rate * BigDecimal(MAXIMUM_RATES) -> "Das wären mehr als $MAXIMUM_RATES Raten."
                else -> null
            }
        }

    val isComplete: Boolean get() = total != null && rate != null && problem == null

    companion object {
        /** Mehr Raten sind ein Tippfehler. */
        const val MAXIMUM_RATES = 600
    }
}

/** Wie der Stand einer Ratenzahlung in Worten heißt, wie `InstallmentText` in iOS. */
object InstallmentText {
    fun status(plan: InstallmentSchedule, money: (BigDecimal) -> String): String = when {
        plan.overpaid.signum() > 0 -> "${money(plan.overpaid)} zu viel gezahlt"
        plan.isPaidOff -> "Abbezahlt"
        else -> "Noch ${money(plan.open)} offen"
    }

    /** „3 von 12“, oder nur die Zahl, solange sich kein Ende nennen lässt. */
    fun count(plan: InstallmentSchedule): String = plan.totalCount?.let { "${plan.paidCount} von $it" } ?: "${plan.paidCount}"

    fun rates(count: Int): String = if (count == 1) "1 Rate" else "$count Raten"

    /** Sagt, was das Speichern gleich bucht oder fällig lässt, oder null, wenn noch nichts fällig ist. */
    fun dueNotice(
        plan: InstallmentSchedule, automatic: Boolean, isNew: Boolean, money: (BigDecimal) -> String, today: LocalDate = LocalDate.now(),
    ): String? {
        val due = plan.upcoming.filter { it.date <= today }
        if (due.isEmpty()) return null
        val sum = due.fold(BigDecimal.ZERO) { sum, payment -> sum + payment.amount }
        val one = due.size == 1
        if (!automatic) {
            return if (one) "Eine Rate über ${money(sum)} ist sofort fällig." else "${due.size} Raten über zusammen ${money(sum)} sind sofort fällig."
        }
        val booked = if (one) "Die Rate von heute (${money(sum)}) wird beim Speichern gebucht"
        else "${due.size} Raten (${money(sum)}) werden beim Speichern gebucht"
        val left = "$booked, danach sind noch ${money((plan.open - sum).max(BigDecimal.ZERO))} offen."
        if (!isNew || plan.paidCount <= 0) return left
        return "$left Ist sie schon unter „Schon bezahlt“ gezählt, wähle als nächste Rate den Folgemonat."
    }

    /** „Noch 9 Raten, die letzte über …“ für das, was eingegeben ist. */
    fun preview(plan: InstallmentSchedule, money: (BigDecimal) -> String, date: (LocalDate) -> String): String? {
        if (plan.overpaid.signum() > 0) return "Damit ist alles bezahlt, ${money(plan.overpaid)} zu viel."
        if (plan.isPaidOff) return "Damit ist alles bezahlt."
        val last = plan.upcoming.lastOrNull() ?: return null
        return if (plan.upcoming.size == 1) "Noch eine Rate über ${money(last.amount)} am ${date(last.date)}."
        else "Noch ${plan.upcoming.size} Raten, die letzte über ${money(last.amount)} am ${date(last.date)}."
    }

    fun progress(plan: InstallmentSchedule): Double =
        if (plan.total.signum() <= 0) 0.0 else (plan.paid.toDouble() / plan.total.toDouble()).coerceIn(0.0, 1.0)
}
