package de.pasukistudio.elyrabudget.data

import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import java.math.BigDecimal
import java.math.RoundingMode
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction
import java.text.Collator
import java.text.Normalizer
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.OffsetDateTime
import java.time.YearMonth
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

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
    /** Der Code der Spalte „Währung“/„Currency“ in Großbuchstaben; null ohne Spalte oder bei leerer Zelle: dann gilt die des Bereichs. */
    val currencyCode: String? = null,
) {
    fun date(zone: ZoneId): LocalDate = bookedAt.atZone(zone).toLocalDate()
}

/** Ergebnis des Einlesens: die erkannten Zeilen und die Zahl der nicht erkannten, wie `CSVImportResult`. */
data class CsvImportResult(val rows: List<CsvImportRow>, val skippedCount: Int)

/** Ein Bereich, in den der Import schreibt, mit der Zahl seiner Buchungen. */
data class CsvImportTarget(val householdId: String, val name: String, val isArchived: Boolean, val count: Int)

class CsvImportException(message: String) : Exception(message) {
    companion object {
        fun unreadableFile() = CsvImportException(Texts.s(R.string.data_csv_unreadable))
        fun missingHeader() = CsvImportException(Texts.s(R.string.data_csv_missing_header))
        fun invalidRows(count: Int) = CsvImportException(Texts.n(R.plurals.data_csv_invalid_rows, count))
    }
}

/**
 * Aufbau der CSV-Datei. Er folgt der Sprache der App, damit die Datei im passenden Tabellenprogramm richtig
 * aufgeht: Deutsch mit Semikolon, Dezimalkomma und Tag.Monat.Jahr, jede andere Sprache mit Komma, Dezimalpunkt
 * und ISO-Datum. Der Import liest beide (wie iOS `CSVDialect`).
 */
data class CsvDialect(
    val separator: Char,
    val decimalSeparator: Char,
    val datePattern: String,
    val isGerman: Boolean,
) {
    /** Spaltenbezeichnungen; der Import kennt die deutschen und die englischen. */
    val header: List<String>
        get() = if (isGerman) {
            listOf("Datum", "Titel", "Typ", "Betrag", "Währung", "Budget", "Bereich", "Notiz")
        } else {
            listOf("Date", "Title", "Type", "Amount", "Currency", "Budget", "Area", "Note")
        }

    /** Die Zeichen des Datums sind fest (ASCII-Ziffern), unabhängig von der Region des Geräts. */
    val dateFormatter: DateTimeFormatter get() = DateTimeFormatter.ofPattern(datePattern, Locale.ROOT)

    companion object {
        val GERMAN = CsvDialect(';', ',', "dd.MM.yyyy", true)
        val ENGLISH = CsvDialect(',', '.', "yyyy-MM-dd", false)

        /** Deutsch bei deutscher App-Sprache, sonst Englisch (wie iOS `CSVDialect.current`). */
        val current: CsvDialect get() = if (Texts.isGerman) GERMAN else ENGLISH
    }
}

/** Betrag aus Text, wie `AmountParser` der iOS-App: Komma oder Punkt, Tausendertrennung, Währungszeichen. */
object AmountParser {
    private val noise = listOf("€", "$", "£", "EUR", "USD", "GBP", "CHF", " ", " ", " ", "'", "’")

