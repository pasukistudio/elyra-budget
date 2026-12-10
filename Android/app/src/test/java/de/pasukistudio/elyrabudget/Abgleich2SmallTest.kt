package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Contribution
import de.pasukistudio.elyrabudget.data.F
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Goal
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.applyRoundUps
import de.pasukistudio.elyrabudget.data.dec
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.data.saveAreaOptions
import de.pasukistudio.elyrabudget.data.str
import de.pasukistudio.elyrabudget.notify.SavingsForecast
import de.pasukistudio.elyrabudget.sync.SyncState
import de.pasukistudio.elyrabudget.sync.forgettingHousehold
import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Kleine Angleichungen aus dem Abgleich 2: Aufrunden, „Persönlich“, Beitritt, nächster Termin, Prognose. */
class Abgleich2SmallTest {
    private fun area(id: String, name: String) = Household(id, name, "house", "#000000", 0, false, BigDecimal.ZERO, 70, 100)

    @Test
    fun aSavingsBookingIsLeftAloneByRoundUpEvenIfItWasRoundedBefore() {
        val d = Device(FakeServer(), "anna")
        d.repo.ensureDefaultHousehold()
        val household = d.repo.snapshot().households.single().id
        d.repo.saveAreaOptions(household, 70, 100, true)
        d.repo.saveTransaction(null, household, null, "Kaffee", BigDecimal("4.30"), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE)
        val tx = d.store.all(Table.TRANSACTIONS).single()
        // Die Buchung gehört jetzt zu einem Sparziel, trägt aber noch die Marken einer früheren Rundung.
        d.store.put(Table.TRANSACTIONS, tx + ("savings_goal_id" to F.s("3b4c0000-0000-0000-0000-000000000001")))
        val before = d.store.all(Table.TRANSACTIONS).single()
        d.repo.applyRoundUps()
        val after = d.store.all(Table.TRANSACTIONS).single()
        assertEquals(0, before.dec("amount")!!.compareTo(after.dec("amount")))
        assertEquals(before.str("round_up_original_amount"), after.str("round_up_original_amount"))
        assertEquals(before.str("round_up_contribution_id"), after.str("round_up_contribution_id"))
        assertNotNull(after.str("round_up_contribution_id"))
    }

    @Test
    fun personalIsRecognisedWithoutWhitespaceAndKeepsItsNameOnlyWhenAlone() {
        assertTrue(area("a", " persönlich ").hasPersonalName)
        val personal = area("a", "Persönlich")
        val other = area("b", "Urlaub")
        assertTrue(Household.keepsName(personal, listOf(personal, other)))
        val second = area("c", "Persönlich ")
        assertFalse(Household.keepsName(personal, listOf(personal, second)))
        assertFalse(Household.keepsName(other, listOf(personal, other)))
    }

    @Test
    fun onlyOneAreaCanBePersonal() {
        val personal = area("a", "Persönlich")
        val other = area("b", "Urlaub")
        assertTrue(Household.isNameTaken("persönlich", other, listOf(personal, other)))
        assertTrue(Household.isNameTaken(" Persönlich ", null, listOf(personal, other)))
        assertFalse(Household.isNameTaken("Persönlich", personal, listOf(personal, other)))
        assertFalse(Household.isNameTaken("Reisen", other, listOf(personal, other)))
        assertFalse(Household.isNameTaken("Persönlich", null, listOf(other)))
    }

    @Test
    fun joiningAgainForgetsTheOldStateOfThatArea() {
        val state = SyncState()
        state.households["aaaa"] = SyncState.HouseholdState(cursor = 9)
        state.households["bbbb"] = SyncState.HouseholdState(cursor = 4)
        state.forgettingHousehold("AAAA")
        assertEquals(setOf("bbbb"), state.households.keys)
    }

    @Test
    fun theNextDueDateCountsSkippedAndBookedDatesLikeIos() {
        val d = Device(FakeServer(), "anna")
        d.repo.ensureDefaultHousehold()
        val household = d.repo.snapshot().households.single().id
        val anchor = LocalDate.of(2027, 1, 1)
        d.repo.saveFixedCost(null, household, null, "Miete", BigDecimal("800"), Frequency.MONTHLY, Schedule.FIXED_DAY, anchor, false, "")
        val cost = d.repo.snapshot().fixedCosts.single().copy(skipped = "2027-01-01")
        assertEquals(LocalDate.of(2027, 1, 1), cost.nextDueDate(LocalDate.of(2026, 12, 15)))
        assertEquals(LocalDate.of(2027, 2, 1), cost.nextDue(LocalDate.of(2026, 12, 15)))
    }

    @Test
    fun theForecastCountsEveryDepositWithADateAsCoveringItsInstallment() {
        val zone = ZoneId.systemDefault()
        val today = LocalDate.of(2026, 12, 2)
        fun goal(contributions: List<Contribution>) = Goal(
            "g", "h", null, null, "Ziel", false, BigDecimal(1000), null, BigDecimal(100), true,
            Frequency.MONTHLY, LocalDate.of(2026, 1, 1), "banknote", "#34C759", 0, false, contributions,
        )
        val free = Contribution("c1", "h", "g", BigDecimal(100), today.atTime(10, 0).atZone(zone).toInstant(), "", false)
        val withoutDate = SavingsForecast.calculate(goal(listOf(free)), today).estimatedCompletionDate
        val withDate = SavingsForecast.calculate(goal(listOf(free.copy(occurrenceDate = LocalDate.of(2027, 1, 1)))), today).estimatedCompletionDate
        assertNotNull(withoutDate)
        assertNotEquals(withoutDate, withDate)
        assertEquals(withoutDate!!.plusMonths(1), withDate)
    }

    @Test
    fun theForecastStartsAtTheStartDateOfThePlan() {
        val zone = ZoneId.systemDefault()
        val today = LocalDate.of(2026, 12, 2)
        val goal = Goal(
            "g", "h", null, null, "Ziel", false, BigDecimal(300), null, BigDecimal(100), true,
            Frequency.MONTHLY, LocalDate.of(2027, 3, 15), "banknote", "#34C759", 0, false, emptyList(),
        )
        val date = SavingsForecast.calculate(goal, today, zone).estimatedCompletionDate
        assertNotNull(date)
        assertTrue("Keine Rate vor dem Startdatum, war: $date", date!! >= LocalDate.of(2027, 3, 15))
    }
}
