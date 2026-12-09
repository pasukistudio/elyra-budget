package de.pasukistudio.elyrabudget.data

import androidx.annotation.StringRes
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import java.math.BigDecimal
import java.math.RoundingMode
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
    /** In einem Betragsfeld steht etwas, das sich nicht als Betrag lesen lässt. */
    val unreadable: Boolean = false,
) {
    enum class Mode(@StringRes private val titleRes: Int) {
        RATE(R.string.editors_mode_rate), COUNT(R.string.editors_mode_count);

        val title: String get() = Texts.s(titleRes)
    }

    val rate: BigDecimal?
        get() = when (mode) {
            // Der Server rechnet in Cent (numeric(14,2)).
            Mode.RATE -> rateInput?.cents()
            Mode.COUNT -> if (total == null || countInput == null || countInput <= 0) null else InstallmentSchedule.rate(total, countInput)
        }

    val paidBeforeAmount: BigDecimal
        get() = storedPaidBefore?.takeIf { it.first == paidBeforeCount }?.second
            ?: (rate ?: BigDecimal.ZERO) * BigDecimal(paidBeforeCount)

    /** Warum sich das nicht speichern lässt, oder null. Leere Felder werden hier nicht genannt. */
    val problem: String?
        get() {
            if (unreadable) return Texts.s(R.string.editors_form_unreadable)
            val total = total ?: return null
            val rate = rate ?: return null
            return when {
                total.signum() <= 0 -> Texts.s(R.string.editors_form_total_zero)
                rate.signum() <= 0 -> Texts.s(R.string.editors_form_rate_zero)
                rate > total -> Texts.s(R.string.editors_form_rate_high)
                paidBeforeAmount >= total -> Texts.s(R.string.editors_form_all_paid)
                total - paidBeforeAmount > rate * BigDecimal(MAXIMUM_RATES) -> Texts.s(R.string.editors_form_too_many, MAXIMUM_RATES)
                else -> null
            }
        }

    val isComplete: Boolean get() = total != null && rate != null && problem == null

    companion object {
        /** Mehr Raten sind ein Tippfehler. */
        const val MAXIMUM_RATES = 600
    }
}

/** Ein Betrag in ganzen Cent. */
fun BigDecimal.cents(): BigDecimal = setScale(2, RoundingMode.HALF_UP)

/**
 * Ein getippter oder eingefügter Betrag, auch mit Tausendertrennzeichen („1.234,56“). Ein Punkt vor genau
 * drei Ziffern trennt Tausender, sonst gilt er als Komma. Mehr als zwei Nachkommastellen ergeben null,
 * statt still etwas abzuschneiden.
 */
fun parseTypedAmount(text: String): BigDecimal? {
    val input = text.filterNot { it.isWhitespace() }
    if (input.none { it.isDigit() } || !input.all { it.isDigit() || it == '.' || it == ',' }) return null
    val thousandsOnly = Regex("[1-9]\\d{0,2}(\\.\\d{3})+")
    val last = maxOf(input.lastIndexOf(','), input.lastIndexOf('.'))
    if (last < 0) return input.toBigDecimal()
    if (thousandsOnly.matches(input)) return input.replace(".", "").toBigDecimal()
    val separator = input[last]
    val whole = input.substring(0, last)
    val decimals = input.substring(last + 1)
    if (decimals.length > 2 || separator in whole) return null
    val grouping = if (separator == ',') '.' else ','
    if (grouping in whole && !Regex("\\d{1,3}(\\$grouping\\d{3})+").matches(whole)) return null
    return "${whole.replace(grouping.toString(), "").ifEmpty { "0" }}.${decimals.ifEmpty { "0" }}".toBigDecimal()
}

/** Wie der Stand einer Ratenzahlung in Worten heißt, wie `InstallmentText` in iOS. */
object InstallmentText {
    fun status(plan: InstallmentSchedule, money: (BigDecimal) -> String): String = when {
        plan.overpaid.signum() > 0 -> Texts.s(R.string.editors_status_overpaid, money(plan.overpaid))
        plan.isPaidOff -> Texts.s(R.string.editors_status_paid_off)
        else -> Texts.s(R.string.editors_status_open, money(plan.open))
    }

    /** „3 von 12“, oder nur die Zahl, solange sich kein Ende nennen lässt. */
    fun count(plan: InstallmentSchedule): String = plan.totalCount?.let { Texts.s(R.string.editors_count_of, plan.paidCount, it) } ?: "${plan.paidCount}"

    fun rates(count: Int): String = Texts.n(R.plurals.editors_rates, count)

    /** Sagt, was das Speichern gleich bucht oder fällig lässt, oder null, wenn noch nichts fällig ist. */
    fun dueNotice(
        plan: InstallmentSchedule, automatic: Boolean, isNew: Boolean, money: (BigDecimal) -> String, today: LocalDate = LocalDate.now(),
    ): String? {
        val due = plan.upcoming.filter { it.date <= today }
        if (due.isEmpty()) return null
        val sum = due.fold(BigDecimal.ZERO) { sum, payment -> sum + payment.amount }
        val one = due.size == 1
        if (!automatic) {
            return if (one) Texts.s(R.string.editors_due_one_manual, money(sum)) else Texts.s(R.string.editors_due_many_manual, due.size, money(sum))
        }
        val remaining = money((plan.open - sum).max(BigDecimal.ZERO))
        val left = if (one) Texts.s(R.string.editors_due_booked_one, money(sum), remaining)
        else Texts.s(R.string.editors_due_booked_many, due.size, money(sum), remaining)
        if (!isNew || plan.paidCount <= 0) return left
        return "$left ${Texts.s(R.string.editors_due_counted)}"
    }

    /** „Noch 9 Raten, die letzte über …“ für das, was eingegeben ist. */
    fun preview(plan: InstallmentSchedule, money: (BigDecimal) -> String, date: (LocalDate) -> String): String? {
        if (plan.overpaid.signum() > 0) return Texts.s(R.string.editors_preview_overpaid, money(plan.overpaid))
        if (plan.isPaidOff) return Texts.s(R.string.editors_special_all)
        val last = plan.upcoming.lastOrNull() ?: return null
        return if (plan.upcoming.size == 1) Texts.s(R.string.editors_preview_one, money(last.amount), date(last.date))
        else Texts.s(R.string.editors_preview_many, plan.upcoming.size, money(last.amount), date(last.date))
    }

    fun progress(plan: InstallmentSchedule): Double =
        if (plan.total.signum() <= 0) 0.0 else (plan.paid.toDouble() / plan.total.toDouble()).coerceIn(0.0, 1.0)
}
