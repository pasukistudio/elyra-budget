package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.ui.firstContributionText
import de.pasukistudio.elyrabudget.ui.goalDeletionText
import de.pasukistudio.elyrabudget.ui.greetingPeriod
import de.pasukistudio.elyrabudget.ui.importSummary
import org.junit.Assert.assertEquals
import org.junit.Test

class WordingTest {
    @Test
    fun greetingFollowsTheTimeOfDay() {
        assertEquals("Guten Morgen", greetingPeriod(5))
        assertEquals("Guten Mittag", greetingPeriod(11))
        assertEquals("Guten Nachmittag", greetingPeriod(14))
        assertEquals("Guten Abend", greetingPeriod(18))
        assertEquals("Hallo", greetingPeriod(23))
        assertEquals("Hallo", greetingPeriod(3))
    }

    @Test
    fun importSummaryUsesSingularForOne() {
        assertEquals("1 Buchung wird importiert. Bestehende Buchungen bleiben unverändert.", importSummary(1))
        assertEquals("3 Buchungen werden importiert. Bestehende Buchungen bleiben unverändert.", importSummary(3))
    }

    @Test
    fun reserveAndGoalGetTheirOwnGender() {
        assertEquals("„Urlaub“ und seine Einzahlungen werden dauerhaft gelöscht.", goalDeletionText("Urlaub", false))
        assertEquals("„Notgroschen“ und ihre Einzahlungen werden dauerhaft gelöscht.", goalDeletionText("Notgroschen", true))
        assertEquals("Füge die erste Einzahlung für diese Rücklage hinzu.", firstContributionText(true))
        assertEquals("Füge die erste Einzahlung für dieses Sparziel hinzu.", firstContributionText(false))
    }
}

class ReceiptTextsTest {
    @org.junit.Test
    fun receiptButtonShowsProLockOnlyWithoutPro() {
        val t = de.pasukistudio.elyrabudget.ui.ReceiptTexts
        org.junit.Assert.assertEquals("Foto oder PDF hinzufügen", t.buttonTitle(hasReceipt = false, pro = true))
        org.junit.Assert.assertEquals("Foto oder PDF hinzufügen · PRO", t.buttonTitle(hasReceipt = false, pro = false))
        org.junit.Assert.assertEquals("Entfernen", t.buttonTitle(hasReceipt = true, pro = false))
        org.junit.Assert.assertEquals("Belege an Buchungen", t.PRO_FEATURE)
    }
}

class AccountDialogsTest {
    @org.junit.Test
    fun dialogsUseTheWordingOfTheIosApp() {
        org.junit.Assert.assertEquals("Abmelden?", de.pasukistudio.elyrabudget.ui.AccountDialogs.SIGN_OUT_TITLE)
        org.junit.Assert.assertTrue(de.pasukistudio.elyrabudget.ui.AccountDialogs.SIGN_OUT_MESSAGE.startsWith("Deine Daten bleiben auf diesem Gerät."))
        org.junit.Assert.assertEquals("Konto wirklich löschen?", de.pasukistudio.elyrabudget.ui.AccountDialogs.DELETE_TITLE)
        org.junit.Assert.assertEquals("Konto löschen", de.pasukistudio.elyrabudget.ui.AccountDialogs.DELETE_CONFIRM)
        org.junit.Assert.assertTrue(de.pasukistudio.elyrabudget.ui.AccountDialogs.DELETE_MESSAGE.contains("auch die Belege. Das lässt sich nicht rückgängig machen."))
    }
}
