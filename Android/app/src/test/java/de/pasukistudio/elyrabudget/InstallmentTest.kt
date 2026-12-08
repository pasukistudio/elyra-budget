package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.BackupCodec
import de.pasukistudio.elyrabudget.data.BackupProfile
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Installment
import de.pasukistudio.elyrabudget.data.InstallmentSchedule
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.dec
import de.pasukistudio.elyrabudget.data.str
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZoneOffset

class InstallmentTest {
    private val server = FakeServer()
    private val phone = Device(server, "anna")
    private val today = LocalDate.now(ZoneId.of("Europe/Berlin"))
    /** Der Erste vor drei Monaten: vier Raten sind heute fällig. */
    private val start = today.withDayOfMonth(1).minusMonths(3)

    private fun area(): String {
        phone.repo.ensureDefaultHousehold()
        return phone.repo.snapshot().households.single().id
    }

    private fun add(total: String, rate: String, anchor: LocalDate = start, automatic: Boolean = true): String {
        phone.repo.saveFixedCost(
            null, area(), null, "Sofa", BigDecimal(rate), Frequency.MONTHLY, Schedule.FIXED_DAY, anchor, automatic, "",
            installment = Installment(BigDecimal(total), BigDecimal.ZERO, 0),
        )
        return phone.repo.snapshot().fixedCosts.single { it.isInstallment }.id
    }

    private fun plan() = phone.repo.snapshot().let { s -> InstallmentSchedule.of(s.fixedCosts.single { it.isInstallment }, s.transactions)!! }

    private fun amounts() = phone.repo.snapshot().transactions.sortedBy { it.date }.map { it.amount.toInt() }

    @Test fun automaticBookingStopsWithTheLastRate() {
        add("250", "100")
        phone.repo.processAutomaticBookings()
        phone.repo.processAutomaticBookings()

        assertEquals(listOf(100, 100, 50), amounts())
        assertTrue(plan().isPaidOff)
        assertTrue(phone.store.all(Table.FIXED_COSTS).isEmpty())
    }

    @Test fun aManualRateBooksWhatIsOpenAtThatDate() {
        add("250", "100", automatic = false)
        val due = phone.repo.pendingManualBookings()
        assertEquals(3, due.size)

        phone.repo.bookFixedCostNow(due[2].first, due[2].second)

        assertEquals(listOf(50), amounts())
    }

    @Test fun aSpecialPaymentShortensThePlanAndCannotExceedWhatIsOpen() {
        val id = add("1000", "100", anchor = today.plusMonths(1))
        val end = plan().endDate!!

        phone.repo.addSpecialPayment(id, BigDecimal("250"), today)

        assertEquals(0, BigDecimal("750").compareTo(plan().open))
        assertEquals(end.minusMonths(2), plan().endDate)
        assertEquals(0, plan().paidCount)
        assertEquals("Sofa (Sonderzahlung)", phone.repo.snapshot().transactions.single().title)
        assertThrows(IllegalArgumentException::class.java) { phone.repo.addSpecialPayment(id, BigDecimal("751"), today) }
        assertThrows(IllegalArgumentException::class.java) { phone.repo.addSpecialPayment(id, BigDecimal.ZERO, today) }
    }

    @Test fun aReopenedPlanDoesNotBookThePastMonths() {
        val id = add("1000", "100")
        phone.repo.processAutomaticBookings()
        phone.repo.addSpecialPayment(id, plan().open, today)
        val special = phone.repo.snapshot().transactions.single { it.fixedCostOccurrence == null }

        phone.repo.deleteTransaction(special.id)

        assertTrue(plan().upcoming.first().date >= today)
    }

    @Test fun amountsAreStoredInWholeCents() {
        val id = add("1000.005", "33.335", anchor = today.plusMonths(1))
        phone.repo.addSpecialPayment(id, BigDecimal("10.004"), today)

        val row = phone.store.all(Table.INSTALLMENT_PLANS).single()
        assertEquals(0, BigDecimal("33.34").compareTo(row.dec("amount")))
        assertEquals(0, BigDecimal("1000.01").compareTo(row.dec("total_amount")))
        assertEquals(0, BigDecimal("10.00").compareTo(phone.repo.snapshot().transactions.single().amount))
    }

