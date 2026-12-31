package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.DayBudget
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.Tx
import de.pasukistudio.elyrabudget.ui.CalendarGrid
import de.pasukistudio.elyrabudget.ui.TransactionDayGroup
import de.pasukistudio.elyrabudget.ui.TransactionListFilter
import de.pasukistudio.elyrabudget.ui.TransactionTexts
import de.pasukistudio.elyrabudget.ui.setCurrency
import java.math.BigDecimal
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** Liste und Kalender der Buchungen: Filter, Suche, Tagesgruppen und Texte wie in iOS. */
class TransactionListTest {
    @Before fun euro() = setCurrency("EUR")
    @After fun back() { TestTextSource.language = "de" }

    private val december = YearMonth.of(2026, 12)
    private val today = LocalDate.of(2026, 12, 22)

    private fun tx(
        id: String, date: LocalDate, amount: String = "10", type: TransactionType = TransactionType.EXPENSE, budget: String? = null,
        title: String = id, note: String = "", hour: Int = 12, original: String? = null,
    ) = Tx(
        id, "h", budget, title, BigDecimal(amount), date.atTime(hour, 0).atZone(ZoneId.systemDefault()).toInstant(), note, type,
        null, null, null, null, null, roundUpOriginal = original?.let(::BigDecimal),
    )

    private fun names(id: String?) = mapOf("b1" to "Essen gehen")[id]
    private fun ids(filter: TransactionListFilter, vararg all: Tx) = filter.apply(all.toList(), ::names).map { it.id }

    @Test
    fun monthAndDayCountOnlyWithoutSearch() {
        val a = tx("a", LocalDate.of(2026, 12, 3), title = "Café Müller")
        val b = tx("b", LocalDate.of(2026, 12, 4))
        val c = tx("c", LocalDate.of(2025, 5, 3), title = "cafe")
        assertEquals(listOf("a", "b"), ids(TransactionListFilter(december), a, b, c))
        assertEquals(listOf("b"), ids(TransactionListFilter(december, day = b.date), a, b, c))
        assertEquals(listOf("a", "c"), ids(TransactionListFilter(december, day = b.date, searchText = "CAFE"), a, b, c))
        assertEquals(listOf("a"), ids(TransactionListFilter(december, searchText = "cafemuller"), a, b, c))
        assertFalse(TransactionListFilter(december, searchText = "  ").isSearching)
    }

    @Test
    fun searchLooksAtNoteBudgetAndType() {
        val a = tx("a", today, note = "mit Anna")
        val b = tx("b", today, budget = "b1")
        val c = tx("c", today, type = TransactionType.REFUND)
        assertEquals(listOf("a"), ids(TransactionListFilter(december, searchText = "anna"), a, b, c))
        assertEquals(listOf("b"), ids(TransactionListFilter(december, searchText = "essengehen"), a, b, c))
        assertEquals(listOf("c"), ids(TransactionListFilter(december, searchText = "ruckerst"), a, b, c))
    }

    @Test
    fun budgetAndTypeFilter() {
        val a = tx("a", today, budget = "b1")
        val b = tx("b", today, type = TransactionType.INCOME)
        assertEquals(listOf("a"), ids(TransactionListFilter(december, budget = "b1"), a, b))
        assertEquals(listOf("b"), ids(TransactionListFilter(december, budget = TransactionListFilter.WITHOUT_BUDGET), a, b))
        assertEquals(listOf("b"), ids(TransactionListFilter(december, type = TransactionType.INCOME), a, b))
    }

    @Test
    fun groupsAreNewestFirstWithTotal() {
        val groups = TransactionDayGroup.of(
            listOf(tx("a", today.minusDays(1), "5"), tx("b", today, "20", hour = 8), tx("c", today, "50", TransactionType.INCOME, hour = 18)),
        )
        assertEquals(listOf(today, today.minusDays(1)), groups.map { it.date })
        assertEquals(listOf("c", "b"), groups[0].transactions.map { it.id })
        assertEquals(BigDecimal("30"), groups[0].total)
        assertEquals(BigDecimal("-5"), groups[1].total)
    }

    @Test
    fun textsInBothLanguages() {
        assertEquals("Heute", TransactionTexts.dayTitle(today, today))
        assertEquals("Gestern", TransactionTexts.dayTitle(today.minusDays(1), today))
        assertEquals("Do. 3. Dezember", TransactionTexts.dayTitle(LocalDate.of(2026, 12, 3), today))
        assertEquals("Mi. 3. Dezember 2025", TransactionTexts.dayTitle(LocalDate.of(2025, 12, 3), today))
        assertTrue(TransactionTexts.signed(BigDecimal("8.6")).startsWith("+8,60"))
        assertTrue(TransactionTexts.signed(BigDecimal("-8.6")).startsWith("-8,60"))
        assertTrue(TransactionTexts.signed(BigDecimal.ZERO).startsWith("0,00"))
        val rounded = tx("a", LocalDate.of(2026, 3, 7), "13", budget = "b1", original = "12.30")
        assertEquals("Essen gehen · 7. März", TransactionTexts.subtitle(rounded, "Essen gehen", today).lines()[0])
        assertEquals(2, TransactionTexts.subtitle(rounded, "Essen gehen", today).lines().size)
        assertEquals("Ausgabe · 7. März 2025", TransactionTexts.subtitle(tx("b", LocalDate.of(2025, 3, 7)), null, today))
        TestTextSource.language = "en"
        assertEquals("Thu, December 3", TransactionTexts.dayTitle(LocalDate.of(2026, 12, 3), today))
        assertEquals("Wed, December 3, 2025", TransactionTexts.dayTitle(LocalDate.of(2025, 12, 3), today))
    }

    @Test
    fun calendarStartsWithTheWeekOfTheDevice() {
        // Der 1. Dezember 2026 ist ein Dienstag.
        assertEquals(1, CalendarGrid.blanks(december, DayOfWeek.MONDAY))
        assertEquals(2, CalendarGrid.blanks(december, DayOfWeek.SUNDAY))
        assertEquals(0, CalendarGrid.blanks(december, DayOfWeek.TUESDAY))
        assertEquals(DayOfWeek.SATURDAY, CalendarGrid.weekdays(DayOfWeek.SUNDAY).last())
        assertEquals("1.235", CalendarGrid.number(BigDecimal("1234.60")))
    }

    @Test
    fun calendarSummaryNamesWhatHappened() {
        val day = DayBudget.Day(spent = BigDecimal("12"), income = BigDecimal("5"), bookingCount = 2)
        assertEquals("", CalendarGrid.summary(DayBudget.Day(), true) { "$it €" })
        assertEquals("12 € ausgegeben, 5 € eingenommen, Über dem Tagesbudget", CalendarGrid.summary(day, true) { "$it €" })
        assertEquals("12 € ausgegeben", CalendarGrid.summary(day.copy(income = BigDecimal.ZERO), false) { "$it €" })
    }
}
