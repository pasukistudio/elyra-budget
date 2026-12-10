package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.AnalyticsSummary
import de.pasukistudio.elyrabudget.data.BackupCodec
import de.pasukistudio.elyrabudget.data.BackupException
import de.pasukistudio.elyrabudget.data.Currencies
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.TransactionPdf
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.Tx
import de.pasukistudio.elyrabudget.data.contentsOf
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId

/** Die Texte, Zahlen und der Standardbereich der Datenschicht in beiden Sprachen (wie `ElyraBudgetTests+Englisch`). */
class DataEnglishTest {
    private val zone = ZoneId.of("Europe/Berlin")

    private inline fun <T> inEnglish(block: () -> T): T {
        TestTextSource.language = "en"
        try { return block() } finally { TestTextSource.language = "de" }
    }

    private fun norm(text: String) = text.replace(' ', ' ').replace(' ', ' ')

    private fun tx(title: String, amount: String, date: LocalDate, type: TransactionType = TransactionType.EXPENSE) = Tx(
        id = "$title-$date", householdId = "h", budgetId = null, title = title, amount = BigDecimal(amount),
        bookedAt = date.atTime(12, 0).atZone(zone).toInstant(), note = "", type = type,
        fixedCostId = null, fixedCostOccurrence = null, fixedCostAutomatic = null, goalCovered = null, receiptPath = null,
    )

    // MARK: Standardbereich

    @Test
    fun personalAreaIsRecognisedInBothLanguages() {
        for (name in listOf("Persönlich", "persönlich", " Personal ", "PERSONAL", "personal")) {
            assertTrue(name, Household.isPersonalName(name))
        }
        for (name in listOf("Household", "Haushalt", "Personally", "")) assertFalse(name, Household.isPersonalName(name))
    }

    @Test
    fun defaultAreaIsNamedByTheDeviceLanguage() {
        val german = Device(FakeServer(), "me").also { it.repo.ensureDefaultHousehold() }
        assertEquals("Persönlich", german.repo.snapshot().households.single().name)
        val english = inEnglish { Device(FakeServer(), "me").also { it.repo.ensureDefaultHousehold() } }
        val area = english.repo.snapshot().households.single()
        assertEquals("Personal", area.name)
        assertTrue(area.hasPersonalName)
        // Ein vorhandener Bereich wird nie umbenannt, auch wenn die Sprache wechselt.
        inEnglish { german.repo.ensureDefaultHousehold() }
        english.repo.ensureDefaultHousehold()
        assertEquals("Persönlich", german.repo.snapshot().households.single().name)
        assertEquals("Personal", english.repo.snapshot().households.single().name)
    }

    @Test
    fun onlyOnePersonalAreaWhateverTheSpelling() {
        fun area(id: String, name: String) = Household(id, name, "person.fill", "#000000", 0, false, BigDecimal.ZERO, 70, 100)
        val personal = area("a", "Personal")
        val other = area("b", "Household")
        assertTrue(Household.keepsName(personal, listOf(personal, other)))
        assertTrue(Household.isNameTaken("Persönlich", null, listOf(personal, other)))
        assertTrue(Household.isNameTaken(" personal ", other, listOf(personal, other)))
        assertFalse(Household.isNameTaken("Personal", personal, listOf(personal, other)))
        // Zwei Standardbereiche in verschiedenen Sprachen: keiner behält den Namen.
        val german = area("c", "Persönlich")
        assertFalse(Household.keepsName(personal, listOf(personal, german)))
    }

    // MARK: Texte

    @Test
    fun transactionTypeTitles() {
        assertEquals(listOf("Ausgabe", "Einnahme", "Rückerstattung"), TransactionType.entries.map { it.title })
        assertEquals(listOf("Expense", "Income", "Refund"), inEnglish { TransactionType.entries.map { it.title } })
    }

