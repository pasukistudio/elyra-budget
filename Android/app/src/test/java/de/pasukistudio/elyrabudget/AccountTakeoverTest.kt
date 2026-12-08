package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.DeterministicId
import de.pasukistudio.elyrabudget.data.Row
import de.pasukistudio.elyrabudget.data.RowStore
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.F
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.data.str
import de.pasukistudio.elyrabudget.sync.AccountSwitch
import de.pasukistudio.elyrabudget.sync.AccountTakeover
import de.pasukistudio.elyrabudget.sync.ReceiptPath
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.LocalDate

/** Daten des Geräts ins neue Konto übernehmen (iOS Paket H1, `AccountTakeover`). */
class AccountTakeoverTest {
    private val today = LocalDate.of(2026, 12, 2)

    private fun Device.household() = repo.snapshot().households.first().id

    /** Ein Bereich mit Budget, Sparziel, Fixkosten und Buchungen, die die Automatik bildet. */
    private fun filled(device: Device) {
        device.repo.ensureDefaultHousehold()
        val household = device.household()
        device.repo.saveBudget(null, household, "Essen", "cart.fill", "#FF9500", BigDecimal("200"), true)
        device.repo.saveFixedCost(
            null, household, null, "Miete", BigDecimal("700"), Frequency.MONTHLY, Schedule.FIXED_DAY,
            LocalDate.of(2026, 10, 1), true, "",
        )
        device.repo.saveGoal(
            null, household, "Urlaub", false, BigDecimal("1000"), null, BigDecimal("50"), "airplane", "#34C759",
            true, LocalDate.of(2026, 10, 1), Frequency.MONTHLY, Schedule.FIXED_DAY,
        )
        device.repo.processAutomaticBookings(today)
        device.repo.saveTransaction(null, household, null, "Brot", BigDecimal("3.50"), today, "", TransactionType.EXPENSE)
        device.repo.setMonthlyBudget(household, java.time.YearMonth.of(2026, 12), BigDecimal("999"))
    }

    private fun counts(store: RowStore) = Table.entries.associateWith { store.all(it).size }

    private fun ids(store: RowStore, table: Table) = store.all(table).map { it.id() }.toSet()

    /** Gerät von Anna, abgeglichen; danach meldet sich Ben an. Gibt die Gerätedaten vor der Übernahme zurück. */
    private suspend fun annaThenBen(server: FakeServer): Device {
        val phone = Device(server, "anna")
        filled(phone)
        phone.sync()
        return phone
    }

    private fun takeover(phone: Device, user: String, accountAreas: Set<String> = emptySet()): AccountTakeover.Result {
        val plan = AccountTakeover.plan(
            phone.store.all(Table.HOUSEHOLDS).map { it.id() }, phone.state.households.keys, accountAreas,
        )
        return AccountTakeover.copy(phone.store, phone.receiptFiles, user, plan)
    }

    // MARK: - Regeln

    @Test
    fun planRenewsOnlyAreasTheOldAccountSyncedAndTheNewOneDoesNotHave() {
        val plan = AccountTakeover.plan(listOf("a", "b", "c", "d"), setOf("a", "b", "c"), setOf("c"))
        assertEquals(setOf("a", "b"), plan.renew)
        assertEquals(setOf("c"), plan.alreadyInAccount)
        // „d“ wurde nie abgeglichen: behält seine ID.
        assertFalse("d" in plan.renew)
    }

    @Test
    fun freshIdsDependOnAccountAndOldIdOnly() {
        assertEquals(AccountTakeover.fresh("ben", "X"), AccountTakeover.fresh("ben", "x"))
        assertNotEquals(AccountTakeover.fresh("ben", "x"), AccountTakeover.fresh("carl", "x"))
        assertNotEquals("x", AccountTakeover.fresh("ben", "x"))
    }

    // MARK: - Kopie

