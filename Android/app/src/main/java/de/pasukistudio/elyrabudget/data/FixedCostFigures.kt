package de.pasukistudio.elyrabudget.data

import java.math.BigDecimal
import java.time.LocalDate

/** Ein fälliger Termin, der auf die Buchung von Hand wartet. */
data class DueFixedCost(val cost: FixedCost, val date: LocalDate, val amount: BigDecimal)

/**
 * Zahlen und Gruppen der Seite „Fixkosten“, wie `FixedCostFigures` in iOS. `costs` sind die des gezeigten Bereichs in
 * der üblichen Reihenfolge, `pending` die von Hand zu buchenden Termine (`Repository.pendingManualBookings`).
 */
class FixedCostFigures(costs: List<FixedCost>, transactions: List<Tx>, pending: List<Pair<FixedCost, LocalDate>>, today: LocalDate) {
    private val schedules = mutableMapOf<String, InstallmentSchedule>()
    private val nextDates = mutableMapOf<String, LocalDate>()

    /** Laufende Ratenzahlungen, weder pausiert noch abbezahlt. */
    val plans: List<FixedCost>

    /** Nach Fälligkeit; ohne Termin am Ende, in der üblichen Reihenfolge. */
    val active: List<FixedCost>
    val paused: List<FixedCost>
    val paidOff: List<FixedCost>

    /** Älteste zuerst. */
    val due: List<DueFixedCost>

    /** Durchschnitt je Monat und die nächsten zwölf Monate, ohne pausierte. */
    val monthly: BigDecimal
    val yearly: BigDecimal

    /** Was von den Plänen in [plans] noch offen ist. */
    val openInPlans: BigDecimal

    init {
        val bookings = transactions.filter { it.fixedCostId != null }.groupBy { it.fixedCostId!!.lowercase() }
        val plans = mutableListOf<FixedCost>()
        val active = mutableListOf<FixedCost>()
        val paused = mutableListOf<FixedCost>()
        val paidOff = mutableListOf<FixedCost>()
        var monthly = BigDecimal.ZERO
        var yearly = BigDecimal.ZERO
        var open = BigDecimal.ZERO
        for (cost in costs) {
            val own = bookings[cost.id.lowercase()].orEmpty()
            val schedule = InstallmentSchedule.of(cost, own)?.also { schedules[cost.id] = it }
            cost.nextOpenDue(own)?.let { nextDates[cost.id] = it }
            val isPaused = cost.isCurrentlyPaused(today)
            if (!isPaused) {
                monthly += cost.monthlyAmount(own)
                yearly += cost.yearlyAmount(own)
            }
            when {
                schedule?.isPaidOff == true -> paidOff += cost
                isPaused -> paused += cost
                schedule != null -> { plans += cost; open += schedule.open }
                else -> active += cost
            }
        }
        this.plans = plans
        this.active = active.sortedBy { nextDates[it.id] ?: LocalDate.MAX }
        this.paused = paused
        this.paidOff = paidOff
        this.monthly = monthly
        this.yearly = yearly
        openInPlans = open
        val shown = costs.map { it.id }.toSet()
        due = pending.filter { it.first.id in shown }.map { (cost, date) ->
            DueFixedCost(cost, date, schedules[cost.id]?.upcoming?.firstOrNull { it.date == date }?.amount ?: cost.amount)
        }
    }

    fun schedule(cost: FixedCost): InstallmentSchedule? = schedules[cost.id]
    fun nextDate(cost: FixedCost): LocalDate? = nextDates[cost.id]

    /** Die nächste Rate, bei Abbezahltem der Gesamtbetrag, sonst der Betrag. */
    fun amount(cost: FixedCost): BigDecimal {
        val schedule = schedules[cost.id] ?: return cost.amount
        return schedule.upcoming.firstOrNull()?.amount ?: if (schedule.isPaidOff) schedule.total else cost.amount
    }
}

/** Das aktive Sparziel einer Fixkoste; mehr als eines gibt es nicht. */
fun Snapshot.activeGoal(cost: FixedCost): Goal? = goals.firstOrNull { !it.isArchived && it.fixedCostId.equals(cost.id, ignoreCase = true) }
