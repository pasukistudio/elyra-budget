package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Installment
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.Tx
import de.pasukistudio.elyrabudget.data.nextOpenDue
import de.pasukistudio.elyrabudget.data.saveAreaOptions
import de.pasukistudio.elyrabudget.data.str
import de.pasukistudio.elyrabudget.sync.ReceiptPath
import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Handbuchung zurücknehmen und gelöschte Buchung zurückholen, wie `BuchungRueckgaengig` und `LoeschenRueckgaengig` in iOS. */
class UndoTest {
    private val today = LocalDate.now(ZoneId.of("Europe/Berlin"))
    private val server = FakeServer()
    private val phone = Device(server, "anna")
    private val repo get() = phone.repo
    private val store get() = phone.store
    private val area = repo.saveHousehold(null, "Haushalt", "house.fill", "#34C759", BigDecimal.ZERO)

    private fun txs() = repo.snapshot().transactions
    private fun cost() = repo.snapshot().fixedCosts.single()
    private fun live() = server.tables.getValue(Table.TRANSACTIONS).values.filter { it.str("deleted_at") == null }
    private fun buy(receipt: String? = null, id: String? = null): Tx {
        repo.saveTransaction(null, area, null, "Einkauf", BigDecimal("12.30"), today, "Notiz", TransactionType.EXPENSE, receipt, id)
        return txs().single()
    }
    private fun rent(automatic: Boolean = false, installment: Installment? = null, amount: String = "100") = repo.saveFixedCost(
        null, area, null, "Miete", BigDecimal(amount), Frequency.MONTHLY, Schedule.FIXED_DAY, today, automatic, "", installment = installment,
    )
    private fun goalFor(cost: String, saved: String) {
        repo.saveGoal(
            null, area, "Ziel", false, BigDecimal("600"), null, BigDecimal.ZERO, "banknote", "#34C759", false, today,
            Frequency.MONTHLY, Schedule.FIXED_DAY, fixedCostId = cost,
        )
        repo.addContribution(repo.snapshot().goals.single(), BigDecimal(saved), today, "", booking = false)
    }
    private fun savedAmount() = repo.snapshot().goals.single().saved.toInt()

    // Handbuchung zurücknehmen

    @Test
    fun undoingAHandBookingMakesItDueAgainAndReturnsTheGoalMoney() {
        rent()
        goalFor(cost().id, "40")
        val id = repo.bookFixedCostNow(cost(), today)!!
        assertEquals(0, savedAmount())
        assertNull("schon gebucht", repo.bookFixedCostNow(cost(), today))

        assertEquals(1, repo.undoBookings(listOf(id, "unbekannt")))

        assertTrue(txs().isEmpty())
        assertEquals(40, savedAmount())
        assertEquals("", cost().skipped)
        assertEquals(today, cost().nextOpenDue(txs()))
    }

    @Test
    fun undoingLeavesAutomaticBookingsAlone() {
        rent(automatic = true)
        repo.processAutomaticBookings()
        assertEquals(0, repo.undoBookings(txs().map { it.id }))
        assertEquals(1, txs().size)
    }

    @Test
    fun severalBookingsAreNamedAndUndoneTogether() {
        rent()
        val next = today.plusMonths(1)
        val ids = repo.bookFixedCostsNow(listOf(cost() to today, cost() to next, cost() to today))
        assertEquals(2, ids.size)
        assertEquals(2, repo.undoBookings(ids))
    }

    @Test
    fun anUndoneBookingStaysDeletedAndCanBeBookedAgain() = runTest {
        rent()
        val id = repo.bookFixedCostNow(cost(), today)!!
        phone.sync()
        repo.undoBookings(listOf(id))
        repeat(2) { phone.sync() }
        assertTrue(live().isEmpty() && txs().isEmpty())
        repo.bookFixedCostNow(cost(), today)
        repeat(2) { phone.sync() }
        assertEquals(1, live().size)
        assertEquals(1, txs().size)
    }

    // Gelöschte Buchung zurückholen

    @Test
    fun aDeletedBookingReturnsWithAllFieldsAndItsReceipt() {
        val oldId = "11111111-1111-4111-8111-111111111111"
        val path = ReceiptPath.make(area, oldId, "bon.jpg")
        phone.files[path] = byteArrayOf(1, 2, 3)
        val before = buy(path, oldId)
        val deleted = repo.deleteTransaction(before.id)!!
        phone.files.remove(path)

        assertTrue(repo.restoreTransaction(deleted))
        assertFalse("ein zweites Mal ändert nichts", repo.restoreTransaction(deleted))

        val back = txs().single()
        assertEquals(before.copy(id = back.id, receiptPath = back.receiptPath), back)
        assertEquals("bon.jpg", ReceiptPath.filename(back.receiptPath!!))
        assertTrue(ReceiptPath.belongs(back.receiptPath, area, back.id))
        assertArrayEquals(byteArrayOf(1, 2, 3), phone.files[back.receiptPath])
    }

    @Test
    fun withoutTheFileItReturnsWithoutAReceipt() {
        val oldId = "11111111-1111-4111-8111-111111111111"
        val deleted = repo.deleteTransaction(buy(ReceiptPath.make(area, oldId, "bon.jpg"), oldId).id)!!
        assertTrue(repo.restoreTransaction(deleted))
        assertNull(txs().single().receiptPath)
    }

