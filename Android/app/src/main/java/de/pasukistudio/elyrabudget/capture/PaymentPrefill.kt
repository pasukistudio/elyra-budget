package de.pasukistudio.elyrabudget.capture

import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.Budget
import de.pasukistudio.elyrabudget.data.Currencies
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.TransactionType
import java.io.File
import java.math.BigDecimal
import java.math.RoundingMode
import java.text.NumberFormat
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.Currency
import java.util.Locale

/** Liest Beträge in deutscher („1.234,56“) und englischer Schreibweise („1,234.56“), wie `AmountParser` in iOS. */
internal object AmountParser {
    /** Mehr nimmt der Server nicht an (`numeric(14,2)`). */
    private val maximum = BigDecimal("999999999999.99")

    fun parse(text: String): BigDecimal? {
        var value = text.filterNot { it.isWhitespace() || it == '\'' || it == '’' }.replace('\u2212', '-')
        // Kontoauszüge stellen das Minus oft nach hinten: „12,50-“.
        if (value.length > 1 && value.endsWith("-") && value[0] != '-' && value[0] != '+') value = "-" + value.dropLast(1)
        if (value.none { it in '0'..'9' } || !value.all { it in '0'..'9' || it in ".,+-" }) return null
        if (value.drop(1).any { it == '-' || it == '+' }) return null

        val separators = value.filter { it == '.' || it == ',' }
        val decimal = when {
            // Das weiter rechts trennt die Nachkommastellen.
            separators.toSet().size == 2 -> separators.last()
            separators.length == 1 -> {
                val (before, after) = value.split(separators[0]).let { it[0].filter(Char::isDigit) to it[1] }
                // Beträge haben höchstens zwei Nachkommastellen, „1.800“ ist also 1800.
                separators[0].takeUnless { after.length == 3 && before.isNotEmpty() && before != "0" }
            }
            else -> null
        }
        val normalized = buildString {
            for (c in value) if (c == decimal) append('.') else if (c != '.' && c != ',') append(c)
        }
        return normalized.toBigDecimalOrNull()?.takeIf { it.abs() <= maximum }
    }
}

/**
 * Der Betrag einer Zahlung, wie ihn eine Automation übergibt: Text, der ein Währungszeichen oder einen Code tragen
 * kann („12,50 €“, „$4.99“, „CHF 1’200.00“).
 *
 * @property value fehlt, wenn der Text keinen Betrag über null enthält.
 * @property currencies wofür Zeichen oder Code stehen können; null ohne, leer bei einer Währung, die die App nicht führt.
 */
data class PaymentAmount(val value: BigDecimal?, val currencies: Set<String>?) {
    companion object {
        private const val NUMBER = "0123456789.,+-\u2212'’"
        private const val SIGNS = "+-\u2212"

        fun parse(text: String, locale: Locale = Locale.getDefault()): PaymentAmount {
            // Leerzeichen und unsichtbare Richtungszeichen kommen mit formatierten Beträgen.
            val cleaned = text.filterNot { it.isWhitespace() || it == '\u00A0' || it == '\u202F' || it.isISOControl() || it.category == CharCategory.FORMAT }
            var start = cleaned.indexOfFirst { it in '0'..'9' }
            if (start < 0) return PaymentAmount(null, null)
            var end = cleaned.indexOfLast { it in '0'..'9' } + 1
            // Ein Vorzeichen oder Trennzeichen, das zur Zahl gehört: „-,50“, „12,50-“.
            while (start > 0 && cleaned[start - 1] in NUMBER) start--
            while (end < cleaned.length && cleaned[end] in NUMBER) end++
            var number = cleaned.substring(start, end)
            // Das Vorzeichen kann vor der Währung stehen: „-€12.50“.
            var marker = (cleaned.substring(0, start) + cleaned.substring(end)).trim { it in SIGNS }
            // „Fr.12.50“: Der Punkt gehört zur Abkürzung.
            if (marker.equals("fr", ignoreCase = true)) number = number.removePrefix(".")
            marker = marker.trim('.')
            val amount = AmountParser.parse(number)?.abs()?.setScale(2, RoundingMode.HALF_UP)
            return PaymentAmount(amount?.takeIf { it.signum() > 0 }, if (marker.isEmpty()) null else currencies(marker, locale))
        }

        private fun currencies(marker: String, locale: Locale): Set<String> {
            val own = runCatching { Currency.getInstance(locale).currencyCode }.getOrNull().orEmpty()
            val upper = marker.uppercase(Locale.ROOT)
            if (Currencies.valid(upper) != null) return setOf(upper)
            return when (upper) {
                "€" -> setOf("EUR")
                // Das bloße Zeichen meint den eigenen Dollar; jeder andere trägt Buchstaben, außer dem der USA.
                "$" -> setOf(if (own in listOf("USD", "CAD", "AUD", "NZD")) own else "USD")
                "US$" -> setOf("USD")
                "CA$", "C$" -> setOf("CAD")
                "A$", "AU$" -> setOf("AUD")
                "NZ$" -> setOf("NZD")
                "£" -> setOf("GBP")
                "FR" -> setOf("CHF")
                "KR" -> if (own in listOf("SEK", "NOK", "DKK")) setOf(own) else setOf("SEK", "NOK", "DKK")
                "ZŁ" -> setOf("PLN")
                "KČ" -> setOf("CZK")
                else -> emptySet()
            }
        }
    }
}

