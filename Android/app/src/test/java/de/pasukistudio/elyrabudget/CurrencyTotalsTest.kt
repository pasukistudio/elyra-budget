package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.AreaScope
import de.pasukistudio.elyrabudget.data.CsvDialect
import de.pasukistudio.elyrabudget.data.Currencies
import de.pasukistudio.elyrabudget.data.CurrencyTotals
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.TransactionCsv
import de.pasukistudio.elyrabudget.data.TransactionPdf
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.Tx
import de.pasukistudio.elyrabudget.notify.NotificationPlanner
import de.pasukistudio.elyrabudget.notify.NotifyConfig
import de.pasukistudio.elyrabudget.sync.InvitationPreview
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId

/** Summen, Export, Import und Mitteilungen mit Währung je Bereich: nie eine Mischsumme, nie eine Umrechnung. */
class CurrencyTotalsTest {
    private val zone = ZoneId.of("Europe/Berlin")

    @After fun backToGerman() { TestTextSource.language = "de" }

    private fun area(id: String, name: String, currency: String) =
        Household(id, name, "house.fill", "#007AFF", 0, false, BigDecimal.ZERO, 70, 100, currency = currency)

    private val euro = area("e", "Haushalt", "EUR")
    private val pound = area("p", "Urlaub", "GBP")

    private fun tx(
        id: String, household: String, amount: String, title: String,
        type: TransactionType = TransactionType.EXPENSE, day: LocalDate = LocalDate.of(2026, 12, 2),
    ) = Tx(id, household, null, title, BigDecimal(amount), day.atTime(12, 0).atZone(zone).toInstant(), "", type, null, null, null, null, null)

    private val all = listOf(
        tx("1", "e", "10", "Brot"), tx("2", "e", "5", "Käse"),
        tx("3", "p", "3", "Tee"), tx("4", "p", "100", "Lohn", TransactionType.INCOME),
    )
    private val snapshot = Snapshot(households = listOf(euro, pound), transactions = all)

    private fun net(items: List<Tx>) = NotificationPlanner.netExpenses(items)
    private fun income(items: List<Tx>) = items.filter { it.type == TransactionType.INCOME }.fold(BigDecimal.ZERO) { s, t -> s + t.amount }
    private fun eur(value: String) = Currencies.format(BigDecimal(value), "EUR")
    private fun gbp(value: String) = Currencies.format(BigDecimal(value), "GBP")

    // MARK: Summen

    @Test fun totalsOverTwoCurrenciesGiveTwoParts() {
        val expenses = CurrencyTotals.text(all, snapshot, "EUR", ::net)
        assertEquals(eur("15") + " · " + gbp("3"), expenses)
        assertEquals(eur("0") + " · " + gbp("100"), CurrencyTotals.text(all, snapshot, "EUR", ::income))
        assertFalse(expenses.contains("18"))
        val groups = CurrencyTotals.grouped(all, snapshot, "EUR")
        assertEquals(listOf("EUR", "GBP"), groups.map { it.first })
        assertEquals(listOf(2, 2), groups.map { it.second.size })
    }

    @Test fun oneCurrencyStaysAPlainAmountAndNothingFallsBackToTheShownCurrency() {
        val one = all.filter { it.householdId == "e" }
        assertEquals(eur("15"), CurrencyTotals.text(one, snapshot, "USD", ::net))
        assertEquals(Currencies.format(BigDecimal.ZERO, "USD"), CurrencyTotals.text(emptyList(), snapshot, "USD") { BigDecimal.ONE })
        // Ohne Bereich im Stand gilt die Ersatzwährung.
        assertEquals("CHF", CurrencyTotals.code(all[0], Snapshot(), "CHF"))
    }

    @Test fun orderFollowsTheListAndUnknownCodesComeLastAlphabetically() {
        assertEquals(listOf("EUR", "GBP", "CZK", "AAA", "XYZ"), CurrencyTotals.ordered(listOf("XYZ", "GBP", "AAA", "EUR", "CZK")))
    }

