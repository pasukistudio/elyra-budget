package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Row
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.applyRoundUps
import de.pasukistudio.elyrabudget.data.dec
import de.pasukistudio.elyrabudget.data.saveAreaOptions
import de.pasukistudio.elyrabudget.data.str
import java.math.BigDecimal
import java.time.LocalDate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class RoundUpTest {
    private val day = LocalDate.of(2026, 3, 4)

    private fun setup(): Triple<MemoryStore, Repository, String> {
        val store = MemoryStore()
        val repo = Repository(store) { java.time.ZoneId.of("Europe/Berlin") }
        repo.ensureDefaultHousehold()
        val household = store.all(Table.HOUSEHOLDS).single().let { it["id"].toString().trim('"') }
        return Triple(store, repo, household)
    }

    private fun Repository.book(household: String, title: String, amount: String, type: TransactionType = TransactionType.EXPENSE) =
        saveTransaction(null, household, null, title, BigDecimal(amount), day, "", type)

    private fun MemoryStore.tx(title: String): Row = all(Table.TRANSACTIONS).first { it.str("title") == title }

    private fun assertAmount(expected: String, actual: BigDecimal?) =
        assertEquals(0, BigDecimal(expected).compareTo(actual))

    @Test
    fun newExpenseIsRoundedWhenSaved() {
        val (store, repo, household) = setup()
        repo.saveAreaOptions(household, 70, 100, true)
        repo.book(household, "Kaffee", "12.30")
        val tx = store.tx("Kaffee")
        assertAmount("13", tx.dec("amount"))
        assertAmount("12.3", tx.dec("round_up_original_amount"))
        assertAmount("0.7", store.all(Table.CONTRIBUTIONS).single().dec("amount"))
        val reserve = store.all(Table.SAVINGS_GOALS).single()
        assertEquals("reserve", reserve.str("type"))
    }

    @Test
    fun switchingOnLeavesExistingBookingsAlone() {
        val (store, repo, household) = setup()
        repo.book(household, "Alt", "4.30")
        repo.saveAreaOptions(household, 70, 100, true)
        val old = store.tx("Alt")
        assertAmount("4.3", old.dec("amount"))
        assertNull(old.str("round_up_original_amount"))
        assertEquals(0, store.all(Table.CONTRIBUTIONS).size)
        assertEquals(0, repo.applyRoundUps())
        assertAmount("4.3", store.tx("Alt").dec("amount"))
        repo.book(household, "Neu", "2.40")
        assertAmount("3", store.tx("Neu").dec("amount"))
    }

    @Test
    fun switchingOffKeepsWhatWasRounded() {
        val (store, repo, household) = setup()
        repo.saveAreaOptions(household, 70, 100, true)
        repo.book(household, "Vorher", "4.30")
        repo.saveAreaOptions(household, 70, 100, false)
        assertAmount("5", store.tx("Vorher").dec("amount"))
        assertEquals(1, store.all(Table.CONTRIBUTIONS).size)
        assertEquals(0, repo.applyRoundUps())
        repo.book(household, "Nachher", "2.40")
        val after = store.tx("Nachher")
        assertAmount("2.4", after.dec("amount"))
        assertNull(after.str("round_up_contribution_id"))
        assertEquals(1, store.all(Table.CONTRIBUTIONS).size)
    }

    @Test
    fun editingAmountAfterSwitchingOffDropsOldDifference() {
        val (store, repo, household) = setup()
        repo.saveAreaOptions(household, 70, 100, true)
        repo.book(household, "Test", "4.30")
        repo.saveAreaOptions(household, 70, 100, false)
        val existing = de.pasukistudio.elyrabudget.data.Tx.of(store.tx("Test"))
        repo.saveTransaction(existing, household, null, "Test", BigDecimal("6.10"), day, "", TransactionType.EXPENSE)
        val tx = store.tx("Test")
        assertAmount("6.1", tx.dec("amount"))
        assertNull(tx.str("round_up_original_amount"))
        assertNull(tx.str("round_up_contribution_id"))
        assertEquals(0, store.all(Table.CONTRIBUTIONS).size)
    }

    @Test
    fun savingRoundedBookingUnchangedKeepsOriginal() {
        val (store, repo, household) = setup()
        repo.saveAreaOptions(household, 70, 100, true)
        repo.book(household, "Kaffee", "12.30")
        val existing = de.pasukistudio.elyrabudget.data.Tx.of(store.tx("Kaffee"))
        repo.saveTransaction(existing, household, null, "Kaffee", existing.amount, day, "Notiz", TransactionType.EXPENSE)
        val tx = store.tx("Kaffee")
        assertAmount("13", tx.dec("amount"))
        assertAmount("12.3", tx.dec("round_up_original_amount"))
        assertAmount("0.7", store.all(Table.CONTRIBUTIONS).single().dec("amount"))
    }

    @Test
    fun changingAmountOfRoundedBookingRoundsTheNewAmount() {
        val (store, repo, household) = setup()
        repo.saveAreaOptions(household, 70, 100, true)
        repo.book(household, "Kaffee", "7.30")
        val existing = de.pasukistudio.elyrabudget.data.Tx.of(store.tx("Kaffee"))
        repo.saveTransaction(existing, household, null, "Kaffee", BigDecimal("9.40"), day, "", TransactionType.EXPENSE)
        var tx = store.tx("Kaffee")
        assertAmount("10", tx.dec("amount"))
        assertAmount("9.4", tx.dec("round_up_original_amount"))
        assertAmount("0.6", store.all(Table.CONTRIBUTIONS).single().dec("amount"))
        // auf eine ganze Zahl ändern: keine Differenz mehr, Rücklage fällt weg
        repo.saveTransaction(de.pasukistudio.elyrabudget.data.Tx.of(tx), household, null, "Kaffee", BigDecimal("12"), day, "", TransactionType.EXPENSE)
        tx = store.tx("Kaffee")
        assertAmount("12", tx.dec("amount"))
        assertNull(tx.str("round_up_original_amount"))
        assertEquals(0, store.all(Table.CONTRIBUTIONS).count { it.str("deleted_at") == null })
    }

    @Test
    fun savingARoundedExpenseAsIncomeDropsOriginalAndReserve() {
        val (store, repo, household) = setup()
        repo.saveAreaOptions(household, 70, 100, true)
        repo.book(household, "Kaffee", "4.30")
        val existing = de.pasukistudio.elyrabudget.data.Tx.of(store.tx("Kaffee"))
        assertAmount("5", existing.amount)
        repo.saveTransaction(existing, household, null, "Kaffee", BigDecimal("4.30"), day, "", TransactionType.INCOME)
        val tx = store.tx("Kaffee")
        assertAmount("4.3", tx.dec("amount"))
        assertNull(tx.str("round_up_original_amount"))
        assertNull(tx.str("round_up_contribution_id"))
        assertEquals(0, store.all(Table.CONTRIBUTIONS).count { it.str("deleted_at") == null })
    }

    @Test
    fun secondRunChangesNothing() {
        val (_, repo, household) = setup()
        repo.saveAreaOptions(household, 70, 100, true)
        repo.book(household, "Brot", "2.10")
        assertEquals(0, repo.applyRoundUps())
        assertEquals(0, repo.applyRoundUps())
    }

    @Test
    fun repairOnlyTouchesBookingsWithAMark() {
        val (store, repo, household) = setup()
        repo.saveAreaOptions(household, 70, 100, true)
        repo.book(household, "Gerundet", "1.20")
        store.put(Table.TRANSACTIONS, store.tx("Gerundet") + ("round_up_contribution_id" to de.pasukistudio.elyrabudget.data.F.nul))
        val ohneMarke = store.tx("Gerundet") + ("round_up_original_amount" to de.pasukistudio.elyrabudget.data.F.nul) +
            ("amount" to de.pasukistudio.elyrabudget.data.F.n(BigDecimal("1.20")))
        store.put(Table.TRANSACTIONS, ohneMarke)
        assertEquals(0, repo.applyRoundUps())
        assertAmount("1.2", store.tx("Gerundet").dec("amount"))
    }

    @Test
    fun incomeRefundsSavingsAndWholeAmountsStayExact() {
        val (store, repo, household) = setup()
        repo.saveAreaOptions(household, 70, 100, true)
        repo.book(household, "Lohn", "100.50", TransactionType.INCOME)
        repo.book(household, "Miete", "5.00")
        assertEquals(0, store.all(Table.CONTRIBUTIONS).size)
        assertAmount("100.5", store.tx("Lohn").dec("amount"))
        assertNull(store.tx("Lohn").str("round_up_original_amount"))
        assertAmount("5", store.tx("Miete").dec("amount"))
        assertNull(store.tx("Miete").str("round_up_original_amount"))
    }

    @Test
    fun importedExpensesAreNotRounded() {
        val (store, repo, household) = setup()
        repo.saveAreaOptions(household, 70, 100, true)
        repo.importTransactions(
            listOf(
                de.pasukistudio.elyrabudget.data.ImportedTransaction(
                    household, null, "Bäcker", BigDecimal("4.30"), java.time.Instant.parse("2026-03-04T10:00:00Z"), "", TransactionType.EXPENSE,
                ),
                de.pasukistudio.elyrabudget.data.ImportedTransaction(
                    household, null, "Gehalt", BigDecimal("100.30"), java.time.Instant.parse("2026-03-04T10:00:00Z"), "", TransactionType.INCOME,
                ),
            ),
        )
        val expense = store.tx("Bäcker")
        // Aufrunden gilt nur für selbst eingetragene Ausgaben, nicht für den Import.
        assertAmount("4.3", expense.dec("amount"))
        assertNull(expense.str("round_up_original_amount"))
        assertEquals(0, store.all(Table.CONTRIBUTIONS).size)
        assertAmount("100.3", store.tx("Gehalt").dec("amount"))
    }

    private fun fixedCost(repo: Repository, household: String, automatic: Boolean, amount: String = "12.30") {
        repo.saveFixedCost(null, household, null, "Fixkost", BigDecimal(amount), de.pasukistudio.elyrabudget.data.Frequency.MONTHLY, de.pasukistudio.elyrabudget.data.Schedule.FIXED_DAY, day, automatic, "")
    }

    @Test
    fun fixedCostBookingsAreNotRounded() {
        val (store, repo, household) = setup()
        repo.saveAreaOptions(household, 70, 100, true)
        fixedCost(repo, household, automatic = true)
        repo.processAutomaticBookings(day)
        assertAmount("12.3", store.tx("Fixkost").dec("amount"))
        assertNull(store.tx("Fixkost").str("round_up_original_amount"))
        assertEquals(0, store.all(Table.CONTRIBUTIONS).size)

        val manual = Pair(Repository(MemoryStore()) { java.time.ZoneId.of("Europe/Berlin") }, "")
        manual.first.ensureDefaultHousehold()
        val h2 = manual.first.snapshot().households.single().id
        manual.first.saveAreaOptions(h2, 70, 100, true)
        fixedCost(manual.first, h2, automatic = false)
        val cost = manual.first.snapshot().fixedCosts.single()
        manual.first.bookFixedCostNow(cost, day)
        val booked = manual.first.snapshot().transactions.single()
        assertAmount("12.3", booked.amount)
    }

    @Test
    fun existingRoundedFixedCostBookingsStayUntouched() {
        val (store, repo, household) = setup()
        fixedCost(repo, household, automatic = true)
        repo.processAutomaticBookings(day)
        // Bestand aus früheren Versionen: gerundet, mit Rücklage.
        val booking = store.tx("Fixkost")
        store.put(
            Table.TRANSACTIONS,
            booking + ("amount" to de.pasukistudio.elyrabudget.data.F.n(BigDecimal("13"))) +
                ("round_up_original_amount" to de.pasukistudio.elyrabudget.data.F.n(BigDecimal("12.3"))),
        )
        repo.saveAreaOptions(household, 70, 100, true)
        val before = store.all(Table.TRANSACTIONS).map { it.toString() } to store.all(Table.CONTRIBUTIONS).size
        assertEquals(0, repo.applyRoundUps())
        assertEquals(before, store.all(Table.TRANSACTIONS).map { it.toString() } to store.all(Table.CONTRIBUTIONS).size)
        assertAmount("13", store.tx("Fixkost").dec("amount"))
        assertAmount("12.3", store.tx("Fixkost").dec("round_up_original_amount"))
    }

    @Test
    fun movingARoundedExpenseMovesItsDepositToTheNewArea() {
        val (store, repo, first) = setup()
        val second = repo.saveHousehold(null, "Zweiter", "house", "#112233", BigDecimal.ZERO)
        repo.saveAreaOptions(first, 70, 100, true)
        repo.saveAreaOptions(second, 70, 100, true)
        repo.book(first, "Kaffee", "4.30")
        val tx = repo.snapshot().transactions.first { it.title == "Kaffee" }
        repo.saveTransaction(tx, second, null, "Kaffee", BigDecimal("5"), day, "", TransactionType.EXPENSE)
        val moved = store.tx("Kaffee")
        assertEquals(second, moved.str("household_id"))
        val deposit = store.all(Table.CONTRIBUTIONS).single()
        assertEquals("Die Einzahlung gehört jetzt zum neuen Bereich", second, deposit.str("household_id"))
        val reserve = store.get(Table.SAVINGS_GOALS, deposit.str("savings_goal_id")!!.lowercase())!!
        assertEquals(second, reserve.str("household_id"))
    }

    @Test
    fun deletingTheReserveRestoresTheOriginalAmountsAndTheRoundUpDoesNotComeBack() {
        val (store, repo, household) = setup()
        repo.saveAreaOptions(household, 70, 100, true)
        repo.book(household, "Kaffee", "4.30")
        repo.book(household, "Brot", "2.00")
        assertAmount("5", store.tx("Kaffee").dec("amount"))
        val reserve = store.all(Table.SAVINGS_GOALS).single { it.str("type") == "reserve" }

        repo.deleteGoal(reserve["id"].toString().trim('"'))

        val coffee = store.tx("Kaffee")
        assertAmount("4.3", coffee.dec("amount"))
        assertNull(coffee.str("round_up_original_amount"))
        assertNull(coffee.str("round_up_contribution_id"))
        assertAmount("2", store.tx("Brot").dec("amount"))
        // Der nächste Lauf baut weder Rücklage noch Einzahlung neu auf.
        assertEquals(0, repo.applyRoundUps())
        assertAmount("4.3", store.tx("Kaffee").dec("amount"))
        assertEquals(0, store.all(Table.CONTRIBUTIONS).count { it.str("deleted_at") == null })
    }

    @Test
    fun changingTheTypeWithTheSameAmountDropsTheDifferenceWhenRoundingIsOff() {
        val (store, repo, household) = setup()
        repo.saveAreaOptions(household, 70, 100, true)
        repo.book(household, "Kaffee", "4.30")
        repo.saveAreaOptions(household, 70, 100, false)
        val existing = de.pasukistudio.elyrabudget.data.Tx.of(store.tx("Kaffee"))
        assertAmount("5", existing.amount)
        repo.saveTransaction(existing, household, null, "Kaffee", BigDecimal("5"), day, "", TransactionType.INCOME)
        val tx = store.tx("Kaffee")
        assertAmount("5", tx.dec("amount"))
        assertNull(tx.str("round_up_original_amount"))
        assertNull(tx.str("round_up_contribution_id"))
        assertEquals(0, store.all(Table.CONTRIBUTIONS).count { it.str("deleted_at") == null })
    }

    @Test
    fun movingARoundedExpenseToAnAreaWithoutRoundingLeavesNoDepositBehind() {
        val (store, repo, first) = setup()
        val second = repo.saveHousehold(null, "Zweiter", "house", "#112233", BigDecimal.ZERO)
        repo.saveAreaOptions(first, 70, 100, true)
        repo.book(first, "Kaffee", "4.30")
        val tx = repo.snapshot().transactions.first { it.title == "Kaffee" }
        repo.saveTransaction(tx, second, null, "Kaffee", BigDecimal("5"), day, "", TransactionType.EXPENSE)
        val moved = store.tx("Kaffee")
        assertEquals(second, moved.str("household_id"))
        // Wie in iOS: Der echte Betrag kommt zurück, die Rundung bleibt nicht im neuen Bereich stehen.
        assertAmount("4.3", moved.dec("amount"))
        assertNull(moved.str("round_up_original_amount"))
        assertNull(moved.str("round_up_contribution_id"))
        assertEquals(0, store.all(Table.CONTRIBUTIONS).count { it.str("deleted_at") == null })
    }

    @Test
    fun movingARoundedExpenseWithANewAmountKeepsTheNewAmount() {
        val (store, repo, first) = setup()
        val second = repo.saveHousehold(null, "Zweiter", "house", "#112233", BigDecimal.ZERO)
        repo.saveAreaOptions(first, 70, 100, true)
        repo.book(first, "Kaffee", "4.30")
        val tx = repo.snapshot().transactions.first { it.title == "Kaffee" }
        repo.saveTransaction(tx, second, null, "Kaffee", BigDecimal("7"), day, "", TransactionType.EXPENSE)
        assertAmount("7", store.tx("Kaffee").dec("amount"))
    }

    @Test
    fun theDepositOfARoundedBookingHasTheSameIdOnEveryDevice() {
        val (store, repo, household) = setup()
        repo.saveAreaOptions(household, 70, 100, true)
        repo.book(household, "Kaffee", "4.30")
        val tx = store.tx("Kaffee")
        val deposit = store.all(Table.CONTRIBUTIONS).single()
        assertEquals(de.pasukistudio.elyrabudget.data.DeterministicId.roundUpContribution(tx["id"].toString().trim('"')), deposit["id"].toString().trim('"'))
        assertEquals(deposit["id"].toString().trim('"'), tx.str("round_up_contribution_id")?.lowercase())
    }
}
