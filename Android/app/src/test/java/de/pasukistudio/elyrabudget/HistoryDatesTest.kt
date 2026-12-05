package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.ui.historyDates
import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.LocalDate

class HistoryDatesTest {
    @Test
    fun newestFirstWithoutDuplicates() {
        val booked = listOf(LocalDate.of(2026, 10, 1), LocalDate.of(2026, 11, 1))
        val scheduled = listOf(LocalDate.of(2026, 11, 1), LocalDate.of(2026, 12, 1))
        assertEquals(
            listOf(LocalDate.of(2026, 12, 1), LocalDate.of(2026, 11, 1), LocalDate.of(2026, 10, 1)),
            historyDates(booked, scheduled),
        )
    }

    @Test
    fun emptyInputGivesEmptyList() {
        assertEquals(emptyList<LocalDate>(), historyDates(emptyList(), emptyList()))
    }
}