    fun parse(text: String): BigDecimal? {
        var value = text
        for (item in noise) value = value.replace(item, "")
        value = value.replace('\u2212', '-')
        // Kontoauszüge setzen das Minus oft hinter den Betrag: "12,50-".
        if (value.length > 1 && value.endsWith("-") && !value.startsWith("-") && !value.startsWith("+")) {
            value = "-" + value.dropLast(1)
        }
        // Ein Vorzeichen steht vorn, und nur einmal.
        if (value.isEmpty() || !value.all { it in "0123456789.,+-" } || value.none { it.isDigit() } ||
            value.drop(1).any { it == '-' || it == '+' }
        ) return null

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

    fun fileName(month: YearMonth, extension: String) =
        "Elyra-Budget-%04d-%02d.%s".format(month.year, month.monthValue, extension)

    // MARK: - Export

    fun export(
        transactions: List<Tx>,
        snapshot: Snapshot,
        zone: ZoneId = ZoneId.systemDefault(),
        currency: String = "EUR",
        dialect: CsvDialect = CsvDialect.current,
    ): String {
        val rows = mutableListOf(dialect.header.joinToString(dialect.separator.toString()))
        rows += transactions.sortedBy { it.bookedAt }.map { t ->
            listOf(
                exportDate(t.bookedAt.atZone(zone).toLocalDate(), dialect),
                protectFromFormulaInjection(t.title),
                protectFromFormulaInjection(t.type.title),
                exportAmount(t.amount, dialect),
                // Die Währung des Bereichs, in dem die Buchung liegt.
                CurrencyTotals.code(t, snapshot, currency),
                protectFromFormulaInjection(snapshot.budget(t.budgetId)?.name.orEmpty()),
                protectFromFormulaInjection(snapshot.household(t.householdId)?.name.orEmpty()),
                protectFromFormulaInjection(t.note),
            ).joinToString(dialect.separator.toString()) { escape(it, dialect.separator) }
        }
        return rows.joinToString("\n") + "\n"
    }

    /** Die Datei beginnt mit einer UTF-8-Signatur, damit Excel Umlaute und "€" richtig liest. */
    fun exportBytes(
        transactions: List<Tx>,
        snapshot: Snapshot,
        zone: ZoneId = ZoneId.systemDefault(),
        currency: String = "EUR",
        dialect: CsvDialect = CsvDialect.current,
    ): ByteArray = ("\uFEFF" + export(transactions, snapshot, zone, currency, dialect)).toByteArray(Charsets.UTF_8)

    /** Festes Datumsformat je Dateiaufbau (Deutsch: 07.03.2026, sonst 2026-03-07), unabhängig von der Region. */
    fun exportDate(day: LocalDate, dialect: CsvDialect = CsvDialect.current): String = dialect.dateFormatter.format(day)

    /** Betrag mit zwei Stellen und ohne Tausendertrennung, im Dialekt: "1234,50" (Deutsch) oder "1234.50". */
    fun exportAmount(amount: BigDecimal, dialect: CsvDialect = CsvDialect.current): String =
        amount.setScale(2, RoundingMode.HALF_EVEN).toPlainString().replace('.', dialect.decimalSeparator)

    /** Textfelder, die Tabellenprogramme als Formel lesen, bekommen ein Apostroph vorangestellt. */
    fun protectFromFormulaInjection(value: String): String =
        if (value.isNotEmpty() && value[0] in "=+-@\t\r") "'$value" else value

    /** Gegenstück zum Schutz: ein Apostroph vor einem Formelzeichen gehört nicht zum Text. */
    fun unprotect(value: String): String =
        if (value.length >= 2 && value[0] == '\'' && value[1] in "=+-@\t\r") value.substring(1) else value

    fun escape(value: String, separator: Char = ';'): String {
        if (!value.contains(separator) && !value.contains('"') && !value.contains('\n') && !value.contains('\r')) return value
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

    fun parse(data: ByteArray, zone: ZoneId = ZoneId.systemDefault()): List<CsvImportRow> = parseResult(data, zone).rows

    fun parseResult(data: ByteArray, zone: ZoneId = ZoneId.systemDefault()): CsvImportResult {
        // Eine Markierung am Dateianfang (BOM) gehört nicht zur ersten Spalte.
        val text = decode(data).removePrefix("\uFEFF")
        val lines = parseCsv(text)
        val header = lines.firstOrNull() ?: throw CsvImportException.missingHeader()
        val names = header.map(::normalize)
        // Die deutschen und die englischen Spaltenbezeichnungen gelten beide, unabhängig von der App-Sprache.
        fun column(vararg aliases: String): Int? = names.indexOfFirst { it in aliases }.takeIf { it >= 0 }
        val dateIndex = column("datum", "date") ?: throw CsvImportException.missingHeader()
        val titleIndex = column("titel", "title") ?: throw CsvImportException.missingHeader()
        val amountIndex = column("betrag", "amount") ?: throw CsvImportException.missingHeader()
        val typeIndex = column("typ", "type")
        val budgetIndex = column("budget")
        val areaIndex = column("bereich", "area")
        val noteIndex = column("notiz", "note")
        val currencyIndex = column("wahrung", "currency")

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
                title = unprotect(title),
                type = type(typeIndex, values, amount),
                amount = amount.abs(),
                budgetName = optional(budgetIndex, values)?.let(::unprotect),
                areaName = optional(areaIndex, values)?.let(::unprotect),
                note = optional(noteIndex, values)?.let(::unprotect).orEmpty(),
                currencyCode = optional(currencyIndex, values)?.uppercase(),
            )
        }
        if (rows.isEmpty()) {
            throw if (invalid > 0) CsvImportException.invalidRows(invalid) else CsvImportException.missingHeader()
        }
        return CsvImportResult(rows, invalid)
    }