    @Test fun totalsInEnglishUseTheEnglishFormat() {
        TestTextSource.language = "en"
        assertEquals(eur("15") + " · " + gbp("3"), CurrencyTotals.text(all, snapshot, "EUR", ::net))
    }

    // MARK: Bereichsumfang

    @Test fun withoutASelectedAreaOnlyTheShownCurrencyIsAddedUp() {
        assertTrue(AreaScope.contains(euro, null, "EUR"))
        assertFalse(AreaScope.contains(pound, null, "EUR"))
        assertTrue(AreaScope.contains(pound, null, "GBP"))
        // Ein gewählter Bereich entscheidet allein, egal in welcher Währung.
        assertTrue(AreaScope.contains(pound, "p", "EUR"))
        assertFalse(AreaScope.contains(euro, "p", "EUR"))
        assertTrue(AreaScope.contains(null, null, "EUR"))
    }

    // MARK: Mitteilungen und PDF

    private val notify = NotifyConfig(monthlySummary = true, dailyDigest = true)

    @Test fun notificationsNameOneTotalPerCurrency() {
        val november = listOf(
            tx("a", "e", "40", "A", day = LocalDate.of(2026, 11, 5)), tx("b", "p", "10", "B", day = LocalDate.of(2026, 11, 6)),
            tx("c", "p", "200", "C", TransactionType.INCOME, LocalDate.of(2026, 11, 7)),
        )
        val s = Snapshot(households = listOf(euro, pound), transactions = november)
        val item = NotificationPlanner.plan(s, notify, true, LocalDateTime.of(2026, 12, 1, 12, 0)) { false }
            .single { it.title == "Dein Monatsüberblick" }
        assertEquals("Letzten Monat: Ausgaben ${eur("40")} · ${gbp("10")}, Einnahmen ${eur("0")} · ${gbp("200")}.", item.body)

        val today = LocalDate.of(2026, 12, 2)
        val day = Snapshot(households = listOf(euro, pound), transactions = listOf(tx("x", "e", "10", "X", day = today), tx("y", "p", "5", "Y", day = today)))
        val digest = NotificationPlanner.plan(day, notify, true, LocalDateTime.of(2026, 12, 2, 12, 0)) { false }
            .single { it.title == "Dein Tagesüberblick" }
        assertEquals("Heute: 2 Buchungen, Ausgaben ${eur("10")} · ${gbp("5")}.", digest.body)
    }

    @Test fun pdfTotalsAndLinesUseTheCurrencyOfEachArea() {
        val pages = TransactionPdf.layout(all, "Dezember 2026", zone, "EUR") { snapshot.household(it)?.currency }
        val lines = pages.flatten().map { it.text }
        assertTrue(lines[2].contains(eur("15") + " · " + gbp("3")))
        assertTrue(lines.any { it.contains("Tee") && it.endsWith(gbp("3")) })
        assertTrue(lines.any { it.contains("Brot") && it.endsWith(eur("10")) })
    }

    // MARK: CSV

    private fun csv(items: List<Tx>, dialect: CsvDialect) = TransactionCsv.export(items, snapshot, zone, "EUR", dialect)

    @Test fun theCsvNamesTheCurrencyOfEachBookingsArea() {
        val lines = csv(all, CsvDialect.ENGLISH).split("\n")
        assertEquals("Date,Title,Type,Amount,Currency,Budget,Area,Note", lines[0])
        assertTrue(lines.any { it.contains(",Brot,") && it.contains(",10.00,EUR,") })
        assertTrue(lines.any { it.contains(",Tee,") && it.contains(",3.00,GBP,") })
    }

    @Test fun aFileOfAPoundAreaComesBackIntoThatAreaAndNotIntoAnother() {
        val poundOnly = all.filter { it.householdId == "p" }
        for (dialect in listOf(CsvDialect.GERMAN, CsvDialect.ENGLISH)) {
            val rows = TransactionCsv.parseResult(csv(poundOnly, dialect).toByteArray(), zone).rows
            assertEquals(listOf("GBP", "GBP"), rows.map { it.currencyCode })
            // In den Pfund-Bereich: alles hinein. In den Euro-Bereich: alles draußen.
            assertTrue(TransactionCsv.rowsInOtherCurrency(rows) { "GBP" }.isEmpty())
            assertEquals(setOf(0, 1), TransactionCsv.rowsInOtherCurrency(rows) { "EUR" })
        }
    }

