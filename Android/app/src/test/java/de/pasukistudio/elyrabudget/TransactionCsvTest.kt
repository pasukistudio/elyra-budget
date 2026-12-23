package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.AmountParser
import de.pasukistudio.elyrabudget.data.CsvDialect
import de.pasukistudio.elyrabudget.data.CsvImportException
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionCsv
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.saveAreaOptions
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.data.Budget
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.data.str
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import de.pasukistudio.elyrabudget.data.setCurrency
import org.junit.Test
import java.math.BigDecimal
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId

class TransactionCsvTest {
    private val zone = ZoneId.of("Europe/Berlin")

    @Test
    fun amountsLikeTheIosParser() {
        assertEquals(BigDecimal("12.50"), AmountParser.parse("12,50"))
        assertEquals(BigDecimal("1234.56"), AmountParser.parse("1.234,56 €"))
        assertEquals(BigDecimal("1234.56"), AmountParser.parse("1,234.56"))
        assertEquals(BigDecimal("1800"), AmountParser.parse("1.800"))
        assertEquals(BigDecimal("0.800"), AmountParser.parse("0.800"))
        assertEquals(BigDecimal("1234567"), AmountParser.parse("1.234.567"))
        assertEquals(BigDecimal("-5.5"), AmountParser.parse("-5,5"))
        assertEquals(BigDecimal("1234.5"), AmountParser.parse("CHF 1'234.5"))
        assertNull(AmountParser.parse("abc"))
        assertNull(AmountParser.parse(""))
        assertNull(AmountParser.parse("--"))
    }

    @Test
    fun exportMatchesTheIosFormat() {
        val d = Device(FakeServer(), "me")
        d.repo.ensureDefaultHousehold()
        val household = d.repo.snapshot().households.first().id
        d.repo.saveBudget(null, household, "Essen", "cart.fill", "#FF9500", BigDecimal("300"), true)
        val budget = d.repo.snapshot().budgets.first().id
        d.repo.saveTransaction(null, household, budget, "Spät", BigDecimal("100"), LocalDate.of(2026, 12, 5), "", TransactionType.INCOME)
        d.repo.saveTransaction(null, household, budget, "Rewe; \"Markt\"", BigDecimal("12.50"), LocalDate.of(2026, 12, 2), "a\nb", TransactionType.EXPENSE)
        val snapshot = d.repo.snapshot()
        val csv = TransactionCsv.export(snapshot.transactions.filter { true }, snapshot, zone)
        val lines = csv.split("\n")
        assertEquals("Datum;Titel;Typ;Betrag;Währung;Budget;Bereich;Notiz", lines[0])
        // Aufsteigend nach Datum, Zitate verdoppelt.
        assertEquals("02.12.2026;\"Rewe; \"\"Markt\"\"\";Ausgabe;12,50;EUR;Essen;Persönlich;\"a", lines[1])
        assertEquals("b\"", lines[2])
        assertEquals("05.12.2026;Spät;Einnahme;100,00;EUR;Essen;Persönlich;", lines[3])
        assertEquals("", lines[4])

        // Der eigene Export lässt sich wieder lesen.
        val rows = TransactionCsv.parse(csv.toByteArray(), zone)
        assertEquals(2, rows.size)
        assertEquals("Rewe; \"Markt\"", rows[0].title)
        assertEquals("a\nb", rows[0].note)
        assertEquals(0, BigDecimal("12.5").compareTo(rows[0].amount))
        assertEquals(TransactionType.INCOME, rows[1].type)
        assertEquals(LocalDate.of(2026, 12, 5), rows[1].date(zone))
    }

    @Test
    fun exportAmountsUseDecimalComma() {
        assertEquals("-5,00", TransactionCsv.exportAmount(BigDecimal("-5")))
        assertEquals("0,10", TransactionCsv.exportAmount(BigDecimal("0.1")))
        assertEquals("1234567,89", TransactionCsv.exportAmount(BigDecimal("1234567.891")))
        assertEquals("0,00", TransactionCsv.exportAmount(BigDecimal.ZERO))
        assertEquals("1234,50", TransactionCsv.exportAmount(BigDecimal("1234.5")))
    }