    @Test
    fun copyIntoEmptyNewAccountLeavesTheOldAccountAlone() = runTest {
        val server = FakeServer()
        val phone = annaThenBen(server)
        val before = server.tables.mapValues { (_, rows) -> rows.mapValues { it.value.toMap() } }
        val oldHousehold = phone.household()
        val localCounts = counts(phone.store)
        val oldState = phone.state

        // Ben meldet sich an: eigener, leerer Abgleichsstand.
        val result = takeover(phone, "ben")
        assertEquals(1, result.areasCopied)
        val newHousehold = result.renamed.getValue(oldHousehold)
        assertNotEquals(oldHousehold, newHousehold)
        assertEquals(localCounts, counts(phone.store))
        assertTrue(phone.store.all(Table.TRANSACTIONS).all { it.str("household_id") == newHousehold })

        phone.state = de.pasukistudio.elyrabudget.sync.SyncState()
        val report = phone.syncAs(server, "ben")
        assertTrue(report.problems.toString(), report.problems.isEmpty())
        // Annas Konto ist unverändert.
        for ((table, rows) in before) for ((id, row) in rows) assertEquals(row, server.tables.getValue(table)[id])
        assertEquals(setOf("anna"), server.members.getValue(oldHousehold))
        assertEquals(setOf("ben"), server.members.getValue(newHousehold))
        // Bens Konto hat alles unter neuen IDs.
        for (table in Table.entries.filter { it != Table.HOUSEHOLDS }) {
            val mine = server.tables.getValue(table).values.filter { it.str("household_id") == newHousehold }
            assertEquals(table.raw, localCounts.getValue(table), mine.size)
        }
        assertEquals(oldState.households.keys, setOf(oldHousehold))
    }

    @Test
    fun bookingsKeepTheirLinkAndTheSchedulerDoesNotBookAgain() = runTest {
        val phone = annaThenBen(FakeServer())
        val cost = phone.store.all(Table.FIXED_COSTS).single()
        val goal = phone.store.all(Table.SAVINGS_GOALS).single()
        val result = takeover(phone, "ben")

        val newCost = phone.store.all(Table.FIXED_COSTS).single()
        val newGoal = phone.store.all(Table.SAVINGS_GOALS).single()
        assertEquals(AccountTakeover.fresh("ben", cost.id()), newCost.id())
        assertEquals(AccountTakeover.fresh("ben", goal.id()), newGoal.id())
        val rent = phone.store.all(Table.TRANSACTIONS).filter { it.str("fixed_cost_id") != null }
        assertTrue(rent.isNotEmpty())
        for (booking in rent) {
            assertEquals(newCost.id(), booking.str("fixed_cost_id"))
            val day = F.date(booking.str("fixed_cost_occurrence_date"))!!
            // Die ID ist die, die die Automatik jetzt bilden würde.
            val marker = DeterministicId.marker(newCost.id(), day)
            assertEquals(DeterministicId.uuid("fixedcost-booking|$marker").toString().lowercase(), booking.id())
        }
        val saving = phone.store.all(Table.TRANSACTIONS).filter { it.str("savings_goal_id") != null }
        assertTrue(saving.isNotEmpty())
        for (booking in saving) {
            val day = F.date(booking.str("savings_goal_occurrence_date"))!!
            val marker = DeterministicId.marker(newGoal.id(), day)
            assertEquals(DeterministicId.uuid("savings-booking|$marker").toString().lowercase(), booking.id())
            // Die Einzahlung zeigt auf die Buchung und umgekehrt.
            val contribution = phone.store.get(Table.CONTRIBUTIONS, booking.str("savings_contribution_id")!!)!!
            assertEquals(booking.id(), contribution.str("transaction_id"))
            assertEquals(newGoal.id(), contribution.str("savings_goal_id"))
        }
        // Dasselbe Datum wird nicht ein zweites Mal gebucht.
        val before = counts(phone.store)
        assertEquals(0, phone.repo.processAutomaticBookings(today))
        assertEquals(before, counts(phone.store))
        // Das Monatsbudget hat die feste ID des neuen Bereichs.
        val newHousehold = result.renamed.values.single()
        assertEquals(
            listOf(DeterministicId.allocation(newHousehold, LocalDate.of(2026, 12, 1))),
            phone.store.all(Table.ALLOCATIONS).map { it.id() },
        )
    }

