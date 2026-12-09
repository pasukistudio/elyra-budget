package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.pro.ProOffer
import de.pasukistudio.elyrabudget.pro.ProPlan
import de.pasukistudio.elyrabudget.sync.AccountTakeover
import de.pasukistudio.elyrabudget.ui.AccountDialogs
import de.pasukistudio.elyrabudget.ui.takeoverSummary
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Konto, Teilen und Pro in beiden Sprachen: Plurale und Texte aus den Ressourcen. */
class AccountEnglishTest {
    @After fun back() { TestTextSource.language = "de" }

    private fun result(copied: Int, kept: Int, skipped: Int, rows: Int, transactions: Int, receipts: Int, missing: Int) =
        AccountTakeover.Result(areasCopied = copied, areasKept = kept, areasSkipped = skipped, budgets = rows - transactions, transactions = transactions, receiptsCopied = receipts, receiptsMissing = missing)

    @Test fun takeoverSummaryGerman() {
        val text = takeoverSummary(result(1, 1, 0, 12, 10, 0, 0))
        assertEquals("2 Bereiche mit 10 Buchungen und 2 weiteren Einträgen gehen jetzt ins neue Konto.", text)
        val one = takeoverSummary(result(1, 0, 1, 2, 1, 1, 2))
        assertTrue(one.startsWith("1 Bereich mit 1 Buchung und 1 weiteren Eintrag gehen"))
        assertTrue(one.contains("\n1 Bereich gehört dem neuen Konto schon"))
        assertTrue(one.contains("\n1 Beleg ging mit."))
        assertTrue(one.contains("\n2 Belege fehlten auf dem Gerät"))
    }

    @Test fun takeoverSummaryEnglish() {
        TestTextSource.language = "en"
        assertEquals("2 areas with 10 transactions and 2 other entries now go to the new account.", takeoverSummary(result(1, 1, 0, 12, 10, 0, 0)))
        val one = takeoverSummary(result(1, 0, 1, 2, 1, 1, 2))
        assertTrue(one.startsWith("1 area with 1 transaction and 1 other entry now go"))
        assertTrue(one.contains("\n1 area already belongs to the new account and wasn’t copied."))
        assertTrue(one.contains("\n1 receipt came along."))
        assertTrue(one.contains("\n2 receipts were missing on the device"))
    }

    @Test fun plansAndOfferMessagesEnglish() {
        assertEquals("Monatlich", ProPlan.MONTHLY.title)
        TestTextSource.language = "en"
        assertEquals("Monthly", ProPlan.MONTHLY.title)
        assertEquals("Lifetime", ProPlan.LIFETIME.title)
        assertEquals("Pro is unlocked.", ProOffer.restoreMessage(hasPro = true, failure = null))
        assertEquals("Your purchases couldn’t be restored. Oops", ProOffer.restoreMessage(hasPro = false, failure = "Oops"))
        assertTrue(ProOffer.UNAVAILABLE_MESSAGE.startsWith("The Pro offer isn’t available"))
    }

    @Test fun accountDialogsEnglish() {
        TestTextSource.language = "en"
        assertEquals("Sign out?", AccountDialogs.SIGN_OUT_TITLE)
        assertEquals("Delete Account", AccountDialogs.DELETE_CONFIRM)
    }

    @Test fun pluralsInBothLanguages() {
        assertEquals("1 Tag kostenlos testen", Texts.n(R.plurals.pro_trial_button, 1))
        assertEquals("7 Tage kostenlos testen", Texts.n(R.plurals.pro_trial_button, 7))
        TestTextSource.language = "en"
        assertEquals("Try Free for 1 Day", Texts.n(R.plurals.pro_trial_button, 1))
        assertEquals("Try Free for 7 Days", Texts.n(R.plurals.pro_trial_button, 7))
        assertEquals("“Home” is missing 1 entry that is still in the account. Syncing this area is waiting for you.", Texts.n(R.plurals.sharing_held_missing, 1, "Home"))
        assertEquals("Delete 3 entries?", Texts.n(R.plurals.sharing_held_delete_title, 3))
    }
}