    @Test
    fun exportStartsWithBomAndProtectsFormulas() {
        val d = Device(FakeServer(), "me")
        d.repo.ensureDefaultHousehold()
        val household = d.repo.snapshot().households.first().id
        d.repo.saveTransaction(null, household, null, "=SUMME(A1)", BigDecimal("3"), LocalDate.of(2026, 12, 2), "@Notiz", TransactionType.EXPENSE)
        d.repo.saveTransaction(null, household, null, "-Kaffee", BigDecimal("4"), LocalDate.of(2026, 12, 3), "+49 1", TransactionType.EXPENSE)
        val snapshot = d.repo.snapshot()
        val bytes = TransactionCsv.exportBytes(snapshot.transactions, snapshot, zone)
        assertEquals(0xEF.toByte(), bytes[0]); assertEquals(0xBB.toByte(), bytes[1]); assertEquals(0xBF.toByte(), bytes[2])
        val text = String(bytes, Charsets.UTF_8)
        assertTrue(text.startsWith("\uFEFFDatum;"))
        assertTrue(text.contains("02.12.2026;'=SUMME(A1);Ausgabe;3,00;EUR;;Persönlich;'@Notiz"))
        assertTrue(text.contains("03.12.2026;'-Kaffee;Ausgabe;4,00;EUR;;Persönlich;'+49 1"))
        // Rundlauf: der eigene Import liest die geschützten Felder wieder.
        val rows = TransactionCsv.parse(bytes, zone)
        assertEquals(listOf("=SUMME(A1)", "-Kaffee"), rows.map { it.title })
        assertEquals(listOf("@Notiz", "+49 1"), rows.map { it.note })
        assertEquals(BigDecimal("3.00"), rows[0].amount)
        assertEquals(TransactionType.EXPENSE, rows[0].type)
    }

    @Test
    fun trailingAndUnicodeMinusAndBadSigns() {
        assertEquals(BigDecimal("-12.50"), AmountParser.parse("12,50-"))
        assertEquals(BigDecimal("-1234.56"), AmountParser.parse("1.234,56-"))
        assertEquals(BigDecimal("-48.60"), AmountParser.parse("\u221248,60 €"))
        assertEquals(BigDecimal("5"), AmountParser.parse("+5"))
        for (bad in listOf("5-3", "1,00-2", "--5", "5+", "-")) assertNull(bad, AmountParser.parse(bad))
    }

    @Test
    fun moreDateFormats() {
        fun day(text: String) = TransactionCsv.parseDate(text, zone)?.atZone(zone)?.toLocalDate()
        assertEquals(LocalDate.of(2026, 3, 7), day("7.3.2026"))
        assertEquals(LocalDate.of(2026, 3, 7), day("7/3/2026"))
        assertEquals(LocalDate.of(2026, 3, 7), day("07-03-2026"))
        assertEquals(LocalDate.of(2026, 3, 7), day("07.03.26"))
        assertEquals(LocalDate.of(2026, 3, 7), day("7.3.26"))
        assertEquals(LocalDate.of(1999, 3, 7), day("07.03.99"))
        assertNull(day("31.02.2026"))
        assertNull(day("07.03.1850"))
        assertNull(day("2026"))
    }

    @Test
    fun separatorComesFromTheHeader() {
        // Ein Semikolon in einer Notiz ändert das Trennzeichen der Kopfzeile nicht.
        val comma = "Datum,Titel,Betrag,Notiz\n01.12.2026,A,\"1,5\",a;b\n"
        assertEquals(',', TransactionCsv.detectSeparator(comma))
        assertEquals("a;b", TransactionCsv.parse(comma.toByteArray(), zone).single().note)
        assertEquals(';', TransactionCsv.detectSeparator("Datum;Titel;Betrag\n"))
        assertEquals('\t', TransactionCsv.detectSeparator("Datum\tTitel\tBetrag\n"))
        // Ohne Trenner in der Kopfzeile entscheiden die Zeilen darunter, Anführungszeichen zählen nicht.
        assertEquals(';', TransactionCsv.detectSeparator("Name\n\"a,b,c\";x;y\nq;r\n"))
        assertEquals(',', TransactionCsv.detectSeparator("Name\n"))
    }

