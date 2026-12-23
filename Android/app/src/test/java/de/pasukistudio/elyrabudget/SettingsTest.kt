package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Budget
import de.pasukistudio.elyrabudget.notify.NotificationPermission
import de.pasukistudio.elyrabudget.ui.AccountPageState
import de.pasukistudio.elyrabudget.ui.WhatsNew
import de.pasukistudio.elyrabudget.ui.lastSyncText
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal

class SettingsTest {
    private fun budget(id: String, limit: Int, archived: Boolean = false) =
        Budget(id, "area", "Essen", "cart.fill", "#FF9500", BigDecimal(limit), includesFixedCosts = true, sortOrder = 0, isArchived = archived)

    @Test
    fun whatsNewComesOnceAndOnlyAfterTheIntroduction() {
        assertTrue(WhatsNew.shouldShow("1.6.2", isSetUp = true))
        assertTrue(WhatsNew.shouldShow("", isSetUp = true))
        assertFalse(WhatsNew.shouldShow(WhatsNew.VERSION, isSetUp = true))
        assertFalse(WhatsNew.shouldShow("", isSetUp = false))
    }

    @Test
    fun theAccountPageTellsSignedOutFromNeverSignedIn() {
        assertEquals(AccountPageState.SYNCING, AccountPageState.of(signedIn = true, signedInBefore = true))
        assertEquals(AccountPageState.SIGNED_OUT_AGAIN, AccountPageState.of(signedIn = false, signedInBefore = true))
        assertEquals(AccountPageState.SIGNED_OUT, AccountPageState.of(signedIn = false, signedInBefore = false))
    }

    @Test
    fun theLastSyncIsRelative() {
        assertEquals("Gerade eben", lastSyncText(1_000, 30_000) { _, _ -> "vorhin" })
        assertEquals("vorhin", lastSyncText(1_000, 90_000) { _, _ -> "vorhin" })
    }

    @Test
    fun onlyASavedBudgetWithALimitAsksForNotifications() {
        val old = budget("a", 100)
        assertEquals(BigDecimal.ZERO, NotificationPermission.savedLimit(listOf(old), listOf(old)))
        assertEquals(BigDecimal.ZERO, NotificationPermission.savedLimit(listOf(old), emptyList()))
        assertEquals(BigDecimal.ZERO, NotificationPermission.savedLimit(listOf(old), listOf(budget("a", 100, archived = true))))
        assertEquals(BigDecimal(200), NotificationPermission.savedLimit(listOf(old), listOf(old, budget("b", 200))))

        val limit = BigDecimal(200)
        assertTrue(NotificationPermission.asksAfterSavingBudget(true, limit, NotificationPermission.NOT_ASKED))
        assertFalse(NotificationPermission.asksAfterSavingBudget(false, limit, NotificationPermission.NOT_ASKED))
        assertFalse(NotificationPermission.asksAfterSavingBudget(true, BigDecimal.ZERO, NotificationPermission.NOT_ASKED))
        assertFalse(NotificationPermission.asksAfterSavingBudget(true, limit, NotificationPermission.DENIED))
        assertFalse(NotificationPermission.asksAfterSavingBudget(true, limit, NotificationPermission.ALLOWED))
    }
}
