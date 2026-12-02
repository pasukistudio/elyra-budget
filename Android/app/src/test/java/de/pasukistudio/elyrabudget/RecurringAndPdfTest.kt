package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.RecurringDetector
import de.pasukistudio.elyrabudget.data.TransactionPdf
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.Tx
import de.pasukistudio.elyrabudget.ui.nextOccurrence
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId

class RecurringAndPdfTest {
    private val zone = ZoneId.of("Europe/Berlin")

    private fun tx(title: String, amount: String, date: LocalDate, type: TransactionType = TransactionType.EXPENSE) = Tx(
        id = "$title-$date", householdId = "h", budgetId = "b", title = title, amount = BigDecimal(amount),
        bookedAt = date.atTime(12, 0).atZone(zone).toInstant(), note = "", type = type,
        fixedCostId = null, fixedCostOccurrence = null, fixedCostAutomatic = null, goalCovered = null, receiptPath = null,
    )

    @Test
    fun detectsMonthlyExpenses() {
        val list = listOf(
            tx("Netflix", "12.99", LocalDate.of(2026, 9, 3)),
            tx("netflix ", "12.99", LocalDate.of(2026, 10, 3)),
            tx("Netflix", "13.50", LocalDate.of(2026, 11, 4)),
            tx("Zufall", "10", LocalDate.of(2026, 9, 3)),
            tx("Zufall", "10", LocalDate.of(2026, 9, 10)),
            tx("Strom", "50", LocalDate.of(2026, 9, 1)),
            tx("Strom", "90", LocalDate.of(2026, 10, 1)),
            tx("Gehalt", "2000", LocalDate.of(2026, 10, 1), TransactionType.INCOME),
            tx("Gehalt", "2000", LocalDate.of(2026, 11, 1), TransactionType.INCOME),
        )
        val found = RecurringDetector.detect(list)
        assertEquals(listOf("Netflix"), found.map { it.title })
        assertEquals(3, found.single().occurrences)
        assertEquals(LocalDate.of(2026, 11, 4), found.single().lastDate)
        assertEquals(BigDecimal("13.16"), found.single().amount)
    }

    @Test
    fun nextOccurrenceNeverLiesInThePast() {
        assertEquals(LocalDate.of(2026, 12, 3), nextOccurrence(LocalDate.of(2026, 11, 3), LocalDate.of(2026, 12, 2)))
        assertEquals(LocalDate.of(2026, 12, 31), nextOccurrence(LocalDate.of(2026, 1, 31), LocalDate.of(2026, 12, 2)))
        assertEquals(LocalDate.of(2026, 12, 4), nextOccurrence(LocalDate.of(2026, 4, 4), LocalDate.of(2026, 12, 2)))
    }

    @Test
    fun pdfLayoutHasHeaderTotalsAndPaging() {
        val list = listOf(
            tx("Kaffee", "3.5", LocalDate.of(2026, 12, 2)),
            tx("Gehalt", "100", LocalDate.of(2026, 12, 1), TransactionType.INCOME),
            tx("Rückgabe", "5", LocalDate.of(2026, 12, 3), TransactionType.REFUND),
        )
        val pages = TransactionPdf.layout(list, "Dezember 2026", zone)
        assertEquals(1, pages.size)
        val lines = pages[0]
        assertEquals("Elyra Budget – Buchungen", lines[0].text)
        assertEquals(20f, lines[0].size)
        assertEquals("Dezember 2026", lines[1].text)
        assertEquals("Einnahmen: 100,00 EUR    Ausgaben: 3,50 EUR", lines[2].text)
        assertEquals("01.12.2026   Gehalt   Einnahme   100,00 EUR", lines[3].text)
        assertEquals(6, lines.size)

        val many = (1..120).map { tx("B$it", "1", LocalDate.of(2026, 12, 1)) }
        val paged = TransactionPdf.layout(many, "Dezember 2026", zone)
        assertTrue(paged.size >= 3)
        assertEquals(123, paged.sumOf { it.size })
        for (page in paged) for (line in page) assertTrue(line.y <= TransactionPdf.HEIGHT - 42f + 20f)
    }
}