    @Test
    fun repeatingTheTakeoverChangesNothingMore() = runTest {
        val phone = annaThenBen(FakeServer())
        val first = takeover(phone, "ben")
        val snapshot = phone.store.all(Table.TRANSACTIONS).map { it.id() }.toSet() to counts(phone.store)

        // Dasselbe nochmal, mit dem unveränderten Stand des alten Kontos (Abbruch vor dem Speichern des Besitzers).
        val second = takeover(phone, "ben")
        assertEquals(0, second.areasCopied)
        assertEquals(snapshot, phone.store.all(Table.TRANSACTIONS).map { it.id() }.toSet() to counts(phone.store))
        assertEquals(1, first.areasCopied)
    }

    @Test
    fun anInterruptedCopyIsFinishedByTheNextRun() = runTest {
        val phone = annaThenBen(FakeServer())
        val oldHousehold = phone.household()
        val local = counts(phone.store)
        val plan = AccountTakeover.plan(listOf(oldHousehold), phone.state.households.keys, emptySet())

        // Das Entfernen des Alten bricht nach ein paar Löschungen ab (kein Speicher mit Transaktion).
        val flaky = object : RowStore by phone.store {
            var deletes = 0
            override fun delete(table: Table, id: String) {
                if (++deletes == 4) error("abgebrochen")
                phone.store.delete(table, id)
            }
        }
        val failed = runCatching { AccountTakeover.copy(flaky, phone.receiptFiles, "ben", plan) }
        assertTrue(failed.isFailure)

        val finished = AccountTakeover.copy(phone.store, phone.receiptFiles, "ben", plan)
        assertEquals(1, finished.areasCopied)
        assertEquals(local, counts(phone.store))
        assertTrue(ids(phone.store, Table.HOUSEHOLDS).none { it == oldHousehold })
        assertTrue(phone.store.all(Table.TRANSACTIONS).all { it.str("household_id") == finished.renamed.getValue(oldHousehold) })
    }

    @Test
    fun areaTheNewAccountAlreadyOwnsIsNotCopied() = runTest {
        val server = FakeServer()
        val phone = annaThenBen(server)
        val shared = phone.household()
        // Ben ist schon Mitglied dieses Bereichs.
        server.members.getValue(shared) += "ben"
        val result = takeover(phone, "ben", accountAreas = setOf(shared))
        assertEquals(0, result.areasCopied)
        assertEquals(1, result.areasSkipped)
        assertEquals(shared, phone.household())
    }

    @Test
    fun areaNeverSyncedKeepsItsId() = runTest {
        val phone = Device(FakeServer(), "anna")
        filled(phone)
        val household = phone.household()
        val result = takeover(phone, "ben")
        assertEquals(0, result.areasCopied)
        assertEquals(1, result.areasKept)
        assertEquals(household, phone.household())
    }

    @Test
    fun onlyAreasOfTheOldAccountsStateAreRenewedAndOtherAreasStay() = runTest {
        val phone = annaThenBen(FakeServer())
        val synced = phone.household()
        val own = phone.repo.saveHousehold(null, "Nur hier", "house", "#007AFF", BigDecimal("100"))
        val result = takeover(phone, "ben")
        assertEquals(setOf(synced), result.renamed.keys)
        assertEquals(1, result.areasKept)
        assertTrue(own in ids(phone.store, Table.HOUSEHOLDS))
    }

    // MARK: - Belege

