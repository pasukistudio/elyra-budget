package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.MonthlyBudgetDraft
import de.pasukistudio.elyrabudget.data.Repository
import java.math.BigDecimal
import java.time.YearMonth
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

/** Monatsbudget speichern, ohne Unberührtes zu überschreiben, wie `MonatsbudgetEineStelleTests` in iOS. */
class MonthlyBudgetDraftTest {
    private val month = YearMonth.of(2026, 12)
    private val repo = Repository(MemoryStore()) { ZoneId.of("Europe/Berlin") }
    private val area = repo.saveHousehold(null, "Haushalt", "house.fill", "#34C759", dec(1000))

    private fun dec(value: Int) = BigDecimal(value)
    private fun household() = repo.snapshot().household(area)!!
    private fun draft() = MonthlyBudgetDraft.of(repo.snapshot(), household(), month)
    private fun save(draft: MonthlyBudgetDraft) = repo.saveMonthlyBudget(area, month, draft.change)
    private fun standard() = household().standardMonthlyBudget.toInt()
    private fun value(of: YearMonth = month) = repo.snapshot().allocations[area to of]?.toInt()

    /** Ein bewusst gesetzter Wert von 1200, dem der Standard später gleicht. */
    private fun monthValueEqualToStandard() {
        repo.setMonthlyBudget(area, month, dec(1200))
        save(draft().copy(standard = dec(1200)))
        assertEquals(1200, value())
    }

    @Test
    fun anUntouchedMonthValueStaysEvenIfItEqualsTheStandard() {
        monthValueEqualToStandard()
        assertFalse(draft().isChanged)
        save(draft())
        repo.setMonthlyBudget(area, month, dec(1200))
        save(draft().copy(standard = dec(1500)))
        assertEquals(1200, value())
        assertEquals(1500, standard())
    }

    @Test
    fun aTypedValueEqualToTheStandardFollowsIt() {
        save(draft().copy(monthValue = dec(1000)))
        assertNull(value())
        repo.setMonthlyBudget(area, month, dec(1200))
        save(draft().copy(monthValue = BigDecimal("1000.00")))
        assertNull(value())
    }

    @Test
    fun zeroIsAValueAndEmptyFollowsTheStandard() {
        save(draft().copy(monthValue = BigDecimal.ZERO))
        assertEquals(0, value())
        save(draft().copy(monthValue = null))
        assertNull(value())
    }

    @Test
    fun anEmptiedStandardRemovesTheLimitAndOtherMonthsStay() {
        repo.setMonthlyBudget(area, month.minusMonths(1), dec(700))
        save(draft().copy(standard = null))
        assertEquals(0, standard())
        assertEquals(700, value(month.minusMonths(1)))
    }

    @Test
    fun aStandardChangedElsewhereIsNotWrittenBack() {
        val opened = draft()
        val editor = household()
        repo.saveHousehold(editor, "Haushalt", "house.fill", "#34C759", dec(1800))
        save(opened.copy(monthValue = dec(900)))
        assertEquals(1800, standard())
        assertEquals(900, value())
        // Ebenso der Bereichs-Editor, in dem nur der Name geändert wurde.
        repo.saveHousehold(editor, "Zuhause", "house.fill", "#34C759", editor.standardMonthlyBudget)
        assertEquals(1800, standard())
        assertEquals("Zuhause", household().name)
    }
}
