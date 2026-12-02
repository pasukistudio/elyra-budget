package de.pasukistudio.elyrabudget.data

import java.math.BigDecimal
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction
import java.text.Normalizer
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.OffsetDateTime
import java.time.YearMonth
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/** Eine Buchung, die der Import anlegt. */
data class ImportedTransaction(
    val household: String,
    val budgetId: String?,
    val title: String,
    val amount: BigDecimal,
    val bookedAt: Instant,
    val note: String,
    val type: TransactionType,
)

/** Eine erkannte Zeile der CSV-Datei, wie `CSVImportRow` in der iOS-App. */
data class CsvImportRow(
    val bookedAt: Instant,
    val title: String,
    val type: TransactionType,
    val amount: BigDecimal,
    val budgetName: String?,
    val areaName: String?,
    val note: String,
) {
    fun date(zone: ZoneId): LocalDate = bookedAt.atZone(zone).toLocalDate()
}

class CsvImportException(message: String) : Exception(message) {
    companion object {
        fun unreadableFile() = CsvImportException("Die CSV-Datei konnte nicht gelesen werden.")
        fun missingHeader() = CsvImportException("Die Datei enthält keine gültige Kopfzeile.")
        fun invalidRows(count: Int) =
            CsvImportException("$count Zeilen konnten nicht erkannt werden. Bitte prüfe Datum, Titel und Betrag.")
    }
}

/** Betrag aus Text, wie `AmountParser` der iOS-App: Komma oder Punkt, Tausendertrennung, Währungszeichen. */
object AmountParser {
    private val noise = listOf("€", "$", "£", "EUR", "USD", "GBP", "CHF", " ", " ", " ", "'", "’")

    fun parse(text: String): BigDecimal? {
        var value = text
        for (item in noise) value = value.replace(item, "")
        if (value.isEmpty() || !value.all { it in "0123456789.,+-" } || value.none { it.isDigit() }) return null

        val separators = value.filter { it == '.' || it == ',' }
        var decimalSeparator: Char? = null
        if (separators.toSet().size == 2) {
            // Das weiter rechts trennt die Nachkommastellen.
            decimalSeparator = separators.last()
        } else if (separators.length == 1) {
            val only = separators[0]
            val parts = value.split(only)
            val before = parts[0].filter { it.isDigit() }
            // Beträge haben höchstens zwei Nachkommastellen, "1.800" heißt also 1800.
            val groupsThousands = parts[1].length == 3 && before.isNotEmpty() && before != "0"
            decimalSeparator = if (groupsThousands) null else only
        }

        val normalized = buildString {
            for (c in value) {
                if (c == decimalSeparator) append('.') else if (c != '.' && c != ',') append(c)
            }
        }
        return normalized.removePrefix("+").toBigDecimalOrNull()
    }
}

/** CSV-Export und -Import der Buchungen, wie `TransactionExportService` und `TransactionImportService`. */
object TransactionCsv {
    const val HEADER = "Datum;Titel;Typ;Betrag;Währung;Budget;Bereich;Notiz"
    private val exportDay = DateTimeFormatter.ofPattern("dd.MM.yyyy")

    fun fileName(month: YearMonth, extension: String) =
        "Elyra-Budget-%04d-%02d.%s".format(month.year, month.monthValue, extension)

    // MARK: - Export

    fun export(transactions: List<Tx>, snapshot: Snapshot, zone: ZoneId = ZoneId.systemDefault(), currency: String = "EUR"): String {
        val rows = mutableListOf(HEADER)
        rows += transactions.sortedBy { it.bookedAt }.map { t ->
            listOf(
                exportDay.format(t.bookedAt.atZone(zone)),
                t.title,
                t.type.title,
                t.amount.let { if (it.signum() == 0) "0" else it.stripTrailingZeros().toPlainString() },
                currency,
                snapshot.budget(t.budgetId)?.name.orEmpty(),
                snapshot.household(t.householdId)?.name.orEmpty(),
                t.note,
            ).joinToString(";") { escape(it) }
        }
        return rows.joinToString("\n") + "\n"
    }

    fun escape(value: String): String {
        if (!value.contains(';') && !value.contains('"') && !value.contains('\n')) return value
        return "\"" + value.replace("\"", "\"\"") + "\""
    }

    // MARK: - Import

    fun decode(data: ByteArray): String {
        val strict = Charsets.UTF_8.newDecoder()
            .onMalformedInput(CodingErrorAction.REPORT).onUnmappableCharacter(CodingErrorAction.REPORT)
        return try {
            strict.decode(ByteBuffer.wrap(data)).toString()
        } catch (error: CharacterCodingException) {
            try {
                String(data, charset("windows-1252"))
            } catch (inner: Exception) {
                throw CsvImportException.unreadableFile()
            }
        }
    }

