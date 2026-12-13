import Foundation

/// The figures and groups of the fixed costs screen. Built once per render, so
/// the bookings are not searched again for every card.
struct FixedCostFigures {
    /// Due entries that wait to be booked by hand, oldest first.
    let due: [FixedCostDueItem]
    /// Running installment plans that are neither paused nor paid off.
    let plans: [FixedCost]
    let active: [FixedCost]
    let paused: [FixedCost]
    let paidOff: [FixedCost]
    /// Average per month and the next twelve months, paused ones left out.
    let monthly: Decimal
    let yearly: Decimal
    /// What is left of the running plans in `plans`.
    let openInPlans: Decimal

    private let schedules: [UUID: InstallmentSchedule]
    private let nextDates: [UUID: Date]

    /// `costs` are those of the shown area, already in display order.
    init(
        costs: [FixedCost],
        transactions: [Transaction],
        now: Date = .now,
        calendar: Calendar = .autoupdatingCurrent
    ) {
        let bookings = Dictionary(
            grouping: transactions.filter { $0.fixedCostID != nil },
            by: { $0.fixedCostID ?? UUID() }
        )
        var schedules: [UUID: InstallmentSchedule] = [:]
        var nextDates: [UUID: Date] = [:]
        var plans: [FixedCost] = []
        var active: [FixedCost] = []
        var paused: [FixedCost] = []
        var paidOff: [FixedCost] = []
        var monthly = Decimal.zero
        var yearly = Decimal.zero
        var open = Decimal.zero

        for cost in costs {
            let own = bookings[cost.id] ?? []
            let schedule = InstallmentSchedule(cost, transactions: own, calendar: calendar)
            schedules[cost.id] = schedule
            nextDates[cost.id] = cost.nextOpenDueDate(transactions: own, calendar: calendar)
            let isPaused = cost.isCurrentlyPaused(on: now, calendar: calendar)
            if !isPaused {
                monthly += cost.monthlyAmount(transactions: own)
                yearly += cost.yearlyAmount(transactions: own)
            }
            if schedule?.isPaidOff == true {
                paidOff.append(cost)
            } else if isPaused {
                paused.append(cost)
            } else if let schedule {
                plans.append(cost)
                open += schedule.open
            } else {
                active.append(cost)
            }
        }

        self.due = FixedCostScheduler.pendingManualBookings(
            fixedCosts: costs,
            transactions: transactions,
            through: now,
            calendar: calendar
        )
        self.plans = plans
        // By due date; without one last, in the usual order.
        self.active = active.enumerated().sorted { lhs, rhs in
            let left = nextDates[lhs.element.id] ?? .distantFuture
            let right = nextDates[rhs.element.id] ?? .distantFuture
            return left == right ? lhs.offset < rhs.offset : left < right
        }.map(\.element)
        self.paused = paused
        self.paidOff = paidOff
        self.monthly = monthly
        self.yearly = yearly
        self.openInPlans = open
        self.schedules = schedules
        self.nextDates = nextDates
    }

    func schedule(of cost: FixedCost) -> InstallmentSchedule? { schedules[cost.id] }
    func nextDate(of cost: FixedCost) -> Date? { nextDates[cost.id] }

    /// The next rate; for a paid off plan its total; else the amount.
    func amount(of cost: FixedCost) -> Decimal {
        guard let schedule = schedules[cost.id] else { return cost.amount }
        return schedule.upcoming.first?.amount ?? (schedule.isPaidOff ? schedule.total : cost.amount)
    }

    /// Day and month; the year only when the date is not in the current year.
    static func dateText(
        _ date: Date,
        now: Date = .now,
        calendar: Calendar = .autoupdatingCurrent
    ) -> String {
        if calendar.isDate(date, equalTo: now, toGranularity: .year) {
            return date.formatted(.dateTime.day().month())
        }
        return date.formatted(.dateTime.day().month().year())
    }

    static func isOverdue(
        _ date: Date,
        now: Date = .now,
        calendar: Calendar = .autoupdatingCurrent
    ) -> Bool {
        date < calendar.startOfDay(for: now)
    }
}