    @Test fun editingKeepsItAPlan() {
        add("1000", "100", anchor = today.plusMonths(1))
        val cost = phone.repo.snapshot().fixedCosts.single()

        phone.repo.saveFixedCost(
            cost, cost.householdId, null, "Couch", BigDecimal("125"), Frequency.MONTHLY, Schedule.FIXED_DAY, cost.anchorDate, true, "",
        )

        val edited = phone.repo.snapshot().fixedCosts.single()
        assertEquals("Couch", edited.title)
        assertEquals(0, BigDecimal("1000").compareTo(edited.installmentTotal))
        assertTrue(phone.store.all(Table.FIXED_COSTS).isEmpty())
    }

    @Test fun plansSyncThroughTheirOwnTable() = runTest {
        add("1000", "100", anchor = today.plusMonths(1))
        phone.sync()

        assertTrue(server.tables.getValue(Table.FIXED_COSTS).isEmpty())
        assertEquals(1, server.tables.getValue(Table.INSTALLMENT_PLANS).size)
        val tablet = Device(server, "anna")
        tablet.sync()
        assertEquals(0, BigDecimal("1000").compareTo(tablet.repo.snapshot().fixedCosts.single().installmentTotal))
    }

    /** Der Zähler steht schon hinter dem Plan: Er kommt trotzdem. */
    @Test fun anAreaSyncedBeforePlansFetchesThem() = runTest {
        add("1000", "100", anchor = today.plusMonths(1))
        phone.sync()
        val tablet = Device(server, "anna")
        tablet.sync()
        tablet.store.delete(Table.INSTALLMENT_PLANS, tablet.store.all(Table.INSTALLMENT_PLANS).single().getValue("id").let { (it as JsonPrimitive).content })
        val known = tablet.state.households.values.single()
        known.hasPlans = false
        known.fingerprints.keys.removeAll { it.startsWith("installment_plans/") }

        tablet.sync()

        assertEquals(1, tablet.store.all(Table.INSTALLMENT_PLANS).size)
    }

    /** Eine App ohne Ratenzahlung löscht eine Rate, ohne den Termin zu merken. */
    @Test fun aRateDeletedElsewhereIsNotBookedAgain() = runTest {
        add("1000", "100", anchor = today)
        phone.repo.processAutomaticBookings()
        phone.sync()
        val booking = phone.repo.snapshot().transactions.single().id
        server.backend("anna").markDeleted(listOf(booking), Table.TRANSACTIONS)

        phone.sync()
        phone.repo.processAutomaticBookings()
        phone.sync()

        assertTrue(phone.repo.snapshot().transactions.isEmpty())
        assertEquals(today.toString(), server.tables.getValue(Table.INSTALLMENT_PLANS).values.single().str("skipped_occurrences"))
    }

    @Test fun aGoalNeverPointsToAPlanOnTheServer() = runTest {
        val id = add("1000", "100", anchor = today.plusMonths(1))
        phone.repo.saveGoal(null, area(), "Ziel", false, BigDecimal("100"), null, BigDecimal.ZERO, "banknote", "#34C759", false, today, Frequency.MONTHLY, Schedule.FIXED_DAY)
        val goal = phone.store.all(Table.SAVINGS_GOALS).single()
        phone.store.put(Table.SAVINGS_GOALS, goal + ("fixed_cost_id" to JsonPrimitive(id)))

        phone.sync()

        assertNull(server.tables.getValue(Table.SAVINGS_GOALS).values.single().str("fixed_cost_id"))
    }

    private fun export() = BackupCodec.export(phone.store, { null }, BackupProfile("Anna"), ZoneOffset.UTC, Instant.parse("2030-01-01T00:00:00Z"))

    @Test fun backupKeepsPlansUnderTheirOwnKey() {
        add("1000", "100", anchor = today.plusMonths(1))
        val data = export()
        val text = data.toString(Charsets.UTF_8)
        assertTrue(text.contains("\"installmentPlans\""))

        val restored = Device(FakeServer(), "anna")
        BackupCodec.apply(BackupCodec.parse(data, ZoneOffset.UTC), restored.store)

        val row = restored.store.all(Table.INSTALLMENT_PLANS).single()
        assertEquals(0, BigDecimal("1000").compareTo(row.dec("total_amount")))
        assertTrue(restored.store.all(Table.FIXED_COSTS).isEmpty())
    }

