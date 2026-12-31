package de.pasukistudio.elyrabudget.capture

import java.math.BigDecimal
import java.time.LocalDate

/** Was der Text eines Belegs sagt. Was nicht klar ist, bleibt leer. */
data class ReceiptFacts(
    val merchant: String? = null,
    val total: BigDecimal? = null,
    /** Der Währungscode, den der Beleg nennt. */
    val currency: String? = null,
    val date: LocalDate? = null,
)

/** Liest Summe, Datum und Händler aus den Zeilen eines Belegs, wie `ReceiptParser` in iOS: für deutsche gemacht, für englische gut genug. */
object ReceiptParser {
    fun parse(lines: List<String>, today: LocalDate = LocalDate.now()): ReceiptFacts {
        // Eine Zeile eines Belegs ist kurz; lange Texte aus fremden Dateien kosten nur Zeit.
        val clean = lines.map { it.trim().take(200) }.filter { it.isNotEmpty() }.take(600)
        return ReceiptFacts(merchant(clean), total(clean), currency(clean), date(clean, today))
    }

    // MARK: - Summe

    private class TotalWords(val opensLine: Boolean, vararg val words: String)

    /**
     * Wörter vor der Summe, die sichersten zuerst. Die schwächeren müssen die Zeile beginnen: „Colgate Total“ ist ein
     * Artikel. Die letzte Gruppe ist der Kartenbeleg, nur falls der Beleg keine Summe nennt.
     */
    private val totalWords = listOf(
        TotalWords(
            false, "zu zahlen", "zahlbetrag", "gesamtbetrag", "gesamtsumme", "endbetrag", "rechnungsbetrag",
            "grand total", "amount due", "total due",
        ),
        TotalWords(true, "summe", "gesamt"),
        TotalWords(true, "total"),
        TotalWords(false, "betrag"),
    )

    /** Zeilen damit nennen nie die Summe: Teile davon, Steuern, Ersparnis, Gegebenes und Rückgeld. Auch in Wortteilen. */
    private val otherParts = listOf(
        "zwischensumme", "subtotal", "sub total", "rückgeld", "rueckgeld", "wechselgeld", "zurück",
        "gegeben", "tendered", "steuer", "mwst", "netto", "rabatt", "ersparnis", "gespart",
        "vorteil", "punkte", "bonus", "payback", "savings", "trinkgeld", "pfand",
    )

    /** Dasselbe für kurze Wörter, nur am Wortanfang. */
    private val otherWords = listOf("change", "ust", "tax", "vat")

    private val includedTax = Regex("""(inkl|incl|einschl)\.? *(\d+([.,]\d+)? *% *)?(mwst|ust|umsatzsteuer|mehrwertsteuer|vat|tax)\.?""")

    fun total(lines: List<String>): BigDecimal? {
        for (group in totalWords) for ((index, line) in lines.withIndex()) {
            // „inkl. MwSt.“ sagt, was die Summe enthält, es ist keine Steuerzeile.
            val lower = line.lowercase().replace(includedTax, "")
            if (group.words.none { if (group.opensLine) opens(it, lower) else startsWord(it, lower) }) continue
            if (otherParts.any { it in lower } || otherWords.any { startsWord(it, lower) }) continue
            val found = amounts(line).lastOrNull()
            if (found != null) {
                if (found.signum() > 0) return found
                continue
            }
            // Der Betrag kann allein in der nächsten Zeile stehen.
            val next = lines.getOrNull(index + 1)?.takeIf(::isAmountOnly) ?: continue
            amounts(next).lastOrNull()?.takeIf { it.signum() > 0 }?.let { return it }
        }
        return null
    }

    private fun opens(word: String, line: String) = Regex("^[^\\p{L}]*(eur[ :]+)?" + Regex.escape(word)).containsMatchIn(line)

    /** Das Wort am Anfang eines Wortes: „summe“ auch in „SUMME EUR“, „ust“ nicht in „August“. */
    private fun startsWord(word: String, line: String) = Regex("(?<!\\p{L})" + Regex.escape(word)).containsMatchIn(line)

    private val amountPattern = Regex(
        """(?<![\d.,:])-?(?:\d{1,3}(?:\.\d{3})+,\d{2}|\d{1,3}(?:,\d{3})+\.\d{2}|\d{1,3}(?:['’]\d{3})+[.,]\d{2}|\d+[.,]\d{2})(?![\d:]|[.,]\d|\s?%)-?""",
    )