    @Test
    fun typeFollowsSignWithoutTypeColumnAndAmountIsAbsolute() {
        val result = TransactionCsv.parseResult("Datum;Titel;Betrag\n01.12.2026;A;-5,00\n02.12.2026;B;7\nkaputt;C;1\n".toByteArray(), zone)
        assertEquals(2, result.rows.size)
        assertEquals(1, result.skippedCount)
        assertEquals(TransactionType.EXPENSE, result.rows[0].type)
        assertEquals(BigDecimal("5.00"), result.rows[0].amount)
        assertEquals(TransactionType.INCOME, result.rows[1].type)
    }

    @Test
    fun findsLikelyDuplicates() {
        val d = Device(FakeServer(), "me")
        d.repo.ensureDefaultHousehold()
        val household = d.repo.snapshot().households.first().id
        d.repo.saveTransaction(null, household, null, "Café Müller", BigDecimal("4.5"), LocalDate.of(2026, 12, 2), "", TransactionType.EXPENSE)
        val existing = d.repo.snapshot().transactions
        val rows = TransactionCsv.parse(
            ("Datum;Titel;Betrag;Typ\n" +
                "02.12.2026; cafe muller ;4,50;Ausgabe\n" +
                "03.12.2026;Café Müller;4,50;Ausgabe\n" +
                "02.12.2026;Café Müller;4,60;Ausgabe\n" +
                "02.12.2026;Café Müller;4,50;Einnahme\n").toByteArray(),
            zone,
        )
        assertEquals(setOf(0), TransactionCsv.likelyDuplicates(rows, existing, zone))
    }

    @Test
    fun aRoundedUpBookingIsAlsoKnownByTheAmountThatWasTyped() {
        val d = Device(FakeServer(), "me")
        d.repo.ensureDefaultHousehold()
        val household = d.repo.snapshot().households.first().id
        d.repo.saveAreaOptions(household, 70, 100, true)
        d.repo.saveTransaction(null, household, null, "Kaffee", BigDecimal("4.30"), LocalDate.of(2026, 12, 2), "", TransactionType.EXPENSE)
        val existing = d.repo.snapshot().transactions
        assertEquals(0, existing.single().amount.compareTo(BigDecimal("5")))
        val rows = TransactionCsv.parse(
            ("Datum;Titel;Betrag;Typ\n" +
                "02.12.2026;Kaffee;4,30;Ausgabe\n" +
                "02.12.2026;Kaffee;5,00;Ausgabe\n" +
                "02.12.2026;Kaffee;4,40;Ausgabe\n").toByteArray(),
            zone,
        )
        assertEquals(setOf(0, 1), TransactionCsv.likelyDuplicates(rows, existing, zone))
    }

    @Test
    fun fileNames() {
        assertEquals("Elyra-Budget-2026-03.csv", TransactionCsv.fileName(YearMonth.of(2026, 3), "csv"))
    }

    @Test
    fun parsesSeparatorsHeadersAndDateFormats() {
        val csv = "﻿Titel,DATUM,Betrag,Typ,Notiz\r\n" +
            "Kaffee,03.12.2026,\"3,50\",Ausgabe,\r\n" +
            "Gehalt,2026-12-01,2.500,income,\"mit, Komma\"\r\n" +
            "Retoure,5/12/2026,10,Rückerstattung,\r\n" +
            "Zeit,2026-12-04T10:30:00+0100,1,expense,\r\n" +
            ",,,\r\n"
        val rows = TransactionCsv.parse(csv.toByteArray(), zone)
        assertEquals(4, rows.size)
        assertEquals(BigDecimal("3.50"), rows[0].amount)
        assertEquals(LocalDate.of(2026, 12, 3), rows[0].date(zone))
        assertEquals(TransactionType.EXPENSE, rows[0].type)
        assertEquals(TransactionType.INCOME, rows[1].type)
        assertEquals(BigDecimal("2500"), rows[1].amount)
        assertEquals("mit, Komma", rows[1].note)
        assertEquals(TransactionType.REFUND, rows[2].type)
        assertEquals(LocalDate.of(2026, 12, 5), rows[2].date(zone))
        assertEquals("2026-12-04T09:30:00Z", rows[3].bookedAt.toString())
    }