    @Test
    fun receiptsGoToTheirNewPathsAndStayValid() = runTest {
        val server = FakeServer()
        val phone = Device(server, "anna")
        phone.repo.ensureDefaultHousehold()
        val household = phone.household()
        val transaction = "22222222-2222-2222-2222-222222222222"
        val path = ReceiptPath.make(household, transaction, "kasse.jpg")
        phone.files[path] = byteArrayOf(1, 2, 3)
        phone.repo.saveTransaction(null, household, null, "Kasse", BigDecimal("5"), today, "", TransactionType.EXPENSE, path, transaction)
        phone.sync()

        // Eine zweite Buchung, deren Datei fehlt.
        val lost = "33333333-3333-3333-3333-333333333333"
        phone.repo.saveTransaction(
            null, household, null, "Weg", BigDecimal("1"), today, "", TransactionType.EXPENSE,
            ReceiptPath.make(household, lost, "weg.jpg"), lost,
        )
        val result = takeover(phone, "ben")
        assertEquals(1, result.receiptsCopied)
        assertEquals(1, result.receiptsMissing)
        val newHousehold = result.renamed.getValue(household)
        val booking = phone.store.all(Table.TRANSACTIONS).single { it.str("title") == "Kasse" }
        val newPath = booking.str("receipt_path")!!
        assertTrue(ReceiptPath.belongs(newPath, newHousehold, booking.id()))
        assertEquals("kasse.jpg", ReceiptPath.filename(newPath))
        assertEquals(listOf<Byte>(1, 2, 3), phone.files[newPath]!!.toList())
        assertNull(phone.store.all(Table.TRANSACTIONS).single { it.str("title") == "Weg" }.str("receipt_path"))

        // Der Abgleich ins neue Konto lädt die Datei unter dem neuen Pfad hoch, nicht unter dem alten.
        phone.syncAs(server, "ben")
        assertEquals(listOf<Byte>(1, 2, 3), server.storage[newPath]!!.toList())
        // Die Datei des alten Kontos bleibt, wo sie ist.
        assertTrue(path in server.storage.keys)
    }

    // MARK: - Altes Konto existiert noch / neues hat Daten

    @Test
    fun newAccountWithDataKeepsItsOwnAndGetsTheCopyBesideIt() = runTest {
        val server = FakeServer()
        val phone = annaThenBen(server)
        // Ben hat schon einen eigenen Bereich mit einer Buchung auf einem anderen Gerät.
        val ben = Device(server, "ben")
        ben.repo.ensureDefaultHousehold()
        ben.repo.saveTransaction(null, ben.household(), null, "Bens Kaffee", BigDecimal("2"), today, "", TransactionType.EXPENSE)
        ben.sync()
        val bensArea = ben.household()
        val bensRows = server.tables.getValue(Table.TRANSACTIONS).values
            .filter { it.str("household_id") == bensArea }.map { it.toMap() }

        val result = takeover(phone, "ben", accountAreas = server.backend("ben").householdIds().toSet())
        assertEquals(1, result.areasCopied)
        phone.syncAs(server, "ben")

        // Bens Zeilen sind unverändert, und die Kopie steht daneben.
        val after = server.tables.getValue(Table.TRANSACTIONS).values.filter { it.str("household_id") == bensArea }.map { it.toMap() }
        assertEquals(bensRows, after)
        assertEquals(2, server.backend("ben").householdIds().size)
        assertTrue(phone.store.all(Table.TRANSACTIONS).any { it.str("title") == "Bens Kaffee" })
        assertTrue(phone.store.all(Table.TRANSACTIONS).any { it.str("title") == "Brot" })
    }

    @Test
    fun withoutTakeoverTheOldIdsWouldNotArriveInTheNewAccount() = runTest {
        // Die Begründung für neue IDs: Der Server nimmt den Bereich unter der alten ID nicht an.
        val server = FakeServer()
        val phone = annaThenBen(server)
        phone.state = de.pasukistudio.elyrabudget.sync.SyncState()
        val report = phone.syncAs(server, "ben")
        assertFalse(report.problems.isEmpty())
        assertEquals(setOf("anna"), server.members.getValue(phone.household()))
    }

