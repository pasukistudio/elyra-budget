package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.notify.Channel
import de.pasukistudio.elyrabudget.notify.NotificationPermission
import de.pasukistudio.elyrabudget.notify.NotificationPlanner
import de.pasukistudio.elyrabudget.notify.NotifyConfig
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.LocalDateTime

/** Mitteilungen, Listen und Kanäle in beiden Sprachen. */
class SystemTextsTest {
    @After fun reset() { TestTextSource.language = "de" }

    @Test fun germanTexts() {
        assertEquals("A, B und C", NotificationPlanner.listed(listOf("A", "B", "C")))
        assertEquals("A und B", NotificationPlanner.listed(listOf("A", "B")))
        assertEquals("1 Buchung", NotificationPlanner.bookingCount(1))
        assertEquals("3 Buchungen", NotificationPlanner.bookingCount(3))
        assertEquals("Aus", NotifyConfig(budget = false, goalCompletion = false, bookingFailure = false, overdueFixedCost = false).summary)
        assertEquals("Automatische Buchungen", Channel.BOOKINGS.title)
    }

    @Test fun englishTexts() {
        TestTextSource.language = "en"
        assertEquals("A, B, and C", NotificationPlanner.listed(listOf("A", "B", "C")))
        assertEquals("A and B", NotificationPlanner.listed(listOf("A", "B")))
        assertEquals("1 transaction", NotificationPlanner.bookingCount(1))
        assertEquals("3 transactions", NotificationPlanner.bookingCount(3))
        assertEquals("Off", NotifyConfig(budget = false, goalCompletion = false, bookingFailure = false, overdueFixedCost = false).summary)
        assertEquals("Automatic Transactions", Channel.BOOKINGS.title)
        assertEquals(
            "Notifications are turned off for Elyra Budget in system settings. The switches here only take effect once you allow them there.",
            NotificationPermission.DENIED.hint,
        )
    }

    @Test fun plannedNotificationsFollowTheLanguage() {
        val now = LocalDateTime.of(2026, 12, 9, 12, 0)
        val reminder = NotificationPlanner.plan(de.pasukistudio.elyrabudget.data.Snapshot(), NotifyConfig(), false, now).first()
        assertEquals("Neuer Monat, neues Budget", reminder.title)
        TestTextSource.language = "en"
        val english = NotificationPlanner.plan(de.pasukistudio.elyrabudget.data.Snapshot(), NotifyConfig(), false, now).first()
        assertEquals("New Month, New Budget", english.title)
        assertEquals("Don’t forget to set your budget for this month.", english.body)
    }
}
