package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.BackupCodec
import de.pasukistudio.elyrabudget.data.BackupProfile
import de.pasukistudio.elyrabudget.data.DeterministicId
import de.pasukistudio.elyrabudget.data.F
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.OccurrenceDay
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.data.str
import java.math.BigDecimal
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import de.pasukistudio.elyrabudget.data.Contribution
import de.pasukistudio.elyrabudget.data.DayBudget
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.TransactionCsv
import java.time.YearMonth
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Test

/** Tag eines Termins nach einem Zeitzonenwechsel, wie `OccurrenceDay` in der iOS-App. */
class ZoneChangeTest {
    private val berlin = ZoneId.of("Europe/Berlin")
    private val newYork = ZoneId.of("America/New_York")
    private val tokyo = ZoneId.of("Asia/Tokyo")
    private val utc = ZoneId.of("UTC")
    private val zones = listOf(berlin, newYork, tokyo, utc)
    private val profile = BackupProfile("Test", "system", "green", "#112233")
    private val now = Instant.parse("2026-12-02T10:00:00Z")

    private fun midnight(day: LocalDate, zone: ZoneId): Instant = day.atStartOfDay(zone).toInstant()

    /**
     * Die Regel (wie auf iOS) deckt einen Wechsel um bis zu 11 Stunden nach Westen und 12 Stunden nach Osten
     * ab. Zwischen Tokio und New York (14 Stunden) landet die Mitternacht auf dem Vormittag des Vortags
     * beziehungsweise am Nachmittag desselben Tages und wird, wie auf iOS, nicht richtig gelesen.
     */
    private fun covered(from: ZoneId, to: ZoneId) = setOf(from, to) != setOf(tokyo, newYork)

    @Test
    fun midnightOfAnotherZoneKeepsItsDay() {
        for (day in listOf(LocalDate.of(2026, 1, 1), LocalDate.of(2026, 3, 29), LocalDate.of(2026, 7, 1), LocalDate.of(2026, 10, 25), LocalDate.of(2026, 12, 31))) {
            for (from in zones) for (to in zones) {
                if (!covered(from, to)) continue
                assertEquals("$day $from -> $to", day, OccurrenceDay.of(midnight(day, from), to))
            }
        }
    }

    @Test
    fun ruleIsTheSameAsOnIos() {
        // volle Stunde 13 bis 23 Uhr zählt als die folgende Mitternacht
        for (hour in 13..23) assertEquals(LocalDate.of(2026, 3, 5), OccurrenceDay.of(Instant.parse("2026-03-04T%02d:00:00Z".format(hour)), utc))
        // Morgen, Mittag, 0 bis 12 Uhr und Zeiten mit Minuten oder Sekunden behalten ihren Tag
        for (hour in 0..12) assertEquals(LocalDate.of(2026, 3, 4), OccurrenceDay.of(Instant.parse("2026-03-04T%02d:00:00Z".format(hour)), utc))
        assertEquals(LocalDate.of(2026, 3, 4), OccurrenceDay.of(Instant.parse("2026-03-04T18:30:00Z"), utc))
        assertEquals(LocalDate.of(2026, 3, 4), OccurrenceDay.of(Instant.parse("2026-03-04T18:00:01Z"), utc))
        assertEquals(LocalDate.of(2026, 3, 4), OccurrenceDay.of(Instant.parse("2026-03-04T23:59:59Z"), utc))
        // Monatsende und Jahreswechsel
        assertEquals(LocalDate.of(2027, 1, 1), OccurrenceDay.of(Instant.parse("2026-12-31T23:00:00Z"), utc))
    }

    @Test
    fun markersAndIdsStayTheSameInEveryZone() {
        val cost = "aaaaaaaa-2222-3333-4444-555555555555"
        for (zone in zones) {
            val day = LocalDate.of(2026, 3, 7)
            val read = OccurrenceDay.of(midnight(day, zone), zone)
            assertEquals("AAAAAAAA-2222-3333-4444-555555555555-2026-3-7", DeterministicId.marker(cost, read))
            assertEquals(
                DeterministicId.uuid("fixedcost-booking|AAAAAAAA-2222-3333-4444-555555555555-2026-3-7"),
                DeterministicId.uuid("fixedcost-booking|" + DeterministicId.marker(cost, read)),
            )
        }
    }