    @Test
    fun backupErrorsFollowTheLanguage() {
        assertEquals("Die Sicherungsdatei ist ungültig oder unvollständig.", BackupException.invalidFile().message)
        inEnglish {
            assertEquals("The backup file is invalid or incomplete.", BackupException.invalidFile().message)
            assertEquals("This backup file requires a newer version of the app (version 3).", BackupException.unsupportedVersion(3).message)
            assertEquals("The imported data couldn’t be saved: disk full", BackupException.saveFailed("disk full").message)
            try { BackupCodec.parse("no json".toByteArray(), zone); fail("erwartet") } catch (error: BackupException) {
                assertEquals("The backup file is invalid or incomplete.", error.message)
            }
        }
    }

    @Test
    fun noBudgetCategoryFollowsTheLanguage() {
        val list = listOf(tx("Kaffee", "3", LocalDate.of(2026, 12, 2)))
        assertEquals(listOf("Ohne Budget"), AnalyticsSummary.of(Snapshot(), list).categories.map { it.name })
        assertEquals(listOf("No Budget"), inEnglish { AnalyticsSummary.of(Snapshot(), list).categories.map { it.name } })
    }

    @Test
    fun areaContentsSummaryUsesPlurals() {
        val d = Device(FakeServer(), "me")
        d.repo.ensureDefaultHousehold()
        val household = d.repo.snapshot().households.single().id
        d.repo.saveTransaction(null, household, null, "A", BigDecimal.ONE, LocalDate.of(2026, 12, 2), "", TransactionType.EXPENSE)
        d.repo.saveBudget(null, household, "B", "cart.fill", "#FF9500", BigDecimal("300"), true)
        assertEquals("1 Buchung, 1 Budget, 0 Fixkosten, 0 Sparziele", d.repo.contentsOf(household).summary)
        assertEquals("1 transaction, 1 budget, 0 fixed costs, 0 savings goals", inEnglish { d.repo.contentsOf(household).summary })
    }

    // MARK: Zahlen

    @Test
    fun amountsFollowTheLanguageOfTheApp() {
        assertEquals("1.234,50 €", norm(Currencies.format(BigDecimal("1234.5"), "EUR")))
        inEnglish {
            assertEquals("€1,234.50", norm(Currencies.format(BigDecimal("1234.5"), "EUR")))
            assertEquals("$12.50", norm(Currencies.format(BigDecimal("12.5"), "USD")))
            assertEquals("£12.50", norm(Currencies.format(BigDecimal("12.5"), "GBP")))
            assertEquals("€1,800", norm(Currencies.formatWhole(BigDecimal("1800"), "EUR")))
            // Unbekannt fällt auf Euro, die Liste der Währungen bleibt.
            assertEquals("€1.00", norm(Currencies.format(BigDecimal.ONE, "JPY")))
        }
        assertEquals("1.800 €", norm(Currencies.formatWhole(BigDecimal("1800"), "EUR")))
        assertEquals(listOf("EUR", "USD", "GBP", "CHF", "CAD", "AUD", "NZD", "SEK", "NOK", "DKK", "PLN", "CZK"), Currencies.known)
    }

    // MARK: PDF

    @Test
    fun pdfFollowsTheLanguage() {
        val list = listOf(
            tx("Coffee", "3.5", LocalDate.of(2026, 12, 2)),
            tx("Salary", "100", LocalDate.of(2026, 12, 1), TransactionType.INCOME),
        )
        val lines = inEnglish { TransactionPdf.layout(list, "December 2026", zone, "USD")[0].map { norm(it.text) } }
        assertEquals("Elyra Budget – Transactions", lines[0])
        assertEquals("December 2026", lines[1])
        assertEquals("Income: $100.00    Expenses: $3.50", lines[2])
        assertEquals("2026-12-01   Salary   Income   $100.00", lines[3])
        assertEquals("2026-12-02   Coffee   Expense   $3.50", lines[4])
    }
}
