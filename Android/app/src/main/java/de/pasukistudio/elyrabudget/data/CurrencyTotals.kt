package de.pasukistudio.elyrabudget.data

import de.pasukistudio.elyrabudget.Texts
import java.math.BigDecimal
import java.text.NumberFormat
import java.util.Currency

/**
 * Summen über Buchungen mehrerer Bereiche, wie `CurrencyTotals` in iOS. Beträge in verschiedenen Währungen werden
 * nie addiert und nie umgerechnet: Jede Währung bekommt ihre eigene Summe.
 */
object CurrencyTotals {
    /** Trennt die Summen der Währungen: „1.200,00 € · 310,00 £“. */
    const val SEPARATOR = " · "

    /** Die Währung einer Buchung ist die ihres Bereichs; ohne Bereich gilt `fallback`. `currencyOf` fragt nach der Bereichs-ID. */
    fun code(transaction: Tx, fallback: String, currencyOf: (String) -> String?): String =
        currencyOf(transaction.householdId)?.takeIf { it.isNotEmpty() } ?: fallback

    /** Wie [code], mit den Bereichen eines Standes. */
    fun code(transaction: Tx, snapshot: Snapshot, fallback: String): String =
        code(transaction, fallback) { snapshot.household(it)?.currency }

    /** Die Codes in der Reihenfolge der Liste der App, ein Code, den diese Version nicht kennt, danach alphabetisch. */
    fun ordered(codes: Iterable<String>): List<String> {
        val known = Currencies.known
        return codes.toSet().sortedWith(
            compareBy<String>({ known.indexOf(it).let { index -> if (index < 0) known.size else index } }, { it }),
        )
    }

    /** Die Buchungen nach Währung getrennt, in der Reihenfolge von [ordered]. */
    fun grouped(transactions: List<Tx>, fallback: String, currencyOf: (String) -> String?): List<Pair<String, List<Tx>>> {
        val byCode = transactions.groupBy { code(it, fallback, currencyOf) }
        return ordered(byCode.keys).map { it to byCode.getValue(it) }
    }

    fun grouped(transactions: List<Tx>, snapshot: Snapshot, fallback: String): List<Pair<String, List<Tx>>> =
        grouped(transactions, fallback) { snapshot.household(it)?.currency }

    /**
     * Eine Summe je Währung nebeneinander. Bei einer Währung ist es der gewohnte Betrag; ohne Buchungen die Null in
     * der Währung `fallback`.
     */
    fun text(
        transactions: List<Tx>,
        fallback: String,
        currencyOf: (String) -> String?,
        amount: (List<Tx>) -> BigDecimal,
    ): String {
        val groups = grouped(transactions, fallback, currencyOf)
        if (groups.isEmpty()) return format(BigDecimal.ZERO, fallback)
        return groups.joinToString(SEPARATOR) { (code, items) -> format(amount(items), code) }
    }

    fun text(transactions: List<Tx>, snapshot: Snapshot, fallback: String, amount: (List<Tx>) -> BigDecimal): String =
        text(transactions, fallback, { snapshot.household(it)?.currency }, amount)

    /**
     * Ein Betrag in einer Währung. Einen Code, den die App nicht kennt, schreibt ein Betrag mit seinem eigenen
     * Zeichen, damit er sich von Euro unterscheidet.
     */
    fun format(value: BigDecimal, code: String): String {
        if (Currencies.valid(code) != null) return Currencies.format(value, code)
        val currency = runCatching { Currency.getInstance(code) }.getOrNull()
            ?: return NumberFormat.getNumberInstance(Texts.locale).apply { minimumFractionDigits = 2; maximumFractionDigits = 2 }.format(value) + " " + code
        return NumberFormat.getCurrencyInstance(Texts.locale).apply { this.currency = currency }.format(value)
    }
}

/**
 * Welche Bereiche eine Seite zusammenrechnet, wie `AreaScope` in iOS. Die Seiten zeigen einen Bereich; ohne gewählten
 * würden sie alle addieren. Bereiche mit verschiedenen Währungen gehören nie in eine Summe: dann zählen nur die in der
 * gezeigten Währung.
 */
object AreaScope {
    fun contains(household: Household?, selected: String?, currency: String): Boolean {
        if (selected != null) return household?.id == selected
        household ?: return true
        return household.currency == currency
    }
}