    @Test
    fun readsWindows1252() {
        val bytes = "Datum;Titel;Betrag\n01.12.2026;Bäckerei Müller;4,20\n".toByteArray(charset("windows-1252"))
        assertEquals("Bäckerei Müller", TransactionCsv.parse(bytes, zone).single().title)
    }

    @Test
    fun errorMessages() {
        fun message(text: String): String = try {
            TransactionCsv.parse(text.toByteArray(), zone); fail("erwartet"); ""
        } catch (error: CsvImportException) { error.message.orEmpty() }
        assertEquals("Die Datei enthält keine gültige Kopfzeile.", message("Name;Wert\nA;1\n"))
        assertEquals("Die Datei enthält keine gültige Kopfzeile.", message("Datum;Titel;Betrag\n"))
        assertEquals(
            "2 Zeilen konnten nicht erkannt werden. Bitte prüfe Datum, Titel und Betrag.",
            message("Datum;Titel;Betrag\nkaputt;A;1\n01.12.2026;;3\n"),
        )
    }

    @Test
    fun matchesAreasAndBudgetsByName() {
        fun household(id: String, name: String) = Household(id, name, "person.fill", "#000000", 0, false, BigDecimal.ZERO, 70, 100)
        fun budget(id: String, house: String, name: String) = Budget(id, house, name, "cart.fill", "#000000", BigDecimal.ZERO, true, 0, false)
        val snapshot = Snapshot(
            households = listOf(household("h1", "Persönlich"), household("h2", "Haushalt")),
            budgets = listOf(budget("b1", "h1", "Essen"), budget("b2", "h2", "Essen")),
        )
        val rows = TransactionCsv.parse(
            "Datum;Titel;Betrag;Budget;Bereich\n01.12.2026;A;1;essen;haushalt\n01.12.2026;B;2;Essen;\n01.12.2026;C;3;Unbekannt;Gibt es nicht\n".toByteArray(), zone,
        )
        val drafts = TransactionCsv.drafts(rows, snapshot, "h1")
        assertEquals(listOf("h2", "h1", "h1"), drafts.map { it.household })
        assertEquals(listOf("b2", "b1", null), drafts.map { it.budgetId })
    }

    @Test
    fun importWritesAllRowsThroughTheRepository() {
        val d = Device(FakeServer(), "me")
        d.repo.ensureDefaultHousehold()
        val household = d.repo.snapshot().households.first().id
        val rows = TransactionCsv.parse("Datum;Titel;Betrag;Typ\n01.12.2026;A;-5,00;Ausgabe\n02.12.2026;B;7;Einnahme\n".toByteArray(), zone)
        val count = d.repo.importTransactions(TransactionCsv.drafts(rows, d.repo.snapshot(), household))
        assertEquals(2, count)
        val stored = d.store.all(Table.TRANSACTIONS)
        assertEquals(setOf("A", "B"), stored.map { it.str("title") }.toSet())
        assertEquals(BigDecimal("5.00"), d.repo.snapshot().transactions.first { it.title == "A" }.amount)
        assertEquals(TransactionType.INCOME, d.repo.snapshot().transactions.first { it.title == "B" }.type)
        assertEquals(2, stored.map { it.id() }.toSet().size)
    }

    // MARK: Dialekt je App-Sprache (wie `csvFollowsTheLanguageOfTheApp` auf iOS)

    private inline fun <T> inEnglish(block: () -> T): T {
        TestTextSource.language = "en"
        try { return block() } finally { TestTextSource.language = "de" }
    }

    private fun sampleExport(): String {
        val d = Device(FakeServer(), "me")
        d.repo.ensureDefaultHousehold()
        val household = d.repo.snapshot().households.first().id
        d.repo.setCurrency(household, "USD")
        d.repo.saveBudget(null, household, "Food", "cart.fill", "#FF9500", BigDecimal("300"), true)
        val budget = d.repo.snapshot().budgets.first().id
        d.repo.saveTransaction(null, household, budget, "Coffee, large", BigDecimal("4.30"), LocalDate.of(2026, 3, 7), "", TransactionType.EXPENSE)
        d.repo.saveTransaction(null, household, null, "Salary", BigDecimal("2500"), LocalDate.of(2026, 3, 8), "", TransactionType.INCOME)
        d.repo.saveTransaction(null, household, null, "Shoes", BigDecimal("20"), LocalDate.of(2026, 3, 9), "", TransactionType.REFUND)
        val snapshot = d.repo.snapshot()
        return TransactionCsv.export(snapshot.transactions, snapshot, zone, "USD")
    }

