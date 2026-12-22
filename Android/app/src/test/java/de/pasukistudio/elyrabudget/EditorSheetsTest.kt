package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Budget
import de.pasukistudio.elyrabudget.data.BudgetChoice
import de.pasukistudio.elyrabudget.data.ReceiptName
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.ui.BookingUndo
import de.pasukistudio.elyrabudget.ui.bigAmountSize
import de.pasukistudio.elyrabudget.ui.canSaveGoal
import de.pasukistudio.elyrabudget.ui.isAmountInput
import de.pasukistudio.elyrabudget.ui.missingInput
import de.pasukistudio.elyrabudget.ui.monthName
import java.math.BigDecimal
import java.time.LocalDate
import java.time.YearMonth
import java.util.UUID
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Die Editoren-Blätter und die Rückgängig-Leiste, soweit sie ohne Oberfläche zu prüfen sind. */
@OptIn(ExperimentalCoroutinesApi::class)
class EditorSheetsTest {
    @After
    fun german() { TestTextSource.language = "de" }

    private fun budget(id: String, area: String, name: String, archived: Boolean = false) =
        Budget(id, area, name, "cart.fill", "#FF9500", BigDecimal.ZERO, true, 0, archived)

    private val food = budget("a1", "a", "Essen")
    private val others = listOf(food, budget("a2", "a", "Auto"), budget("b1", "b", "essen"), budget("b2", "b", "Auto", archived = true))

    // Vorgeschlagenes Budget

    @Test
    fun incomeTakesTheProposalBackAndAnExpenseRestoresIt() {
        val start = BudgetChoice.proposing("a", food)
        assertEquals("a1", start.budgetId)
        assertNull("der Vorschlag zählt nicht als Änderung", start.chosen)
        val income = start.typed(TransactionType.INCOME)
        assertNull(income.budgetId)
        assertEquals("a1", income.typed(TransactionType.EXPENSE).budgetId)
        assertEquals("selbst gewählt bleibt", "a2", income.pick("a2").typed(TransactionType.REFUND).budgetId)
    }

    @Test
    fun aBudgetChosenByHandStaysWithAnIncome() {
        val choice = BudgetChoice.proposing("a", food).pick("a2")
        assertEquals("a2", choice.chosen)
        assertEquals("a2", choice.typed(TransactionType.INCOME).budgetId)
        assertEquals("abgewählt ist auch eine Wahl", "-", choice.pick(null).chosen)
    }

    @Test
    fun anotherAreaTakesTheActiveBudgetOfTheSameName() {
        assertEquals("b1", BudgetChoice.proposing("a", food).moved("b", others).budgetId)
        assertNull("ein archiviertes nicht", BudgetChoice("a", "a2").moved("b", others).budgetId)
        assertNull(BudgetChoice("a").moved("b", others).budgetId)
        // Der Vorschlag gehört zum alten Bereich und kommt im neuen nicht wieder.
        val moved = BudgetChoice.proposing("a", food).typed(TransactionType.INCOME).moved("b", others)
        assertNull(moved.typed(TransactionType.EXPENSE).budgetId)
    }

    // Beträge

    @Test
    fun amountsHaveTwelveDigitsAndTwoDecimalsAtMost() {
        assertTrue(isAmountInput("999999999999,99"))
        assertFalse(isAmountInput("1000000000000"))
        assertFalse(isAmountInput("1,234"))
        assertFalse(isAmountInput("-1"))
    }

    @Test
    fun longAmountsGetSmaller() {
        assertEquals(34, bigAmountSize(""))
        assertEquals(34, bigAmountSize("123,45"))
        assertEquals(29, bigAmountSize("1234,56"))
        assertEquals(22, bigAmountSize("999999999999,99"))
    }

    @Test
    fun automaticSavingNeedsAnAmount() {
        val target = BigDecimal("100")
        assertFalse(canSaveGoal("Urlaub", false, target, true, BigDecimal.ZERO))
        assertFalse(canSaveGoal("Urlaub", false, target, true, null))
        assertTrue(canSaveGoal("Urlaub", false, target, true, BigDecimal.ONE))
        assertTrue(canSaveGoal("Urlaub", false, target, false, null))
        assertFalse(canSaveGoal("Urlaub", false, null, false, null))
        assertTrue(canSaveGoal("Rücklage", true, null, false, null))
        assertFalse(canSaveGoal(" ", true, null, false, null))
    }