    @Test fun anOlderFileWithoutTheCurrencyColumnTakesTheCurrencyOfTheArea() {
        val older = "Datum;Titel;Typ;Betrag;Budget;Bereich;Notiz\n05.03.2026;Brot;Ausgabe;2,50;;;\n"
        val rows = TransactionCsv.parseResult(older.toByteArray(), zone).rows
        assertEquals(1, rows.size)
        assertNull(rows[0].currencyCode)
        assertEquals(0, BigDecimal("2.5").compareTo(rows[0].amount))
        assertTrue(TransactionCsv.rowsInOtherCurrency(rows) { "GBP" }.isEmpty())
    }

    @Test fun anEmptyCellIsTheSameAsNoColumnAndACodeIsComparedInUpperCase() {
        val mixed = "Date,Title,Type,Amount,Currency\n2026-03-05,A,Expense,1.00,gbp\n2026-03-05,B,Expense,1.00,\n2026-03-05,C,Expense,1.00,USD\n"
        val rows = TransactionCsv.parseResult(mixed.toByteArray(), zone).rows
        assertEquals(listOf("GBP", null, "USD"), rows.map { it.currencyCode })
        assertEquals(setOf(2), TransactionCsv.rowsInOtherCurrency(rows) { "GBP" })
        // Kein Bereich bekannt: nichts zu vergleichen.
        assertTrue(TransactionCsv.rowsInOtherCurrency(rows) { null }.isEmpty())
    }

    @Test fun theTargetAreaDecidesTheCurrencyOfARow() {
        val file = "Date,Title,Type,Amount,Currency,Budget,Area,Note\n2026-03-05,Tee,Expense,3.00,GBP,,Urlaub,\n2026-03-05,Brot,Expense,3.00,GBP,,,\n"
        val rows = TransactionCsv.parseResult(file.toByteArray(), zone).rows
        // Zeile 0 nennt den Bereich Urlaub (Pfund), Zeile 1 kommt in den gewählten Euro-Bereich.
        assertEquals(setOf(1), TransactionCsv.rowsInOtherCurrency(rows, snapshot, "e", "EUR"))
        assertEquals(emptySet<Int>(), TransactionCsv.rowsInOtherCurrency(rows, snapshot, "p", "EUR"))
    }

    // MARK: Einladungsvorschau

    @Test fun theInvitationPreviewIsReadFromTheServerAnswer() = runBlocking {
        val server = FakeServer()
        server.invitations["ABCDEFGH2345"] = "Urlaub" to "GBP"
        val preview = InvitationPreview.load("abcd-efgh-2345") { server.invitationPreview(it) }
        assertEquals(InvitationPreview("Urlaub", "GBP"), preview)
        assertEquals(Currencies.title("GBP"), preview!!.currencyTitle)
        // Falscher Code: leere Liste, nichts anzeigen.
        assertNull(InvitationPreview.load("AAAAAAAAAAAA") { server.invitationPreview(it) })
        // Server ohne die Funktion: Der Fehler wird gefangen.
        server.hasInvitationPreview = false
        assertNull(InvitationPreview.load("ABCDEFGH2345") { server.invitationPreview(it) })
        // Ein Code, den die App nicht kennt, bleibt, wie er ist; fehlende Währung heißt Euro.
        assertEquals("XYZ", InvitationPreview.first("""[{"name":"A","currency":"XYZ"}]""")!!.currencyTitle)
        assertEquals("EUR", InvitationPreview.first("""[{"name":"A","currency":null}]""")!!.currency)
        assertNull(InvitationPreview.first("not json"))
        assertNull(InvitationPreview.first("{}"))
    }
}
