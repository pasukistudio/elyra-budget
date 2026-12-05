package de.pasukistudio.elyrabudget.data

import java.math.BigDecimal
import java.text.NumberFormat
import java.util.Currency
import java.util.Locale

/** Die Währungen der App, wie `AppCurrency` der iOS-App. Rein rechnend, auf der JVM prüfbar. */
object Currencies {
    const val DEFAULT = "EUR"
    val known = listOf("EUR", "USD", "GBP", "CHF")

    /** Der Code, wenn die App ihn kennt, sonst `null`. */
    fun valid(code: String?): String? = code?.takeIf { it in known }

    /** Das Zeichen für Eingabefelder; unbekannte Codes fallen auf Euro. */
    fun symbol(code: String?): String = when (valid(code)) {
        "USD" -> "$"
        "GBP" -> "£"
        "CHF" -> "CHF"
        else -> "€"
    }

    /** Ein Betrag mit deutschen Trennzeichen und dem Zeichen der Währung. */
    fun format(value: BigDecimal, code: String?): String =
        NumberFormat.getCurrencyInstance(Locale.GERMANY).apply {
            currency = Currency.getInstance(valid(code) ?: DEFAULT)
        }.format(value)

    /** Ein ganzer Betrag ohne Nachkommastellen, für die Beispieltexte der Einführung (iOS `onboardingAmount`). */
    fun formatWhole(value: BigDecimal, code: String?): String =
        NumberFormat.getCurrencyInstance(Locale.GERMANY).apply {
            currency = Currency.getInstance(valid(code) ?: DEFAULT)
            maximumFractionDigits = 0
            minimumFractionDigits = 0
        }.format(value)
}