/** Was eine Zahlung oder ein geteilter Beleg in eine neue Buchung einträgt. Gespeichert wird erst durch die Person. */
data class PaymentPrefill(
    /** Eindeutig je Zahlung oder Beleg, damit genau der geschlossene Editor sie erledigt. */
    val id: String,
    val title: String,
    val note: String,
    val date: LocalDate,
    val amount: PaymentAmount,
    /** Der Betrag, wie er ankam, falls er nicht übernommen wird. */
    val amountText: String,
    /** Die geteilte Datei im Eingang. */
    val receipt: File? = null,
    /** Falsch, wenn der Beleg kein Datum nennt; dann steht heute da. */
    val dateRecognized: Boolean = true,
) {
    /** Ohne Zeichen oder Code gilt der Betrag in der Währung des Bereichs. */
    fun fits(currency: String): Boolean = amount.currencies?.contains(currency) ?: true

    /** Der einzutragende Betrag; keiner bei anderer Währung, umgerechnet wird nie. */
    fun amountFor(currency: String): BigDecimal? = if (fits(currency)) amount.value else null

    /** Was der Editor zu einem Betrag sagt, den er nicht oder nur unter Vorbehalt übernommen hat. */
    fun amountNotice(currency: String): String? = when {
        !fits(currency) -> Texts.s(R.string.capture_notice_currency, amountText, currency)
        amount.value == null && amountText.isNotEmpty() -> Texts.s(R.string.capture_notice_unreadable, amountText)
        amount.value == null && receipt != null -> Texts.s(R.string.capture_notice_receipt_amount)
        amount.value != null && amount.currencies == null -> Texts.s(R.string.capture_notice_no_currency, currency)
        else -> null
    }

    /** Der gewählte Bereich, außer die Währung passt nur zu einem anderen. */
    fun area(selected: Household?, areas: List<Household>): Household? {
        val candidates = (listOfNotNull(selected) + areas).filter { !it.isArchived }
        return candidates.firstOrNull { fits(it.currency) } ?: candidates.firstOrNull()
    }

    /** Das Budget der letzten Ausgabe beim selben Händler in diesem Bereich. */
    fun budget(area: Household?, snapshot: Snapshot): Budget? {
        if (area == null || title.isEmpty()) return null
        val active = snapshot.budgets.filter { it.householdId == area.id && !it.isArchived }.associateBy { it.id }
        return snapshot.transactions
            .filter { it.householdId == area.id && it.type == TransactionType.EXPENSE && it.budgetId in active && it.title.trim().equals(title, ignoreCase = true) }
            .maxByOrNull { it.bookedAt }?.let { active[it.budgetId] }
    }

    companion object {
        fun of(entry: PaymentQueue.Entry, zone: ZoneId = ZoneId.systemDefault()) = PaymentPrefill(
            id = entry.id,
            title = entry.merchant.orEmpty(),
            note = entry.card?.let { Texts.s(R.string.capture_note_card, it) }.orEmpty(),
            date = Instant.ofEpochMilli(entry.paidAt).atZone(zone).toLocalDate(),
            amount = PaymentAmount.parse(entry.amount.orEmpty()),
            amountText = entry.amount.orEmpty(),
        )

        fun of(receipt: File, facts: ReceiptFacts, today: LocalDate = LocalDate.now()) = PaymentPrefill(
            id = receipt.path,
            title = facts.merchant.orEmpty(),
            note = "",
            date = facts.date ?: today,
            amount = PaymentAmount(facts.total, facts.currency?.let(::setOf)),
            amountText = facts.total?.let { total ->
                val number = NumberFormat.getNumberInstance(Texts.locale).apply { minimumFractionDigits = 2; maximumFractionDigits = 2 }.format(total)
                listOfNotNull(number, facts.currency).joinToString(" ")
            }.orEmpty(),
            receipt = receipt,
            dateRecognized = facts.date != null,
        )
    }
}