    private fun filled(zone: ZoneId): Device {
        val d = Device(FakeServer(), "me")
        d.repo.ensureDefaultHousehold()
        val household = d.repo.snapshot().households.first().id
        d.repo.saveFixedCost(null, household, null, "Miete", BigDecimal("800"), Frequency.MONTHLY, Schedule.FIXED_DAY, LocalDate.of(2026, 3, 1), false, "")
        d.repo.saveGoal(
            null, household, "Urlaub", false, BigDecimal("500"), null, BigDecimal("50"), "arrow.up.right.circle.fill", "#34C759",
            true, LocalDate.of(2026, 3, 15), Frequency.MONTHLY, Schedule.FIXED_DAY,
        )
        return d
    }

    @Test
    fun backupFromAnotherZoneKeepsTheDaysOfOccurrences() {
        for (from in zones) for (to in zones) {
            if (!covered(from, to)) continue
            val d = filled(from)
            val cost = d.store.all(Table.FIXED_COSTS).single()
            d.store.put(Table.FIXED_COSTS, cost + ("pause_until" to F.nul) + ("skipped_occurrences" to F.s("2026-05-01")))
            val data = BackupCodec.export(d.store, { null }, profile, from, now)
            val plan = BackupCodec.parse(data, to)
            val costRow = plan.rows.getValue(Table.FIXED_COSTS).single()
            val goalRow = plan.rows.getValue(Table.SAVINGS_GOALS).single { it.str("name") == "Urlaub" }
            assertEquals("$from -> $to", "2026-03-01", costRow.str("anchor_date"))
            assertEquals("$from -> $to", "2026-05-01", costRow.str("skipped_occurrences"))
            assertEquals("$from -> $to", 1, costRow["day_of_month"].toString().toInt())
            assertEquals("$from -> $to", "2026-03-15", goalRow.str("anchor_date"))
            assertEquals("$from -> $to", 15, goalRow["day_of_month"].toString().toInt())
        }
    }

    // MARK: Lesetag von Buchungen

    private val london = ZoneId.of("Europe/London")
    private val november = YearMonth.of(2026, 11)
    private val first = LocalDate.of(2026, 11, 1)

    /** Fixkoste und Sparplan am 1.11. in Berlin gebucht. */
    private fun bookedInBerlin(store: MemoryStore): Repository {
        val repo = Repository(store) { berlin }
        repo.ensureDefaultHousehold()
        val household = repo.snapshot().households.single().id
        repo.saveBudget(null, household, "Wohnen", "house.fill", "#FF9500", BigDecimal("1000"), true)
        val budget = repo.snapshot().budgets.single().id
        repo.saveFixedCost(null, household, budget, "Miete", BigDecimal("700"), Frequency.MONTHLY, Schedule.FIXED_DAY, first, true, "")
        repo.saveGoal(
            null, household, "Urlaub", false, BigDecimal("500"), null, BigDecimal("50"), "airplane", "#34C759",
            true, first, Frequency.MONTHLY, Schedule.FIXED_DAY, budgetId = budget, setBudget = true,
        )
        repo.processAutomaticBookings(first)
        return repo
    }

    /** Führt [block] mit [zone] als Zone des Geräts aus. */
    private fun <T> inZone(zone: ZoneId, block: () -> T): T {
        val before = TimeZone.getDefault()
        TimeZone.setDefault(TimeZone.getTimeZone(zone))
        try {
            return block()
        } finally {
            TimeZone.setDefault(before)
        }
    }