    @Test
    fun theRoundUpContributionReturns() {
        repo.saveAreaOptions(area, 70, 100, true)
        val deleted = repo.deleteTransaction(buy().id)!!
        assertTrue(store.all(Table.CONTRIBUTIONS).isEmpty())
        repo.restoreTransaction(deleted)
        val back = txs().single()
        val contribution = store.all(Table.CONTRIBUTIONS).single()
        assertEquals(back.roundUpContributionId, contribution.str("id"))
        assertEquals(back.id, contribution.str("transaction_id"))
        assertEquals(0, BigDecimal("12.30").compareTo(back.roundUpOriginal))
        repo.runAutomations()
        assertEquals(1, store.all(Table.CONTRIBUTIONS).size)
    }

    @Test
    fun aDepositReturnsToItsGoal() {
        rent()
        goalFor(cost().id, "40")
        repo.addContribution(repo.snapshot().goals.single(), BigDecimal("25"), today, "")
        val deleted = repo.deleteTransaction(txs().single().id)!!
        assertEquals(40, savedAmount())
        repo.restoreTransaction(deleted)
        assertEquals(65, savedAmount())
        assertNotNull(store.get(Table.CONTRIBUTIONS, txs().single().savingsContributionId!!))
    }

    @Test
    fun automaticBookingsAreNotOffered() {
        rent(automatic = true)
        repo.processAutomaticBookings()
        val deleted = repo.deleteTransaction(txs().single().id)!!
        assertFalse(deleted.canBeUndone)
        assertFalse(repo.restoreTransaction(deleted))
        assertTrue(txs().isEmpty())
        assertNull(repo.deleteTransaction("unbekannt"))
    }

    @Test
    fun aHandBookedCostKeepsItsIdAndItsGoalMoney() {
        rent()
        goalFor(cost().id, "40")
        val id = repo.bookFixedCostNow(cost(), today)!!
        val deleted = repo.deleteTransaction(id)!!
        assertEquals(40, savedAmount())
        assertTrue(repo.restoreTransaction(deleted))
        assertEquals(id, txs().single().id)
        assertEquals(0, savedAmount())
    }

    @Test
    fun theSkipOfAHandBookingOnAnAutomaticCostGoesBack() {
        rent(automatic = true)
        val deleted = repo.deleteTransaction(repo.bookFixedCostNow(cost(), today)!!)!!
        assertEquals(today.toString(), cost().skipped)
        repo.restoreTransaction(deleted)
        assertEquals("", cost().skipped)
    }

    @Test
    fun aDateBookedAgainIsNotDoubled() {
        rent()
        val deleted = repo.deleteTransaction(repo.bookFixedCostNow(cost(), today)!!)!!
        repo.bookFixedCostNow(cost(), today)
        assertFalse(repo.restoreTransaction(deleted))
        assertEquals(1, txs().size)
    }

    @Test
    fun aPaidOffPlanIsClosedAgainAsBefore() {
        // Automatisch, damit das Löschen der Sonderzahlung den Plan ab heute weiterlaufen lässt.
        repo.saveFixedCost(
            null, area, null, "Sofa", BigDecimal("100"), Frequency.MONTHLY, Schedule.FIXED_DAY, today.minusMonths(3), true, "",
            installment = Installment(BigDecimal("300"), BigDecimal.ZERO, 0),
        )
        repo.addSpecialPayment(cost().id, BigDecimal("300"), today)
        val before = cost().effectiveDate
        assertEquals(today.minusMonths(3), before)
        val deleted = repo.deleteTransaction(txs().single().id)!!
        assertEquals(today, cost().effectiveDate)
        assertTrue(repo.restoreTransaction(deleted))
        assertEquals(before, cost().effectiveDate)
    }

    @Test
    fun aRestoredBookingSurvivesTheSyncWhenItsDeletionWasSent() = runTest {
        val old = buy()
        phone.sync()
        val deleted = repo.deleteTransaction(old.id)!!
        phone.sync()
        repo.restoreTransaction(deleted)
        repeat(3) { phone.sync() }
        assertNotEquals(old.id, txs().single().id)
        assertEquals(1, live().size)
    }

    @Test
    fun andWhenItWasNotSentYet() = runTest {
        val old = buy()
        phone.sync()
        repo.restoreTransaction(repo.deleteTransaction(old.id)!!)
        repeat(3) { phone.sync() }
        assertEquals(txs().single().id, live().single().str("id"))
    }

    // Die Leiste

    @Test
    fun theBarBringsADeletedTransactionBack() = runTest {
        val bar = de.pasukistudio.elyrabudget.ui.BookingUndo(backgroundScope)
        val id = buy().id
        bar.offer(repo.deleteTransaction(id))
        assertEquals("Einkauf gelöscht", bar.offer.value?.message)
        assertTrue(txs().isEmpty())
        assertTrue(bar.undo(repo))
        assertEquals("Einkauf", txs().single().title)
        assertNull(bar.offer.value)
    }
}
