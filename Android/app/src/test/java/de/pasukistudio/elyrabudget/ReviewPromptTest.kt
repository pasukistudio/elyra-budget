package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.review.ReviewPrompt
import org.junit.Assert.assertEquals
import org.junit.Test

class ReviewPromptTest {
    private val day = 86_400_000L
    private val now = 1_000 * day

    @Test
    fun asksOnlyAfterEnoughUse() {
        assertEquals(true, ReviewPrompt.shouldAsk(5, 8, now - 5 * day, 0, now))
        assertEquals(false, ReviewPrompt.shouldAsk(4, 8, now - 5 * day, 0, now))
        assertEquals(false, ReviewPrompt.shouldAsk(5, 7, now - 5 * day, 0, now))
        assertEquals(false, ReviewPrompt.shouldAsk(5, 8, now - 4 * day, 0, now))
        assertEquals(false, ReviewPrompt.shouldAsk(5, 8, 0, 0, now))
    }

    @Test
    fun waitsBetweenRequests() {
        assertEquals(false, ReviewPrompt.shouldAsk(9, 20, now - 200 * day, now - 119 * day, now))
        assertEquals(true, ReviewPrompt.shouldAsk(9, 20, now - 200 * day, now - 120 * day, now))
    }
}