    /**
     * Zeilen, deren Währung nicht die des Bereichs ist, in den sie kämen. Sie bleiben draußen und werden nie
     * umgerechnet. Eine Zeile ohne Währung (alte Datei) nimmt die ihres Bereichs. `currencyOfArea` antwortet für
     * die Zeile; null heißt, kein Bereich ist bekannt, dann gibt es nichts zu vergleichen. Liefert die Positionen in `rows`.
     */
    fun rowsInOtherCurrency(rows: List<CsvImportRow>, currencyOfArea: (CsvImportRow) -> String?): Set<Int> =
        rows.indices.filter { index ->
            val code = rows[index].currencyCode ?: return@filter false
            val area = currencyOfArea(rows[index]) ?: return@filter false
            code != area.uppercase()
        }.toSet()

    /**
     * Der Bereich, in den eine Zeile kommt: der aus der Spalte, sonst `fallbackHousehold`. Wie bei [drafts].
     * Gibt es den Namen mehrfach, geht ein aktiver Bereich vor einem archivierten.
     */
    fun targetHousehold(row: CsvImportRow, snapshot: Snapshot, fallbackHousehold: String?): String? =
        row.areaName?.let { name ->
            snapshot.households.filter { it.name.equals(name, ignoreCase = true) }
                .let { matches -> matches.firstOrNull { !it.isArchived } ?: matches.firstOrNull() }?.id
                // „Persönlich“ aus einer deutschen Datei und „Personal“ aus einer englischen sind derselbe Bereich.
                ?: if (Household.isPersonalName(name)) snapshot.households.let { all -> all.firstOrNull { it.isPersonal(all) && !it.isArchived } }?.id else null
        } ?: fallbackHousehold

    /**
     * Der Bereich für Zeilen ohne eigenen: der gewählte, solange er nicht archiviert ist, sonst der erste aktive.
     * Null, wenn es keinen aktiven gibt.
     */
    fun importFallback(snapshot: Snapshot, selected: String?): String? =
        snapshot.household(selected)?.takeUnless { it.isArchived }?.id ?: snapshot.households.firstOrNull { !it.isArchived }?.id

    /**
     * Die Bereiche, in die die Zeilen außer `leftOut` kommen, je mit ihrer Zahl und nach Name sortiert; für die
     * Vorschau.
     */
    fun importTargets(rows: List<CsvImportRow>, leftOut: Set<Int>, snapshot: Snapshot, fallbackHousehold: String?): List<CsvImportTarget> {
        val counts = rows.filterIndexed { index, _ -> index !in leftOut }
            .mapNotNull { targetHousehold(it, snapshot, fallbackHousehold) }
            .groupingBy { it }.eachCount()
        val collator = Collator.getInstance(Texts.locale).apply { strength = Collator.SECONDARY }
        return counts.mapNotNull { (id, count) -> snapshot.household(id)?.let { CsvImportTarget(it.id, it.name, it.isArchived, count) } }
            .sortedWith { a, b -> collator.compare(a.name, b.name) }
    }

    /** Wie [rowsInOtherCurrency], mit den Bereichen eines Standes; ohne Bereich zählt `fallbackCurrency`. */
    fun rowsInOtherCurrency(rows: List<CsvImportRow>, snapshot: Snapshot, fallbackHousehold: String?, fallbackCurrency: String): Set<Int> =
        rowsInOtherCurrency(rows) { row ->
            targetHousehold(row, snapshot, fallbackHousehold)?.let { snapshot.household(it)?.currency } ?: fallbackCurrency
        }

