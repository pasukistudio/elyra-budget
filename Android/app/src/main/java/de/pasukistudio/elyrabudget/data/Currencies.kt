package de.pasukistudio.elyrabudget.data

import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import java.math.BigDecimal
import java.text.NumberFormat
import java.util.Currency
import java.util.Locale

/**
 * Die Währungen der App, wie `AppCurrency` der iOS-App. Ein Bereich hat genau eine; umgerechnet wird nie.
 * Rein rechnend, auf der JVM prüfbar.
 */
object Currencies {
    const val DEFAULT = "EUR"

    /** Die Codes in der Reihenfolge der Auswahl. */
    val known = listOf("EUR", "USD", "GBP", "CHF", "CAD", "AUD", "NZD", "SEK", "NOK", "DKK", "PLN", "CZK")

    /**
     * Jede unterstützte Währung hat zwei Nachkommastellen, wie der Server Beträge speichert (`numeric(14,2)`).
     * Eine Währung mit anderer Zahl braucht vorher einen neuen Blick auf Eingabefeld, Parser und Server.
     */
    const val FRACTION_DIGITS = 2

    @Suppress("UNUSED_PARAMETER")
    fun fractionDigits(code: String?): Int = FRACTION_DIGITS

    /** Der Code, wenn die App ihn kennt, sonst `null`. */
    fun valid(code: String?): String? = code?.takeIf { it in known }

    /** Das Zeichen für Orte ohne Platz für den Betrag, etwa neben einem Eingabefeld; unbekannte Codes fallen auf Euro. */
    fun symbol(code: String?): String = when (valid(code)) {
        "USD" -> "$"
        "GBP" -> "£"
        "CHF" -> "CHF"
        "CAD" -> "CA$"
        "AUD" -> "A$"
        "NZD" -> "NZ$"
        "SEK", "NOK", "DKK" -> "kr"
        "PLN" -> "zł"
        "CZK" -> "Kč"
        else -> "€"
    }

    /** Der Name in der Sprache der App mit dem Zeichen, etwa „Euro (€)“. */
    fun title(code: String?, locale: Locale = Texts.locale): String {
        val valid = valid(code) ?: return code.orEmpty()
        return "${Currency.getInstance(valid).getDisplayName(locale)} (${symbol(valid)})"
    }

    /**
     * Die Währung der Region für eine neue Installation, wenn die App sie kennt, sonst Euro. Die Region ist die des
     * Geräts, nicht die gewählte Sprache der App.
     */
    fun regionDefault(locale: Locale = Locale.getDefault()): String {
        val code = try {
            Currency.getInstance(locale).currencyCode.uppercase()
        } catch (error: IllegalArgumentException) {
            // Ohne Land (nur Sprache) gibt es keine Währung.
            return DEFAULT
        }
        return valid(code) ?: DEFAULT
    }

    /** Ein Betrag mit den Trennzeichen der App-Sprache; das Zeichen der Währung steht vorn oder hinten, wie die Sprache es verlangt. */
    fun format(value: BigDecimal, code: String?): String =
        NumberFormat.getCurrencyInstance(Texts.locale).apply {
            currency = Currency.getInstance(valid(code) ?: DEFAULT)
        }.format(value)

    /** Ein ganzer Betrag ohne Nachkommastellen, für die Beispieltexte der Einführung (iOS `onboardingAmount`). */
    fun formatWhole(value: BigDecimal, code: String?): String =
        NumberFormat.getCurrencyInstance(Texts.locale).apply {
            currency = Currency.getInstance(valid(code) ?: DEFAULT)
            maximumFractionDigits = 0
            minimumFractionDigits = 0
        }.format(value)
}

/**
 * Das Zeichen neben einem Betragsfeld und auf welcher Seite es steht: vorn, wo die Sprache „$12.50“ schreibt,
 * hinten, wo sie „12,50 €“ schreibt (wie `CurrencySymbolStyle` in iOS).
 */
data class SymbolStyle(val text: String, val leads: Boolean) {
    companion object {
        operator fun invoke(code: String, locale: Locale): SymbolStyle {
            val currency = runCatching { Currency.getInstance(code) }.getOrNull()
                ?: return SymbolStyle(Currencies.symbol(code), false)
            val format = NumberFormat.getCurrencyInstance(locale).apply { this.currency = currency }
            val sample = format.format(1)
            return SymbolStyle(currency.getSymbol(locale), sample.firstOrNull()?.let { !it.isDigit() } ?: false)
        }
    }
}