    fun parse(data: ByteArray, zone: ZoneId = ZoneId.systemDefault()): List<CsvImportRow> {
        // Eine Markierung am Dateianfang (BOM) gehört nicht zur ersten Spalte.
        val text = decode(data).removePrefix("﻿")
        val lines = parseCsv(text)
        val header = lines.firstOrNull() ?: throw CsvImportException.missingHeader()
        val names = header.map(::normalize)
        val dateIndex = names.indexOf("datum").takeIf { it >= 0 } ?: throw CsvImportException.missingHeader()
        val titleIndex = names.indexOf("titel").takeIf { it >= 0 } ?: throw CsvImportException.missingHeader()
        val amountIndex = names.indexOf("betrag").takeIf { it >= 0 } ?: throw CsvImportException.missingHeader()
        val typeIndex = names.indexOf("typ").takeIf { it >= 0 }
        val budgetIndex = names.indexOf("budget").takeIf { it >= 0 }
        val areaIndex = names.indexOf("bereich").takeIf { it >= 0 }
        val noteIndex = names.indexOf("notiz").takeIf { it >= 0 }

        val rows = mutableListOf<CsvImportRow>()
        var invalid = 0
        for (values in lines.drop(1)) {
            if (values.all { it.isBlank() }) continue
            val date = value(dateIndex, values)?.let { parseDate(it, zone) }
            val title = value(titleIndex, values)?.takeIf { it.isNotEmpty() }
            val amount = value(amountIndex, values)?.let { AmountParser.parse(it) }
            if (date == null || title == null || amount == null) {
                invalid++
                continue
            }
            rows += CsvImportRow(
                bookedAt = date,
                title = title,
                type = type(typeIndex, values),
                amount = amount,
                budgetName = optional(budgetIndex, values),
                areaName = optional(areaIndex, values),
                note = optional(noteIndex, values).orEmpty(),
            )
        }
        if (rows.isEmpty()) {
            throw if (invalid > 0) CsvImportException.invalidRows(invalid) else CsvImportException.missingHeader()
        }
        return rows
    }

    /** Trennzeichen ist `;`, wenn die Datei eines enthält, sonst `,`. Anführungszeichen schützen Trenner und Zeilenenden. */
    fun parseCsv(text: String): List<List<String>> {
        val separator = if (text.contains(';')) ';' else ','
        val rows = mutableListOf<List<String>>()
        var row = mutableListOf<String>()
        val field = StringBuilder()
        var quoted = false
        val characters = (text + "\n").toCharArray()
        var index = 0
        while (index < characters.size) {
            val c = characters[index]
            if (c == '"') {
                if (quoted && index + 1 < characters.size && characters[index + 1] == '"') {
                    field.append('"')
                    index++
                } else {
                    quoted = !quoted
                }
            } else if (c == separator && !quoted) {
                row += field.toString()
                field.setLength(0)
            } else if (c == '\n' && !quoted) {
                row += field.toString().trim('\n', '\r')
                rows += row
                row = mutableListOf()
                field.setLength(0)
            } else if (c != '\r') {
                field.append(c)
            }
            index++
        }
        return rows
    }

    /** Klein, ohne Akzente und Leerraum, damit "Währung" und "waehrung"-artige Köpfe gleich gelten. */
    fun normalize(value: String): String =
        Normalizer.normalize(value.trim().lowercase(), Normalizer.Form.NFD).replace(Regex("\\p{M}+"), "")

    private fun value(index: Int, values: List<String>): String? = values.getOrNull(index)?.trim()

    private fun optional(index: Int?, values: List<String>): String? =
        index?.let { value(it, values) }?.takeIf { it.isNotEmpty() }

    private fun type(index: Int?, values: List<String>): TransactionType {
        val raw = index?.let { value(it, values) }?.lowercase() ?: return TransactionType.EXPENSE
        return when {
            raw.contains("income") || raw.contains("einnah") -> TransactionType.INCOME
            raw.contains("refund") || raw.contains("erstatt") -> TransactionType.REFUND
            else -> TransactionType.EXPENSE
        }
    }

    private val dotted = Regex("""^(\d{1,2})\.(\d{1,2})\.(\d{4})$""")
    private val slashed = Regex("""^(\d{1,2})/(\d{1,2})/(\d{4})$""")
    private val plainDay = Regex("""^(\d{4})-(\d{1,2})-(\d{1,2})$""")

    /** Datumsformate wie in der iOS-App: ISO mit Uhrzeit, `yyyy-MM-dd`, `dd.MM.yyyy`, `dd/MM/yyyy`. */
    fun parseDate(text: String, zone: ZoneId): Instant? {
        fun at(y: String, m: String, d: String): Instant? = runCatching {
            // Mittags, damit die Buchung in jeder Zeitzone auf ihrem Tag bleibt.
            LocalDate.of(y.toInt(), m.toInt(), d.toInt()).atTime(LocalTime.NOON).atZone(zone).toInstant()
        }.getOrNull()
        plainDay.matchEntire(text)?.let { return at(it.groupValues[1], it.groupValues[2], it.groupValues[3]) }
        dotted.matchEntire(text)?.let { return at(it.groupValues[3], it.groupValues[2], it.groupValues[1]) }
        slashed.matchEntire(text)?.let { return at(it.groupValues[3], it.groupValues[2], it.groupValues[1]) }
        return runCatching { OffsetDateTime.parse(text).toInstant() }.getOrNull()
            ?: runCatching { OffsetDateTime.parse(text, DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ssZ")).toInstant() }.getOrNull()
    }

    // MARK: - Zuordnung

    /**
     * Macht aus den Zeilen Buchungen. Der Bereich kommt aus der Spalte (Name ohne Beachtung der
     * Schreibweise), sonst `fallbackHousehold`; das Budget wird im Bereich nach Namen gesucht.
     * Zeilen, deren Bereich nicht aufgelöst werden kann, fallen auf `fallbackHousehold` zurück.
     */
    fun drafts(rows: List<CsvImportRow>, snapshot: Snapshot, fallbackHousehold: String): List<ImportedTransaction> =
        rows.map { row ->
            val household = row.areaName?.let { name ->
                snapshot.households.firstOrNull { it.name.equals(name, ignoreCase = true) }?.id
            } ?: fallbackHousehold
            val budget = row.budgetName?.let { name ->
                snapshot.budgets.firstOrNull { it.name.equals(name, ignoreCase = true) && it.householdId == household }?.id
            }
            ImportedTransaction(household, budget, row.title, row.amount, row.bookedAt, row.note, row.type)
        }
}