    private fun amounts(line: String): List<BigDecimal> = amountPattern.findAll(line).mapNotNull { match ->
        val text = match.value.trim('-')
        // Das letzte Zeichen vor den beiden Ziffern trennt die Nachkommastellen.
        val value = AmountParser.parse(text.dropLast(3).filter(Char::isDigit) + "." + text.takeLast(2))
        if (match.value != text) value?.negate() else value
    }.toList()

    private val currencyMarks = Regex("EUR|CHF|€|\\*|\\s", RegexOption.IGNORE_CASE)

    private fun isAmountOnly(line: String) = line.replace(amountPattern, "").replace(currencyMarks, "").isEmpty()

    private fun currency(lines: List<String>): String? {
        val text = lines.joinToString("\n").lowercase()
        return when {
            // Franken zuerst: Schweizer Belege nennen die Summe oft auch in Euro.
            startsWord("chf", text) -> "CHF"
            "€" in text || startsWord("eur", text) -> "EUR"
            "£" in text -> "GBP"
            else -> null
        }
    }

    // MARK: - Datum

    /** Daten von Aktionen und Haltbarkeit sind nicht der Tag des Kaufs. */
    private val otherDates = listOf("gültig", "gueltig", "mindestens haltbar", "mhd", "einlös", "valid", "ab dem", "bis zum")
    // Die Texterkennung setzt nach einem Punkt manchmal ein Leerzeichen.
    private val datePattern = Regex("""(?<![\d.])(?:\d{1,2}\. ?\d{1,2}\. ?(?:20\d{2}|\d{2})|20\d{2}-\d{2}-\d{2})(?!\d)""")

    private fun date(lines: List<String>, today: LocalDate): LocalDate? {
        // Eine Zeile mit „Datum“ geht vor.
        val (named, rest) = lines.partition { "datum" in it.lowercase() }
        for (line in named + rest) {
            val lower = line.lowercase()
            if (otherDates.any { it in lower }) continue
            for (match in datePattern.findAll(line)) {
                val iso = '-' in match.value
                val parts = match.value.split('.', '-').mapNotNull { it.trim().toIntOrNull() }
                if (parts.size != 3) continue
                val year = (if (iso) parts[0] else parts[2]).let { if (it < 100) it + 2000 else it }
                val date = runCatching { LocalDate.of(year, parts[1], if (iso) parts[2] else parts[0]) }.getOrNull() ?: continue
                // Höchstens ein Tag voraus (andere Zeitzone) und nicht älter als fünf Jahre.
                if (date <= today.plusDays(1) && date > today.minusYears(5)) return date
            }
        }
        return null
    }

    // MARK: - Händler

    /** Ketten, deren Name oben auf dem Beleg überall erkannt wird. */
    private val chains = listOf(
        "Globus", "REWE", "EDEKA", "ALDI", "Lidl", "Kaufland", "Penny", "Netto", "dm-drogerie",
        "Rossmann", "Müller", "IKEA", "OBI", "Bauhaus", "Hornbach", "Decathlon", "MediaMarkt",
        "Saturn", "Aral", "Shell", "Esso",
    )

    /** Zeilen im Kopf, die kein Name sind. */
    private val notNames = listOf(
        "kassenbon", "kassenbeleg", "beleg", "quittung", "rechnung", "bon-nr", "kasse", "filiale",
        "willkommen", "vielen dank", "kopie", "straße", "strasse", "str.", "platz", "weg ", "tel",
        "fax", "www", "http", "@", "ust", "steuer", "datum", "uhr", "summe", "eur", "receipt",
    )

    private fun merchant(lines: List<String>): String? {
        val head = lines.take(8)
        for (line in head) {
            val lower = line.lowercase()
            chains.firstOrNull { Regex("(?<!\\p{L})" + Regex.escape(it.lowercase()) + "(?!\\p{L})").containsMatchIn(lower) }?.let { return it }
        }
        return head.take(4).firstOrNull { line ->
            line.count { it.isLetter() } >= 3 && line.count { it.isDigit() } < 3 && line.length <= 40 &&
                notNames.none { it in line.lowercase() }
        }?.trim { it in "*=-_#|• " }
    }
}
