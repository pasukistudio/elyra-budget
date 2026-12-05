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

class StatisticsTextsTest {
    @org.junit.Test
    fun textsMatchTheIosApp() {
        org.junit.Assert.assertEquals("Dein Monat in Zahlen", de.pasukistudio.elyrabudget.ui.StatisticsTexts.TEASER_TITLE)
        org.junit.Assert.assertEquals("Statistiken und Monatsberichte", de.pasukistudio.elyrabudget.ui.StatisticsTexts.TEASER_FEATURE)
        org.junit.Assert.assertEquals("Detaillierte Sparprognosen", de.pasukistudio.elyrabudget.ui.StatisticsTexts.FORECAST_FEATURE)
        org.junit.Assert.assertEquals("Monatsbericht als PDF teilen", de.pasukistudio.elyrabudget.ui.StatisticsTexts.REPORT_BUTTON)
    }

    @org.junit.Test
    fun barLengthFollowsTheLargestAmount() {
        org.junit.Assert.assertEquals(1f, de.pasukistudio.elyrabudget.ui.barFraction(50.0, 50.0), 0.0001f)
        org.junit.Assert.assertEquals(0.5f, de.pasukistudio.elyrabudget.ui.barFraction(25.0, 50.0), 0.0001f)
        org.junit.Assert.assertEquals(0f, de.pasukistudio.elyrabudget.ui.barFraction(5.0, 0.0), 0.0001f)
    }
}

class AccountDialogsTest {
    @org.junit.Test
    fun dialogsUseTheWordingOfTheIosApp() {
        org.junit.Assert.assertEquals("Abmelden?", de.pasukistudio.elyrabudget.ui.AccountDialogs.SIGN_OUT_TITLE)
        org.junit.Assert.assertTrue(de.pasukistudio.elyrabudget.ui.AccountDialogs.SIGN_OUT_MESSAGE.startsWith("Deine Daten bleiben auf diesem Gerät."))
        org.junit.Assert.assertEquals("Konto wirklich löschen?", de.pasukistudio.elyrabudget.ui.AccountDialogs.DELETE_TITLE)
        org.junit.Assert.assertEquals("Konto löschen", de.pasukistudio.elyrabudget.ui.AccountDialogs.DELETE_CONFIRM)
        org.junit.Assert.assertTrue(de.pasukistudio.elyrabudget.ui.AccountDialogs.DELETE_MESSAGE.endsWith("auch die Belege. Das lässt sich nicht rückgängig machen."))
        org.junit.Assert.assertEquals("Geteilte Bereiche gehen an ein anderes Mitglied. Die Daten auf diesem Gerät bleiben.", de.pasukistudio.elyrabudget.ui.AccountDialogs.DELETE_FOOTER)
        org.junit.Assert.assertFalse(de.pasukistudio.elyrabudget.ui.AccountDialogs.DELETE_MESSAGE.contains("entfernt"))
    }
}

class ScreenTextsTest {
    private val texts = de.pasukistudio.elyrabudget.ui.ScreenTexts

    @org.junit.Test
    fun wordsMatchTheIosApp() {
        org.junit.Assert.assertEquals("Export nicht möglich", texts.EXPORT_ERROR_TITLE)
        org.junit.Assert.assertEquals("CSV-Import nicht möglich", texts.IMPORT_ERROR_TITLE)
        org.junit.Assert.assertEquals("1.6.2 (Build 2)", texts.versionLine("1.6.2", 2))
        org.junit.Assert.assertEquals("Die Budgetkarte ist bis 70 % des Budgets grün, bis 100 % orange und darüber rot.", texts.budgetStatusFootnote(70, 100))
        org.junit.Assert.assertTrue(texts.ROUND_UP_FOOTNOTE.startsWith("Neue Ausgaben werden auf ganze Beträge aufgerundet, zum Beispiel 4,30 auf 5,00."))
        org.junit.Assert.assertTrue(texts.ROUND_UP_FOOTNOTE.endsWith("auch beim Ausschalten."))
    }

    @org.junit.Test
    fun savingsEditorUsesTheSameShortTitleAndAlwaysShowsItsFootnote() {
        org.junit.Assert.assertEquals("Sparziel", texts.goalEditorTitle(false))
        org.junit.Assert.assertEquals("Rücklage", texts.goalEditorTitle(true))
        org.junit.Assert.assertEquals("Ein Sparziel benötigt einen Zielbetrag.", texts.goalFootnote(false))
        org.junit.Assert.assertEquals("Eine freie Rücklage hat keinen festen Zielbetrag.", texts.goalFootnote(true))
    }

    @org.junit.Test
    fun tealIsTheIosBrandColour() {
        org.junit.Assert.assertEquals("#00C7BE", de.pasukistudio.elyrabudget.ui.Presets.all.toMap()["teal"])
    }
}

class OverviewTextsTest {
    private fun d(v: String) = java.math.BigDecimal(v)

    @org.junit.Test
    fun withoutAMonthlyLimitTheCardShowsWhatWasSpent() {
        val (amount, caption) = de.pasukistudio.elyrabudget.ui.OverviewTexts.headline(d("0"), d("-60.90"), d("60.90"))
        org.junit.Assert.assertEquals(0, d("60.90").compareTo(amount))
        org.junit.Assert.assertEquals("ausgegeben in diesem Monat", caption)
    }

    @org.junit.Test
    fun withALimitTheCardShowsWhatIsAvailable() {
        val (amount, caption) = de.pasukistudio.elyrabudget.ui.OverviewTexts.headline(d("1800"), d("1739.10"), d("60.90"))
        org.junit.Assert.assertEquals(0, d("1739.10").compareTo(amount))
        org.junit.Assert.assertEquals("verfügbar in diesem Monat", caption)
    }

    @org.junit.Test
    fun budgetDetailUsesTheIosWordsAndFourRecentBookings() {
        org.junit.Assert.assertEquals("Ausgaben", de.pasukistudio.elyrabudget.ui.OverviewTexts.BUDGET_EXPENSES)
        org.junit.Assert.assertEquals("Buchungen", de.pasukistudio.elyrabudget.ui.OverviewTexts.BUDGET_BOOKINGS)
        org.junit.Assert.assertEquals("Keine Buchungen in diesem Monat", de.pasukistudio.elyrabudget.ui.OverviewTexts.BUDGET_NO_BOOKINGS)
        org.junit.Assert.assertEquals(4, de.pasukistudio.elyrabudget.ui.OverviewTexts.RECENT_COUNT)
    }
}