    // MARK: - Entscheidung

    @Test
    fun theQuestionStillAsksOnlyWhenSomethingIsUnsent() {
        assertEquals(AccountSwitch.Verdict.ASK, AccountSwitch.decide("anna", "ben", 2).verdict)
        assertEquals(AccountSwitch.Verdict.CLEAR, AccountSwitch.decide("anna", "ben", 0).verdict)
    }

    // MARK: - A → B (Daten übernehmen) → A (iOS #184)

    /** Anna abgleichen, ungesendete Änderung, Ben übernimmt die Daten und gleicht ab. Gibt Annas Bereich zurück. */
    private suspend fun annaThenTakeoverByBen(server: FakeServer, phone: Device): String {
        filled(phone)
        phone.sync()
        val annaArea = phone.household()
        val annaState = phone.state
        // Eine Änderung, die Annas Konto nie erreicht hat: Sie macht die Frage beim Wechsel nötig.
        phone.repo.saveTransaction(null, annaArea, null, "Nur auf dem Gerät", BigDecimal("1.00"), today, "", TransactionType.EXPENSE)
        val unsent = AccountSwitch.unsentRows(phone.store, annaState)
        assertEquals(AccountSwitch.Verdict.ASK, AccountSwitch.decide("anna", "ben", unsent).verdict)
        val result = takeover(phone, "ben")
        phone.state = de.pasukistudio.elyrabudget.sync.SyncState()
        assertTrue(phone.syncAs(server, "ben").problems.isEmpty())
        assertNotEquals(annaArea, result.renamed.getValue(annaArea))
        return annaArea
    }

    private fun backToAnna(phone: Device) = AccountSwitch.clearDevice(
        clearStore = { phone.store.clearAll() },
        clearReceipts = { phone.files.clear() },
        forgetSyncStates = { phone.state = de.pasukistudio.elyrabudget.sync.SyncState() },
    )

    @Test
    fun backToTheFirstAccountAfterATakeoverFetchesItsAreaAndWritesNothingIntoTheOtherAccount() = runTest {
        val server = FakeServer()
        val phone = Device(server, "anna")
        val annaArea = annaThenTakeoverByBen(server, phone)
        val benAreas = server.members.filterValues { it == setOf("ben") }.keys
        val benRows = server.tables.mapValues { (_, rows) -> rows.mapValues { it.value.toMap() } }

        // Das Gerät gehört jetzt Ben und ist für Ben abgeglichen: Es ist nichts ungesendet, also leeren ohne Frage.
        val unsent = AccountSwitch.unsentRows(phone.store, phone.state)
        assertEquals(0, unsent)
        assertEquals(AccountSwitch.Verdict.CLEAR, AccountSwitch.decide("ben", "anna", unsent).verdict)
        backToAnna(phone)
        assertTrue(phone.syncAs(server, "anna").problems.isEmpty())

        val areas = phone.repo.snapshot().households.map { it.id }
        assertEquals("Nur Annas eigener Bereich, keine Kennung von Ben", listOf(annaArea), areas)
        assertTrue(phone.store.all(Table.TRANSACTIONS).none { it.str("household_id") in benAreas })
        assertEquals(1, phone.repo.snapshot().transactions.count { it.title == "Brot" })
        // Bens Konto ist unverändert, Annas Bereich gehört weiter nur Anna.
        for ((table, rows) in benRows) for ((id, row) in rows) {
            if (row[table.householdColumn]?.toString()?.trim('"') in benAreas) assertEquals(row, server.tables.getValue(table)[id])
        }
        assertEquals(setOf("anna"), server.members.getValue(annaArea))
    }