    // Texte

    @Test
    fun whatIsMissingIsNamed() {
        assertNull(missingInput(amount = false, title = false))
        assertEquals("Zum Speichern fehlt noch: Bezeichnung", missingInput(amount = false, title = true, label = true))
        assertEquals("Zum Speichern fehlt noch: Betrag und Bezeichnung", missingInput(amount = true, title = true, label = true))
        TestTextSource.language = "en"
        assertEquals("Still needed to save: name", missingInput(amount = false, title = true, label = true))
    }

    @Test
    fun theMonthShowsItsYearOnlyWhenItIsAnother() {
        val now = YearMonth.of(2026, 12)
        assertEquals("Dezember", monthName(now, now))
        assertEquals("Januar 2027", monthName(YearMonth.of(2027, 1), now))
        TestTextSource.language = "en"
        assertEquals("December", monthName(now, now))
    }

    // Belege

    @Test
    fun receiptsAreNamedAfterTheDayOrTheirFile() {
        val id = UUID.fromString("11111111-2222-3333-4444-555555555555")
        val day = LocalDate.of(2026, 12, 22)
        assertEquals("$id-Beleg-2026-12-22.jpg", ReceiptName.make(null, "jpg", day, id))
        assertEquals("$id-Rechnung.pdf", ReceiptName.make("ordner/Rechnung.PDF", "pdf", day, id))
        assertEquals("$id-Beleg-2026-12-22.jpg", ReceiptName.make(" .png", "jpg", day, id))
        assertTrue(ReceiptName.make("x".repeat(300), "pdf", day, id).length < 110)
    }

    @Test
    fun theShownNameHasNoId() {
        val id = "11111111-2222-3333-4444-555555555555"
        assertEquals("Rechnung.pdf", ReceiptName.display("$id-Rechnung.pdf", "Beleg"))
        assertEquals("Beleg.jpg", ReceiptName.display("$id.jpg", "Beleg"))
        assertEquals("Beleg", ReceiptName.display(null, "Beleg"))
    }

    // Rückgängig

    private val day = LocalDate.of(2026, 12, 5)

    @Test
    fun theOfferLeavesAfterEightSeconds() = runTest {
        val undo = BookingUndo(backgroundScope)
        undo.offer(listOf(BookingUndo.Booked("1", "Miete", day)))
        runCurrent()
        advanceTimeBy(7_999)
        assertNotNull(undo.offer.value)
        advanceTimeBy(2)
        assertNull(undo.offer.value)
    }

    @Test
    fun aNewOfferReplacesTheOldAndHasItsOwnTime() = runTest {
        val undo = BookingUndo(backgroundScope)
        undo.offer(listOf(BookingUndo.Booked("1", "Miete", day)))
        runCurrent()
        advanceTimeBy(5_000)
        undo.offer(listOf(BookingUndo.Booked("2", "Strom", day)))
        runCurrent()
        advanceTimeBy(5_000)
        assertEquals(listOf("2"), undo.offer.value?.bookings)
    }

    @Test
    fun withAScreenReaderItStays() = runTest {
        val undo = BookingUndo(backgroundScope, staysOpen = { true })
        undo.offer(listOf(BookingUndo.Booked("1", "Miete", day)))
        advanceTimeBy(600_000)
        assertNotNull(undo.offer.value)
        undo.dismiss()
        assertNull(undo.offer.value)
    }

    @Test
    fun theOfferSaysWhatWasBooked() = runTest {
        val undo = BookingUndo(backgroundScope)
        undo.offer(emptyList())
        assertNull(undo.offer.value)
        undo.offer(listOf(BookingUndo.Booked("1", "Miete", day)))
        assertEquals("Miete am 5. Dez. gebucht", undo.offer.value?.message)
        val two = listOf(BookingUndo.Booked("1", "Miete", day), BookingUndo.Booked("2", "Strom", day))
        undo.offer(two)
        assertEquals("2 Fixkosten gebucht", undo.offer.value?.message)
        TestTextSource.language = "en"
        undo.offer(two)
        assertEquals("2 fixed costs booked", undo.offer.value?.message)
    }
}