    /**
     * Zeilen, die einer vorhandenen Buchung gleichen: gleicher Tag, gleicher Titel (ohne Groß-/Kleinschreibung
     * und Akzente), gleicher Betrag und gleiche Art. Liefert die Positionen in `rows`.
     */
    fun likelyDuplicates(rows: List<CsvImportRow>, existing: List<Tx>, zone: ZoneId = ZoneId.systemDefault()): Set<Int> {
        fun key(bookedAt: Instant, title: String, amount: BigDecimal, type: TransactionType): String {
            val value = amount.abs().let { if (it.signum() == 0) "0" else it.stripTrailingZeros().toPlainString() }
            return "${bookedAt.atZone(zone).toLocalDate()}|${normalize(title)}|$value|${type.raw}"
        }
        // Eine aufgerundete Buchung ist auch unter dem Betrag bekannt, der eingetippt wurde (wie iOS).
        val known = existing.flatMap { tx ->
            listOfNotNull(key(tx.bookedAt, tx.title, tx.amount, tx.type), tx.roundUpOriginal?.let { key(tx.bookedAt, tx.title, it, tx.type) })
        }.toSet()
        return rows.indices.filter { key(rows[it].bookedAt, rows[it].title, rows[it].amount, rows[it].type) in known }.toSet()
    }

    /**
     * Erkennt das Trennzeichen an der Kopfzeile; hat sie keines, entscheiden die ersten Zeilen mehrheitlich.
     * Zeichen in Anführungszeichen zählen nicht. Bei Gleichstand gewinnt die Reihenfolge `;`, `,`, Tab.
     */
    fun detectSeparator(text: String): Char {
        val candidates = listOf(';', ',', '\t')
        val lineCounts = mutableListOf(mutableMapOf<Char, Int>())
        var quoted = false
        for (c in text) {
            if (c == '"') {
                quoted = !quoted
            } else if (c == '\n' && !quoted) {
                if (lineCounts.size >= 6) break
                lineCounts += mutableMapOf<Char, Int>()
            } else if (!quoted && c in candidates) {
                lineCounts.last().merge(c, 1, Int::plus)
            }
        }
        fun best(counts: Map<Char, Int>): Char? =
            candidates.filter { (counts[it] ?: 0) > 0 }.maxByOrNull { counts[it] ?: 0 }
        best(lineCounts[0])?.let { return it }
        val total = mutableMapOf<Char, Int>()
        for (counts in lineCounts) for ((key, count) in counts) total.merge(key, count, Int::plus)
        return best(total) ?: ','
    }