    @Test
    fun dialectFollowsTheAppLanguage() {
        assertEquals(CsvDialect.GERMAN, CsvDialect.current)
        assertEquals(CsvDialect.ENGLISH, inEnglish { CsvDialect.current })
        assertEquals(listOf("Datum", "Titel", "Typ", "Betrag", "Währung", "Budget", "Bereich", "Notiz"), CsvDialect.GERMAN.header)
        assertEquals(listOf("Date", "Title", "Type", "Amount", "Currency", "Budget", "Area", "Note"), CsvDialect.ENGLISH.header)
    }

    @Test
    fun dateAndAmountFollowTheDialect() {
        val day = LocalDate.of(2026, 3, 7)
        assertEquals("2026-03-07", TransactionCsv.exportDate(day, CsvDialect.ENGLISH))
        assertEquals("07.03.2026", TransactionCsv.exportDate(day, CsvDialect.GERMAN))
        assertEquals("1234.50", TransactionCsv.exportAmount(BigDecimal("1234.5"), CsvDialect.ENGLISH))
        assertEquals("1234,50", TransactionCsv.exportAmount(BigDecimal("1234.5"), CsvDialect.GERMAN))
    }

    @Test
    fun englishExportUsesCommaPointAndIsoDate() {
        val lines = inEnglish { sampleExport() }.split("\n")
        assertEquals("Date,Title,Type,Amount,Currency,Budget,Area,Note", lines[0])
        assertEquals("2026-03-07,\"Coffee, large\",Expense,4.30,USD,Food,Personal,", lines[1])
        assertEquals("2026-03-08,Salary,Income,2500.00,USD,,Personal,", lines[2])
        assertEquals("2026-03-09,Shoes,Refund,20.00,USD,,Personal,", lines[3])
    }

    @Test
    fun germanExportKeepsSemicolonAndDecimalComma() {
        val lines = sampleExport().split("\n")
        assertEquals("Datum;Titel;Typ;Betrag;Währung;Budget;Bereich;Notiz", lines[0])
        assertEquals("07.03.2026;Coffee, large;Ausgabe;4,30;USD;Food;Persönlich;", lines[1])
        assertEquals("09.03.2026;Shoes;Rückerstattung;20,00;USD;;Persönlich;", lines[3])
    }

    @Test
    fun exportsOfBothLanguagesRoundTripInBothAppLanguages() {
        val english = inEnglish { sampleExport() }
        val german = sampleExport()
        for (language in listOf("de", "en")) {
            TestTextSource.language = language
            try {
                for ((csv, area) in listOf(english to "Personal", german to "Persönlich")) {
                    val rows = TransactionCsv.parse(("﻿" + csv).toByteArray(), zone)
                    assertEquals(3, rows.size)
                    assertEquals("Coffee, large", rows[0].title)
                    assertEquals(0, BigDecimal("4.30").compareTo(rows[0].amount))
                    assertEquals("Food", rows[0].budgetName)
                    assertEquals(area, rows[0].areaName)
                    assertEquals(listOf(TransactionType.EXPENSE, TransactionType.INCOME, TransactionType.REFUND), rows.map { it.type })
                    assertEquals(0, BigDecimal("2500").compareTo(rows[1].amount))
                    assertEquals(LocalDate.of(2026, 3, 9), rows[2].date(zone))
                }
            } finally { TestTextSource.language = "de" }
        }
    }