    @Test
    fun automaticBookingsStayInTheirMonthFurtherWest() {
        for (zone in listOf(london, newYork)) inZone(zone) {
            val store = MemoryStore()
            bookedInBerlin(store)
            val snapshot = Repository(store) { zone }.snapshot()
            val household = snapshot.households.single().id
            // Das Speichern bucht bis zum echten Heute, geprüft werden die Termine vom 1.11.
            val booked = snapshot.transactions.filter { it.fixedCostOccurrence == first || it.savingsGoalOccurrence == first }
            assertEquals(listOf(first, first), booked.map { it.date })
            assertEquals(0, BigDecimal("750").compareTo(snapshot.used(household, november)))
            assertEquals(0, BigDecimal("750").compareTo(snapshot.budgetUsage(snapshot.budgets.single().id, november)))
            assertEquals(0, BigDecimal.ZERO.compareTo(snapshot.goals.single().saved(first.minusDays(1), zone)))
            assertEquals(0, BigDecimal("50").compareTo(snapshot.goals.single().saved(first, zone)))
            val day = DayBudget.of(snapshot, setOf(household), november, BigDecimal("1000"), first, zone)
            assertEquals(0, BigDecimal("700").compareTo(day.bookedFixed))
            assertEquals(0, BigDecimal("50").compareTo(day.savings))
            val csv = TransactionCsv.export(snapshot.transactions, snapshot, zone)
            assertEquals(csv, false, csv.contains("31.10") || csv.contains("10/31") || csv.contains("2026-10-31"))
        }
    }

    @Test
    fun savingAnUnchangedBookingKeepsItsRowInAnotherZone() = inZone(london) {
        val store = MemoryStore()
        bookedInBerlin(store)
        val repo = Repository(store) { london }
        val tx = repo.snapshot().transactions.single { it.fixedCostOccurrence == first }
        val before = store.get(Table.TRANSACTIONS, tx.id)!!
        repo.saveTransaction(tx, tx.householdId, tx.budgetId, tx.title, tx.amount, first, tx.note, tx.type)
        val after = store.get(Table.TRANSACTIONS, tx.id)!!
        assertEquals(before.str("booked_at"), after.str("booked_at"))
        assertEquals("2026-11-01", after.str("fixed_cost_occurrence_date"))
    }

    @Test
    fun aRoundUpInTheEveningKeepsItsDay() {
        val at = Instant.parse("2026-10-31T18:00:00Z")
        val contribution = Contribution("c", "h", "g", BigDecimal.ONE, at, "", true, LocalDate.of(2026, 10, 31))
        assertEquals(LocalDate.of(2026, 10, 31), contribution.date(utc))
    }

    @Test
    fun aDepositByHandIsStoredLikeABooking() {
        val store = MemoryStore()
        val repo = bookedInBerlin(store)
        val day = LocalDate.of(2026, 11, 3)
        repo.addContribution(repo.snapshot().goals.single(), BigDecimal("10"), day, "")
        val noon = day.atTime(12, 0).atZone(berlin).toInstant()
        val contribution = store.all(Table.CONTRIBUTIONS).single { it.str("occurrence_date") == null }
        assertEquals(noon, F.instant(contribution.str("booked_at")))
        assertEquals(noon, F.instant(store.get(Table.TRANSACTIONS, contribution.str("transaction_id")!!)!!.str("booked_at")))
    }

    /** Weiter östlich gelesen ist der Mittag eine volle Stunde am Nachmittag; der Tag von Hand bleibt trotzdem. */
    @Test
    fun aBookingMovedToTheDayBeforeItsDueDateKeepsThatDayFurtherEast() = inZone(london) {
        val store = MemoryStore()
        bookedInBerlin(store)
        val repo = Repository(store) { london }
        val eve = first.minusDays(1)
        val tx = repo.snapshot().transactions.single { it.fixedCostOccurrence == first }
        repo.saveTransaction(tx, tx.householdId, tx.budgetId, tx.title, tx.amount, eve, tx.note, tx.type)
        val saved = repo.snapshot().transactions.single { it.id == tx.id }
        assertEquals(first, saved.fixedCostOccurrence)
        assertEquals(eve, saved.date(berlin))
        // Die Sekunde übersteht auch die Sicherung, die Bruchteile weglässt.
        val data = BackupCodec.export(store, { null }, profile, london, now)
        val restored = BackupCodec.parse(data, berlin).rows.getValue(Table.TRANSACTIONS).single { it.str("id") == tx.id }
        assertEquals(saved.bookedAt, F.instant(restored.str("booked_at")))
    }
}