    /**
     * Zerlegt die Datei in Zeilen und Felder. Anführungszeichen schützen Trenner und Zeilenenden. CRLF und ein
     * einzelnes CR gelten als Zeilenende.
     */
    fun parseCsv(source: String): List<List<String>> {
        val text = source.replace("\r\n", "\n").replace('\r', '\n')
        val separator = detectSeparator(text)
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
                } else if (quoted) {
                    quoted = false
                } else if (field.isBlank() && closesQuotedField(characters, index, separator)) {
                    quoted = true
                } else {
                    // Ein einzelnes Anführungszeichen wie in 12" Pizza gehört zum Text. Als öffnendes gelesen,
                    // verschluckte es die folgenden Zeilen.
                    field.append('"')
                }
            } else if (c == separator && !quoted) {
                row += field.toString()
                field.setLength(0)
            } else if (c == '\n' && !quoted) {
                row += field.toString().trim('\n')
                rows += row
                row = mutableListOf()
                field.setLength(0)
            } else {
                field.append(c)
            }
            index++
        }
        return rows
    }

    /**
     * Ein Anführungszeichen öffnet ein Feld nur, wenn das nächste einzelne es auch beendet: danach nur Leerraum bis
     * zum Trenner, Zeilenende oder Dateiende.
     */
    private fun closesQuotedField(characters: CharArray, start: Int, separator: Char): Boolean {
        var index = start + 1
        while (index < characters.size) {
            if (characters[index] != '"') {
                index++
                continue
            }
            var next = index + 1
            if (next < characters.size && characters[next] == '"') {
                index += 2
                continue
            }
            while (next < characters.size && characters[next] != separator && characters[next] != '\n' && characters[next].isWhitespace()) next++
            return next == characters.size || characters[next] == separator || characters[next] == '\n'
        }
        return false
    }

    /** Klein, ohne Akzente und Leerraum, damit "Währung" und "waehrung"-artige Köpfe gleich gelten. */
    fun normalize(value: String): String =
        Normalizer.normalize(value.trim().lowercase(), Normalizer.Form.NFD).replace(Regex("\\p{M}+"), "")

    private fun value(index: Int, values: List<String>): String? = values.getOrNull(index)?.trim()

    private fun optional(index: Int?, values: List<String>): String? =
        index?.let { value(it, values) }?.takeIf { it.isNotEmpty() }

    /** Eine Typ-Spalte hat Vorrang; fehlt sie oder ist sie unbekannt, entscheidet das Vorzeichen. */
    private fun type(index: Int?, values: List<String>, amount: BigDecimal): TransactionType {
        val raw = index?.let { value(it, values) }?.lowercase().orEmpty()
        return when {
            raw.contains("income") || raw.contains("einnah") -> TransactionType.INCOME
            raw.contains("refund") || raw.contains("erstatt") -> TransactionType.REFUND
            raw.contains("expense") || raw.contains("ausgab") -> TransactionType.EXPENSE
            amount.signum() < 0 -> TransactionType.EXPENSE
            else -> TransactionType.INCOME
        }
    }

    private val dayFirst = listOf(
        Regex("""^(\d{1,2})\.(\d{1,2})\.(\d{4})$"""),
        Regex("""^(\d{1,2})/(\d{1,2})/(\d{4})$"""),
        Regex("""^(\d{1,2})-(\d{1,2})-(\d{4})$"""),
    )
    private val shortYear = Regex("""^(\d{1,2})\.(\d{1,2})\.(\d{2})$""")
    private val plainDay = Regex("""^(\d{4})-(\d{1,2})-(\d{1,2})$""")

    /**
     * Datumsformate wie in der iOS-App, streng gelesen: ISO mit Uhrzeit, `yyyy-MM-dd`, `dd.MM.yyyy`, `d.M.yyyy`,
     * `dd/MM/yyyy`, `dd-MM-yyyy`, `dd.MM.yy`. Vierstellige Jahre zuerst; Jahre vor 1900 gelten nicht.
     */
    fun parseDate(text: String, zone: ZoneId): Instant? {
        fun at(y: Int, m: String, d: String): Instant? = runCatching {
            if (y < 1900) return null
            // Mittags, damit die Buchung in jeder Zeitzone auf ihrem Tag bleibt.
            LocalDate.of(y, m.toInt(), d.toInt()).atTime(LocalTime.NOON).atZone(zone).toInstant()
        }.getOrNull()
        plainDay.matchEntire(text)?.let { return at(it.groupValues[1].toInt(), it.groupValues[2], it.groupValues[3]) }
        for (pattern in dayFirst) {
            pattern.matchEntire(text)?.let { return at(it.groupValues[3].toInt(), it.groupValues[2], it.groupValues[1]) }
        }
        shortYear.matchEntire(text)?.let {
            // Wie bei Apple: zwanzig Jahre voraus, sonst das vorige Jahrhundert ("07.03.26" ist 2026).
            var year = 2000 + it.groupValues[3].toInt()
            if (year > LocalDate.now(zone).year + 20) year -= 100
            return at(year, it.groupValues[2], it.groupValues[1])
        }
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
            val household = targetHousehold(row, snapshot, fallbackHousehold) ?: fallbackHousehold
            val budget = row.budgetName?.let { name ->
                // Ein aktives geht vor; ein gelöschtes, das nur für frühere Monate bleibt, bekommt nichts Neues.
                snapshot.budgets.filter { !it.isHidden && it.name.equals(name, ignoreCase = true) && it.householdId == household }
                    .minByOrNull { it.isArchived }?.id
            }
            ImportedTransaction(household, budget, row.title, row.amount, row.bookedAt, row.note, row.type)
        }
}