    /** Eine Sicherung ohne den Schlüssel lässt die Ratenzahlungen auf dem Gerät. */
    @Test fun anOlderBackupLeavesPlansInPlace() {
        area()
        val before = export().toString(Charsets.UTF_8)
        val older = before.replace(Regex("\"installmentPlans\"\\s*:\\s*\\[\\s*]\\s*,?"), "")
        assertTrue(older != before)
        add("1000", "100", anchor = today.plusMonths(1))

        BackupCodec.apply(BackupCodec.parse(older.toByteArray(), ZoneOffset.UTC), phone.store)

        assertEquals(1, phone.store.all(Table.INSTALLMENT_PLANS).size)
    }
}

class InstallmentFormTest {
    private fun form(total: String?, rate: String? = null, paid: Int = 0) = de.pasukistudio.elyrabudget.data.InstallmentForm(
        total = total?.let(::BigDecimal), rateInput = rate?.let(::BigDecimal), paidBeforeCount = paid,
    )

    @Test fun namesWhatCannotBeSaved() {
        assertNull(form(null, "10").problem)
        assertEquals("Der Gesamtbetrag muss über null liegen.", form("0", "10").problem)
        assertEquals("Die Rate muss über null liegen.", form("100", "0").problem)
        assertEquals("Die Rate ist höher als der Gesamtbetrag.", form("100", "101").problem)
        assertEquals("Damit wäre schon alles bezahlt.", form("100", "50", paid = 2).problem)
        assertEquals("Das wären mehr als 600 Raten.", form("601", "1").problem)
        assertTrue(form("600", "1").isComplete)
    }

    @Test fun theNumberOfRatesGivesTheRateAndTheStoredAmountStays() {
        val byCount = form("1000").copy(mode = de.pasukistudio.elyrabudget.data.InstallmentForm.Mode.COUNT, countInput = 12)
        assertEquals(BigDecimal("83.34"), byCount.rate)
        val stored = form("1000", "120", paid = 2).copy(storedPaidBefore = 2 to BigDecimal("200"))
        assertEquals(BigDecimal("200"), stored.paidBeforeAmount)
        assertEquals(BigDecimal("360.00"), stored.copy(paidBeforeCount = 3).paidBeforeAmount)
    }

    @Test fun readsAmountsWithThousandsSeparators() {
        val read = { text: String -> de.pasukistudio.elyrabudget.data.parseTypedAmount(text)?.toPlainString() }
        assertEquals("1234.56", read("1.234,56"))
        assertEquals("1234.56", read("1,234.56"))
        assertEquals("1234", read("1.234"))
        assertEquals("1234567", read("1.234.567"))
        assertEquals("1234.0", read("1.234,"))
        assertEquals("12.50", read("12,50"))
        assertEquals("12.50", read("12.50"))
        assertNull(read("0,123"))
        assertNull(read("1,234"))
        assertNull(read("12.3456"))
        assertNull(read("1.23,4,5"))
        assertNull(read("12.34,56"))
        assertNull(read(","))
    }

    @Test fun theRateIsKeptInWholeCents() {
        assertEquals(BigDecimal("33.34"), form("100", "33.335").rate)
        assertEquals("Bitte Beträge mit höchstens zwei Nachkommastellen eingeben.", form(null).copy(unreadable = true).problem)
    }

    @Test fun saysWhatSavingBooks() {
        val today = LocalDate.of(2026, 12, 8)
        val plan = InstallmentSchedule(
            BigDecimal("300"), BigDecimal.ZERO, 0, 0, BigDecimal.ZERO, BigDecimal.ZERO,
            listOf(de.pasukistudio.elyrabudget.data.PlannedPayment(today, BigDecimal("100"))),
        )
        val money = { value: BigDecimal -> "$value €" }

        assertEquals(
            "Die Rate von heute (100 €) wird beim Speichern gebucht, danach sind noch 200 € offen.",
            de.pasukistudio.elyrabudget.data.InstallmentText.dueNotice(plan, true, true, money, today),
        )
        assertEquals("Eine Rate über 100 € ist sofort fällig.", de.pasukistudio.elyrabudget.data.InstallmentText.dueNotice(plan, false, true, money, today))
        assertNull(de.pasukistudio.elyrabudget.data.InstallmentText.dueNotice(plan, true, true, money, today.minusDays(1)))
    }
}
