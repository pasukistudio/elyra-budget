package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.InstallmentForm
import de.pasukistudio.elyrabudget.data.InstallmentText
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.ui.dueDateText
import de.pasukistudio.elyrabudget.ui.dueLine
import de.pasukistudio.elyrabudget.ui.firstContributionText
import de.pasukistudio.elyrabudget.ui.goalDeletionText
import de.pasukistudio.elyrabudget.ui.transactionDeletionText
import java.math.BigDecimal
import java.time.LocalDate
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** Die Texte der Editoren auf Englisch und Deutsch, mit Plural und Geschlecht. */
class EditorsEnglishTest {
    @Before fun english() { TestTextSource.language = "en" }
    @After fun german() { TestTextSource.language = "de" }

    @Test
    fun pluralsFollowTheCount() {
        assertEquals("1 installment", InstallmentText.rates(1))
        assertEquals("4 installments", InstallmentText.rates(4))
        TestTextSource.language = "de"
        assertEquals("1 Rate", InstallmentText.rates(1))
        assertEquals("4 Raten", InstallmentText.rates(4))
    }

    @Test
    fun reserveAndGoalHaveTheirOwnTexts() {
        assertEquals("“Trip” and its deposits will be permanently deleted.", goalDeletionText("Trip", false))
        assertEquals("Add the first deposit for this reserve.", firstContributionText(true))
        assertEquals("Add the first deposit for this savings goal.", firstContributionText(false))
    }

    @Test
    fun enumsAreEnglish() {
        assertEquals("Monthly", Frequency.MONTHLY.title)
        assertEquals("Last Day of the Month", Schedule.LAST.title)
        assertEquals("Installment", InstallmentForm.Mode.RATE.title)
    }

    @Test
    fun deletionAndReceiptTextsAreEnglish() {
        assertEquals(
            "The transaction “Rent” will be permanently deleted. The receipt will be deleted as well.",
            transactionDeletionText("Rent", hasReceipt = true, hasLinkedContribution = false),
        )
    }

    @Test
    fun datesFollowTheLanguage() {
        val today = LocalDate.of(2026, 12, 9)
        assertEquals("Dec 24", dueDateText(LocalDate.of(2026, 12, 24), today))
        assertEquals("Jan 3, 2027", dueDateText(LocalDate.of(2027, 1, 3), today))
        assertEquals("Dec 1 · overdue", dueLine(LocalDate.of(2026, 12, 1), today).first)
        TestTextSource.language = "de"
        assertEquals("24. Dez.", dueDateText(LocalDate.of(2026, 12, 24), today))
    }

    @Test
    fun installmentFormProblemsAreEnglish() {
        val form = InstallmentForm(total = BigDecimal("100"), rateInput = BigDecimal("150"))
        assertEquals("The installment is higher than the total amount.", form.problem)
        assertTrue(InstallmentForm(unreadable = true).problem!!.startsWith("Please enter amounts"))
    }
}