    @Test
    fun importReadsTheEnglishExportFormat() {
        val text = "Date,Title,Type,Amount,Currency,Budget,Area,Note\n" +
            "2026-03-07,\"Coffee, large\",Expense,4.30,USD,Food,Personal,\n" +
            "2026-03-08,Salary,Income,2500.00,USD,,Personal,\n" +
            "2026-03-09,Shoes,Refund,20.00,USD,,,\n"
        val rows = TransactionCsv.parse(text.toByteArray(), zone)
        assertEquals(3, rows.size)
        assertEquals("Coffee, large", rows[0].title)
        assertEquals(0, BigDecimal("4.3").compareTo(rows[0].amount))
        assertEquals(TransactionType.EXPENSE, rows[0].type)
        assertEquals("Food", rows[0].budgetName)
        assertEquals(TransactionType.INCOME, rows[1].type)
        assertEquals(TransactionType.REFUND, rows[2].type)
        assertEquals("Personal", rows[1].areaName)
    }

    @Test
    fun englishHeadersAreFoundInAnyOrder() {
        val row = TransactionCsv.parse("NOTE,amount,Title,DATE\nx,1.5,A,2026-03-07\n".toByteArray(), zone).single()
        assertEquals("x", row.note)
        assertEquals(0, BigDecimal("1.5").compareTo(row.amount))
    }

    @Test
    fun errorMessagesFollowTheLanguage() {
        fun message(text: String): String = try {
            TransactionCsv.parse(text.toByteArray(), zone); fail("erwartet"); ""
        } catch (error: CsvImportException) { error.message.orEmpty() }
        inEnglish {
            assertEquals("The file doesn’t contain a valid header row.", message("Name;Wert\nA;1\n"))
            assertEquals("1 row couldn’t be recognized. Please check the date, title, and amount.", message("Date,Title,Amount\nbad,A,1\n"))
            assertEquals("2 rows couldn’t be recognized. Please check the date, title, and amount.", message("Date,Title,Amount\nbad,A,1\n2026-03-07,,3\n"))
        }
    }

    @Test
    fun importMatchesThePersonalAreaInBothLanguages() {
        fun household(id: String, name: String) = Household(id, name, "person.fill", "#000000", 0, false, BigDecimal.ZERO, 70, 100)
        val snapshot = Snapshot(households = listOf(household("h2", "Household"), household("h1", "Personal")))
        val rows = TransactionCsv.parse(
            "Datum;Titel;Betrag;Bereich\n01.12.2026;A;1;Persönlich\n01.12.2026;B;2;personal\n01.12.2026;C;3;Household\n01.12.2026;D;4;Other\n".toByteArray(), zone,
        )
        assertEquals(listOf("h1", "h1", "h2", "h2"), TransactionCsv.drafts(rows, snapshot, "h2").map { it.household })
        // Der deutsche Standardbereich nimmt auch Zeilen aus einer englischen Datei auf.
        val german = Snapshot(households = listOf(household("h1", "Persönlich"), household("h2", "Haushalt")))
        val english = TransactionCsv.parse("Date,Title,Amount,Area\n2026-12-01,A,1,Personal\n".toByteArray(), zone)
        assertEquals(listOf("h1"), TransactionCsv.drafts(english, german, "h2").map { it.household })
    }

    // MARK: - Einzelne Anführungszeichen und Zeilenenden

    @Test
    fun aLoneQuoteDoesNotSwallowTheFollowingRows() {
        val text = "Datum;Titel;Betrag\n05.01.2026;12\" Pizza;-9\n06.01.2026;\"Offen;-5\n07.01.2026;\"Zoll\" Adapter;-7\n08.01.2026;Kino;-12\n"
        val result = TransactionCsv.parseResult(text.toByteArray(), zone)
        assertEquals(listOf("12\" Pizza", "\"Offen", "\"Zoll\" Adapter", "Kino"), result.rows.map { it.title })
        assertEquals(listOf("9", "5", "7", "12"), result.rows.map { it.amount.toPlainString() })
        assertEquals(0, result.skippedCount)
    }

    @Test
    fun twoLoneQuotesDoNotMergeTheRowsBetween() {
        val text = "Datum;Titel;Betrag\n05.01.2026;Rohr 3\" lang;-9\n06.01.2026;Brot;-5\n07.01.2026;Rohr 5\" kurz;-7\n"
        assertEquals(listOf("Rohr 3\" lang", "Brot", "Rohr 5\" kurz"), TransactionCsv.parse(text.toByteArray(), zone).map { it.title })
    }

