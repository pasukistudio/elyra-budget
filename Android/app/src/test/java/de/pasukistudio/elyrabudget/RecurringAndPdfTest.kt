package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.FixedCost
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Recurrence
import de.pasukistudio.elyrabudget.data.RecurringCandidate
import de.pasukistudio.elyrabudget.data.RecurringDetector
import de.pasukistudio.elyrabudget.data.Schedule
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

    private fun candidate(date: LocalDate) = RecurringCandidate(
        title = " Miete ", amount = BigDecimal("500.00"), lastDate = date,
        lastBookedAt = date.atTime(12, 0).atZone(zone).toInstant(), budgetId = "b", householdId = "h", occurrences = 3,
    )

    @Test
    fun detectorIgnoresFixedCostAndSavingsBookings() {
        val base = listOf(
            tx("Miete", "500", LocalDate.of(2026, 9, 1)), tx("Miete", "500", LocalDate.of(2026, 10, 1)),
        )
        assertEquals(1, RecurringDetector.detect(base).size)
        assertTrue(RecurringDetector.detect(base.map { it.copy(fixedCostId = "f") }).isEmpty())
        assertTrue(RecurringDetector.detect(base.map { it.copy(savingsGoalId = "g") }).isEmpty())
    }

    @Test
    fun detectorSkipsExistingFixedCostTitles() {
        val list = listOf(tx("Netflix", "12", LocalDate.of(2026, 9, 3)), tx("Netflix", "12", LocalDate.of(2026, 10, 3)))
        assertTrue(RecurringDetector.detect(list, listOf(cost("  netflix "))).isEmpty())
        assertEquals(1, RecurringDetector.detect(list, listOf(cost("Strom", "40"))).size)
    }

    private fun cost(title: String, amount: String = "12", day: Int = 3) = FixedCost(
        id = title, householdId = "h", budgetId = "b", title = title, amount = BigDecimal(amount),
        frequency = Frequency.MONTHLY, schedule = Schedule.FIXED_DAY, anchorDate = LocalDate.of(2026, 11, day),
        effectiveDate = null, dayOfMonth = day, automatic = false, isPaused = false, pauseUntil = null, note = "", skipped = "",
    )

    @Test
    fun detectorSkipsRenamedFixedCosts() {
        val list = listOf(tx("Netflix", "12", LocalDate.of(2026, 9, 3)), tx("Netflix", "12", LocalDate.of(2026, 10, 3)))
        val renamed = cost("Streaming", "12.00")
        assertTrue(RecurringDetector.detect(list, listOf(renamed)).isEmpty())
        // Um den Monatswechsel: fällig am 1., gebucht am 30. davor.
        val turn = listOf(tx("Netflix", "12", LocalDate.of(2026, 8, 30)), tx("Netflix", "12", LocalDate.of(2026, 9, 29)))
        assertTrue(RecurringDetector.detect(turn, listOf(cost("Streaming", day = 1))).isEmpty())
        // Anderer Betrag, Budget, Bereich, Rhythmus oder Termin: bleibt ein Vorschlag.
        for (other in listOf(
            renamed.copy(amount = BigDecimal("13")), renamed.copy(budgetId = "x"), renamed.copy(householdId = "x"),
            renamed.copy(frequency = Frequency.YEARLY), renamed.copy(dayOfMonth = 20),
        )) assertEquals(1, RecurringDetector.detect(list, listOf(other)).size)
    }

    @Test
    fun oneFixedCostCoversOnePatternAndOnlyWhenItsNameIsUnused() {
        val twins = listOf(
            tx("Netflix", "12", LocalDate.of(2026, 9, 3)), tx("Netflix", "12", LocalDate.of(2026, 10, 3)),
            tx("Spotify", "12", LocalDate.of(2026, 9, 3)), tx("Spotify", "12", LocalDate.of(2026, 10, 3)),
        )
        assertEquals(listOf("Spotify"), RecurringDetector.detect(twins, listOf(cost("Streaming"))).map { it.title })
        val booked = twins + tx("Streaming", "12", LocalDate.of(2026, 10, 3))
        assertEquals(2, RecurringDetector.detect(booked, listOf(cost("Streaming"))).size)
    }

    @Test
    fun detectorRoundsAmountToCents() {
        val list = listOf(
            tx("Test", "10.00", LocalDate.of(2026, 9, 3)), tx("Test", "10.00", LocalDate.of(2026, 10, 3)),
            tx("Test", "10.01", LocalDate.of(2026, 11, 3)),
        )
        assertEquals(BigDecimal("10.00"), RecurringDetector.detect(list).single().amount)
    }

    @Test
    fun suggestionBecomesManualFixedCostOnSameDay() {
        val draft = RecurringDetector.makeFixedCost(candidate(LocalDate.of(2026, 11, 15)))
        assertEquals("Miete", draft.title)
        assertEquals(LocalDate.of(2026, 12, 15), draft.anchor)
        assertEquals(15, draft.dayOfMonth)
        assertEquals(false, draft.automatic)
        assertEquals(true, draft.reminder)
        assertEquals(Frequency.MONTHLY, draft.frequency)
        assertEquals(Schedule.FIXED_DAY, draft.schedule)
    }

    @Test
    fun suggestionAtMonthEndKeepsLastDay() {
        val draft = RecurringDetector.makeFixedCost(candidate(LocalDate.of(2026, 1, 31)))
        assertEquals(LocalDate.of(2026, 2, 28), draft.anchor)
        assertEquals(31, draft.dayOfMonth)
        assertEquals(LocalDate.of(2026, 3, 31), Recurrence.next(draft.anchor, draft.frequency, draft.schedule, draft.dayOfMonth))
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
        assertEquals("Einnahmen: 100,00\u00a0€    Ausgaben: 3,50\u00a0€", lines[2].text)
        assertEquals("01.12.2026   Gehalt   Einnahme   100,00\u00a0€", lines[3].text)
        assertEquals(6, lines.size)

        val large = TransactionPdf.layout(listOf(tx("Auto", "1234.5", LocalDate.of(2026, 12, 2))), "Dezember 2026", zone)[0]
        assertEquals("02.12.2026   Auto   Ausgabe   1.234,50\u00a0€", large[3].text)

        val many = (1..120).map { tx("B$it", "1", LocalDate.of(2026, 12, 1)) }
        val paged = TransactionPdf.layout(many, "Dezember 2026", zone)
        assertTrue(paged.size >= 3)
        assertEquals(123, paged.sumOf { it.size })
        for (page in paged) for (line in page) assertTrue(line.y <= TransactionPdf.HEIGHT - 42f + 20f)
    }

    @Test
    fun longTitlesLeaveRoomForTypeAndAmount() {
        // Jedes Zeichen 5 Punkte breit: In die 515 Punkte zwischen den Rändern passen 103.
        val measure = { text: String -> text.length * 5f }
        fun line(title: String) = TransactionPdf.layout(
            listOf(tx(title, "1234.5", LocalDate.of(2026, 12, 2))), "Dezember 2026", zone, measure = measure,
        )[0][3].text

        val end = "…   Ausgabe   1.234,50\u00a0€"
        val long = line("Sehr langer Titel ".repeat(20))
        assertTrue(long, long.startsWith("02.12.2026   Sehr langer Titel"))
        assertTrue(long, long.endsWith(end))
        assertTrue(long, measure(long) <= 515f && measure(long) > 490f)
        // Ein Emoji wird nicht in der Mitte geteilt.
        for (lead in listOf("", "x")) {
            val emoji = line(lead + "\uD83D\uDE00".repeat(100))
            assertTrue(emoji, emoji.endsWith("\uD83D\uDE00$end"))
        }
        // Was passt, bleibt ganz.
        assertEquals("02.12.2026   Auto   Ausgabe   1.234,50\u00a0€", line("Auto"))
    }
}
