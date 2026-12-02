package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.AmountParser
import de.pasukistudio.elyrabudget.data.CsvImportException
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionCsv
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.data.Budget
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.data.str
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.fail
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
        assertEquals("02.12.2026;\"Rewe; \"\"Markt\"\"\";Ausgabe;12.5;EUR;Essen;Persönlich;\"a", lines[1])
        assertEquals("b\"", lines[2])
        assertEquals("05.12.2026;Spät;Einnahme;100;EUR;Essen;Persönlich;", lines[3])
        assertEquals("", lines[4])

        // Der eigene Export lässt sich wieder lesen.
        val rows = TransactionCsv.parse(csv.toByteArray(), zone)
        assertEquals(2, rows.size)
        assertEquals("Rewe; \"Markt\"", rows[0].title)
        assertEquals("a\nb", rows[0].note)
        assertEquals(BigDecimal("12.5"), rows[0].amount)
        assertEquals(TransactionType.INCOME, rows[1].type)
        assertEquals(LocalDate.of(2026, 12, 5), rows[1].date(zone))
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
}