    @Test
    fun quotedFieldsStillReadAsBefore() {
        val text = "Datum,Titel,Betrag,Notiz\n05.01.2026, \"Kaffee, \"\"groß\"\"\" ,-9,\"\"\n06.01.2026,\"\"\"\",-5,\"a\nb\"\n"
        val rows = TransactionCsv.parse(text.toByteArray(), zone)
        assertEquals(listOf("Kaffee, \"groß\"", "\""), rows.map { it.title })
        assertEquals(listOf("", "a\nb"), rows.map { it.note })
    }

    @Test
    fun aFileWithOnlyCarriageReturnsHasSeveralRows() {
        val cr = "Datum;Titel;Betrag\r05.01.2026;A;-1\r06.01.2026;B;-2\r"
        assertEquals(listOf("A", "B"), TransactionCsv.parse(cr.toByteArray(), zone).map { it.title })
        val crlf = "Datum;Titel;Betrag;Notiz\r\n05.01.2026;A;-1;\"x\r\ny\"\r\n"
        assertEquals("x\ny", TransactionCsv.parse(crlf.toByteArray(), zone).single().note)
    }

    @Test
    fun aCarriageReturnInATextSurvivesTheRoundTrip() {
        assertEquals("\"a\rb\"", TransactionCsv.escape("a\rb"))
    }

    // MARK: - Zielbereich

    @Test
    fun anActiveAreaGoesBeforeAnArchivedOneOfTheSameName() {
        fun household(id: String, name: String, archived: Boolean) = Household(id, name, "person.fill", "#000000", 0, archived, BigDecimal.ZERO, 70, 100)
        val row = TransactionCsv.parse("Datum;Titel;Betrag;Bereich\n01.12.2026;A;1;haushalt\n".toByteArray(), zone).single()
        val both = Snapshot(households = listOf(household("old", "Haushalt", true), household("new", "Haushalt", false)))
        assertEquals("new", TransactionCsv.targetHousehold(row, both, "x"))
        val only = Snapshot(households = listOf(household("old", "Haushalt", true)))
        assertEquals("old", TransactionCsv.targetHousehold(row, only, "x"))
    }

    @Test
    fun thePreviewNamesTheAreasAndHowManyRowsEachGets() {
        fun household(id: String, name: String, archived: Boolean = false) = Household(id, name, "person.fill", "#000000", 0, archived, BigDecimal.ZERO, 70, 100)
        val snapshot = Snapshot(households = listOf(household("p", "Privat"), household("a", "Ärger", archived = true), household("z", "Zuhause")))
        val rows = TransactionCsv.parse(
            "Datum;Titel;Betrag;Bereich\n01.12.2026;A;1;Zuhause\n01.12.2026;B;2;ärger\n01.12.2026;C;3;Urlaub\n01.12.2026;D;4;\n".toByteArray(), zone,
        )
        val all = TransactionCsv.importTargets(rows, emptySet(), snapshot, "p")
        assertEquals(listOf("Ärger", "Privat", "Zuhause"), all.map { it.name })
        assertEquals(listOf(true, false, false), all.map { it.isArchived })
        // Unbekannte und fehlende Namen kommen in den offenen Bereich.
        assertEquals(listOf(1, 2, 1), all.map { it.count })
        // Übersprungene Zeilen zählen nicht.
        assertEquals(listOf("Privat" to 1), TransactionCsv.importTargets(rows, setOf(0, 1, 3), snapshot, "p").map { it.name to it.count })
    }

    @Test
    fun anArchivedAreaOnScreenIsNotTheFallback() {
        fun household(id: String, archived: Boolean) = Household(id, id, "person.fill", "#000000", 0, archived, BigDecimal.ZERO, 70, 100)
        val snapshot = Snapshot(households = listOf(household("old", true), household("a", false), household("b", false)))
        assertEquals("b", TransactionCsv.importFallback(snapshot, "b"))
        assertEquals("a", TransactionCsv.importFallback(snapshot, "old"))
        assertEquals("a", TransactionCsv.importFallback(snapshot, null))
        assertNull(TransactionCsv.importFallback(Snapshot(households = listOf(household("old", true))), "old"))
    }
}