    @Test
    fun backToTheFirstAccountAsksWhenTheDeviceHoldsChangesNeverSentToTheOtherAccount() = runTest {
        val server = FakeServer()
        val phone = Device(server, "anna")
        annaThenTakeoverByBen(server, phone)
        // Nach der Übernahme geändert, aber für Ben noch nicht abgeglichen.
        val benArea = phone.household()
        phone.repo.saveTransaction(null, benArea, null, "Nach der Übernahme", BigDecimal("2.00"), today, "", TransactionType.EXPENSE)

        val unsent = AccountSwitch.unsentRows(phone.store, phone.state)
        assertTrue(unsent > 0)
        val decision = AccountSwitch.decide("ben", "anna", unsent)
        assertEquals(AccountSwitch.Verdict.ASK, decision.verdict)
        assertTrue(decision.needsBackup)
        assertTrue(decision.holdsSync)
    }

    @Test
    fun takeoverBackIntoAnAccountWithAnOldStateMergesPersonalInsteadOfDoublingIt() = runTest {
        val server = FakeServer()
        // Annas Konto hat „Persönlich“ mit einer Buchung (anderes Gerät); das Gerät kennt es von früher.
        val other = Device(server, "anna")
        other.repo.ensureDefaultHousehold()
        other.repo.saveTransaction(null, other.household(), null, "Brot", BigDecimal("3.50"), today, "", TransactionType.EXPENSE)
        other.sync()
        val annaArea = other.household()

        // Das Gerät gehört Ben (Bens „Persönlich“ ist abgeglichen) und kehrt mit „Daten übernehmen“ zu Anna zurück.
        val phone = Device(server, "ben")
        phone.repo.ensureDefaultHousehold()
        phone.repo.saveTransaction(null, phone.household(), null, "Kaffee", BigDecimal("2.00"), today, "", TransactionType.EXPENSE)
        phone.sync()
        val plan = AccountTakeover.plan(
            phone.store.all(Table.HOUSEHOLDS).map { it.id() }, phone.state.households.keys, server.backend("anna").householdIds().toSet(),
        )
        AccountTakeover.copy(phone.store, phone.receiptFiles, "anna", plan)
        phone.state = AccountTakeover.forgetting(other.state, phone.store.all(Table.HOUSEHOLDS).map { it.id() }.toSet())
        assertTrue(de.pasukistudio.elyrabudget.sync.mergeLocalPersonalIntoAccount(phone.repo, server.backend("anna"), phone.receiptFiles))
        assertTrue(phone.syncAs(server, "anna").problems.isEmpty())

        assertEquals(listOf(annaArea), phone.repo.snapshot().households.map { it.id })
        assertEquals(setOf("Brot", "Kaffee"), phone.repo.snapshot().transactions.map { it.title }.toSet())
        assertEquals(1, server.members.filterValues { it == setOf("anna") }.size)
    }

    private suspend fun Device.syncAs(server: FakeServer, user: String): de.pasukistudio.elyrabudget.sync.SyncReport {
        // Gleicher Speicher und gleiche Dateien wie dieses Gerät, aber ein anderes Konto.
        val engine = de.pasukistudio.elyrabudget.sync.SyncEngine(
            store, server.backend(user), settings, receiptFiles, state,
        ) { state = it }
        return engine.sync().also { state = engine.currentState }
    }
}

class AccountTakeoverForgettingTest {
    @Test
    fun onlyAreasThatAreNotOnTheDeviceAreForgotten() {
        val state = de.pasukistudio.elyrabudget.sync.SyncState()
        state.households["a"] = de.pasukistudio.elyrabudget.sync.SyncState.HouseholdState(cursor = 5)
        state.households["b"] = de.pasukistudio.elyrabudget.sync.SyncState.HouseholdState(cursor = 7)
        val trimmed = AccountTakeover.forgetting(state, setOf("a", "c"))
        assertEquals(setOf("a", "b"), trimmed.households.keys)
        assertFalse(trimmed.households.getValue("a").pullFirst)
        assertTrue(trimmed.households.getValue("b").pullFirst)
        assertEquals(5L, trimmed.households.getValue("a").cursor)
    }
}
