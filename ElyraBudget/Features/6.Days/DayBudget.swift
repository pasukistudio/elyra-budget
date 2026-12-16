import Foundation

/// The month seen day by day. Every rule of the daily budget lives here, used
/// by the day card, the calendar and the status card of the overview.
/// `shared-tests/daily-budget.json` holds the same cases for Android.
///
/// - The month's limit is `BudgetPlanFigures.monthlyLimit`.
/// - Reserved are the fixed costs of the month (booked ones, and in the running
///   and in later months also the open ones) and booked automatic savings.
///   Only what burdens a budget counts: not what a savings goal covers, and
///   nothing for budgets that leave fixed costs out.
/// - The daily budget is the rest of the limit, spread over the days of the
///   month, never below zero.
/// - A day is measured by everything else booked on it; refunds lower it.
struct DayBudget {
    struct Day: Equatable {
        /// Everything that burdens the budget on this day.
        var spent = Decimal.zero
        /// Without fixed costs and automatic savings.
        var variable = Decimal.zero
        var fixed = Decimal.zero
        var saving = Decimal.zero
        var income = Decimal.zero
        var bookingCount = 0
    }

    /// First day of the month.
    let month: Date
    let dayCount: Int
    let limit: Decimal
    let bookedFixed: Decimal
    /// Fixed costs of this month still to be booked.
    let openFixed: Decimal
    let savings: Decimal
    private let days: [Int: Day]
    private let calendar: Calendar

    var fixed: Decimal { bookedFixed + openFixed }
    var reserved: Decimal { fixed + savings }
    var variable: Decimal { days.values.reduce(.zero) { $0 + $1.variable } }
    /// What `perRemainingDay` spreads over the days still to come.
    var freeForRemainingDays: Decimal { limit - reserved - variable }

    var allowance: Decimal {
        BudgetShare.perDay(of: limit - reserved, over: dayCount, limit: limit)
    }

    /// `transactions`, `fixedCosts` and `savingsGoals` may hold other areas
    /// too; `inArea` picks the ones that belong to the limit.
    init(
        month date: Date,
        now: Date = .now,
        limit: Decimal,
        transactions: [Transaction],
        fixedCosts: [FixedCost],
        savingsGoals: [SavingsGoal],
        inArea: (BudgetGroup?) -> Bool,
        calendar: Calendar = .autoupdatingCurrent
    ) {
        let interval = calendar.dateInterval(of: .month, for: date)
            ?? DateInterval(start: date, duration: 0)
        var days: [Int: Day] = [:]
        var bookedFixed = Decimal.zero
        var savings = Decimal.zero

        for transaction in transactions
        where calendar.isDate(transaction.date, equalTo: interval.start, toGranularity: .month)
            && inArea(transaction.effectiveGroup) {
            let number = calendar.component(.day, from: transaction.date)
            var day = days[number] ?? Day()
            let impact = transaction.budget?.budgetImpact(for: transaction) ?? transaction.budgetImpact
            day.bookingCount += 1
            day.spent += impact
            if transaction.type == .income {
                day.income += abs(transaction.amount)
            }
            if transaction.fixedCostID != nil {
                day.fixed += impact
                bookedFixed += impact
            } else if transaction.savingsGoalID != nil, transaction.savingsGoalOccurrenceDate != nil {
                // Booked by the savings plan; a deposit by hand is everyday money.
                day.saving += impact
                savings += impact
            } else {
                day.variable += impact
            }
            days[number] = day
        }

        // Past months only count what was booked.
        let isPast = interval.end <= (calendar.dateInterval(of: .month, for: now)?.start ?? now)

        self.month = interval.start
        self.dayCount = calendar.range(of: .day, in: .month, for: interval.start)?.count ?? 30
        self.limit = limit
        self.bookedFixed = bookedFixed
        self.openFixed = isPast ? 0 : Self.openFixedCosts(
            interval: interval,
            transactions: transactions,
            fixedCosts: fixedCosts.filter { inArea($0.group ?? $0.budget?.group) },
            savingsGoals: savingsGoals,
            calendar: calendar
        )
        self.savings = savings
        self.days = days
        self.calendar = calendar
    }

    /// The fixed costs of the month that are not booked yet, less what a
    /// savings goal will cover.
    private static func openFixedCosts(
        interval: DateInterval,
        transactions: [Transaction],
        fixedCosts: [FixedCost],
        savingsGoals: [SavingsGoal],
        calendar: Calendar
    ) -> Decimal {
        let bookings = Dictionary(
            grouping: transactions.filter { $0.fixedCostID != nil },
            by: { $0.fixedCostID ?? UUID() }
        )
        var total = Decimal.zero
        for cost in fixedCosts {
            guard cost.budget?.includesFixedCosts ?? true else { continue }
            let own = bookings[cost.id] ?? []
            let booked = Set(own.compactMap { booking in
                booking.fixedCostOccurrenceDate.map {
                    FixedCostScheduler.marker(for: cost.id, date: $0, calendar: calendar)
                }
            })
            let goal = savingsGoals.first { !$0.isArchived && $0.type == .goal && $0.fixedCost === cost }
            var used = Decimal.zero
            let payments = cost.plannedPayments(
                from: interval.start,
                through: interval.end.addingTimeInterval(-1),
                transactions: own,
                calendar: calendar
            )
            for payment in payments
            where !booked.contains(FixedCostScheduler.marker(for: cost.id, date: payment.date, calendar: calendar)) {
                let saved = (goal?.savedAmount(asOf: payment.date) ?? 0) - used
                let covered = min(max(saved, 0), payment.amount)
                used += covered
                total += payment.amount - covered
            }
        }
        return total
    }

    /// The day of this month with that number; empty without bookings.
    func day(_ number: Int) -> Day {
        days[number] ?? Day()
    }

    /// The figures of a date; empty for a date of another month.
    func day(of date: Date) -> Day {
        guard contains(date) else { return Day() }
        return day(calendar.component(.day, from: date))
    }

    func contains(_ date: Date) -> Bool {
        calendar.isDate(date, equalTo: month, toGranularity: .month)
    }

    /// What is left for each remaining day, today included. `nil` outside the
    /// running month and without a limit.
    func perRemainingDay(today: Date = .now) -> Decimal? {
        guard limit > 0, contains(today) else { return nil }
        let remaining = dayCount - calendar.component(.day, from: today) + 1
        return BudgetShare.perDay(of: freeForRemainingDays, over: remaining, limit: limit)
    }

    /// How a day stands against the daily budget, with the thresholds of the
    /// area.
    static func status(
        variable: Decimal,
        allowance: Decimal,
        limit: Decimal,
        greenPercent: Int,
        orangePercent: Int
    ) -> MonthlyBudgetStatus {
        guard limit > 0 else { return .noLimit }
        // The fixed costs fill the whole month: any spending is too much.
        guard allowance > 0 else { return variable > 0 ? .exceeded : .green }
        return .resolve(
            used: variable,
            limit: allowance,
            greenPercent: greenPercent,
            orangePercent: orangePercent
        )
    }

    /// The date a new booking gets when it is added while looking at `month`:
    /// now in the running month, else the last day of a past month or the
    /// first of a coming one.
    static func bookingDate(inMonth month: Date, now: Date = .now, calendar: Calendar = .autoupdatingCurrent) -> Date {
        guard let interval = calendar.dateInterval(of: .month, for: month), !interval.contains(now) else { return now }
        let day = now < interval.start
            ? interval.start
            : calendar.date(byAdding: .day, value: -1, to: interval.end) ?? interval.start
        return bookingDate(on: day, now: now, calendar: calendar)
    }

    /// The date a new booking gets when `day` is chosen: that day at the
    /// current time.
    static func bookingDate(on day: Date, now: Date = .now, calendar: Calendar = .autoupdatingCurrent) -> Date {
        let time = calendar.dateComponents([.hour, .minute, .second], from: now)
        return calendar.date(
            bySettingHour: time.hour ?? 12,
            minute: time.minute ?? 0,
            second: time.second ?? 0,
            of: day
        ) ?? day
    }
}

extension DayBudget {
    /// What the ring of a day shows: the share of the daily budget, or, far
    /// over it, the amount above.
    struct Ring: Equatable {
        /// 1 is the whole daily budget.
        let share: Double
        /// Set above 200 %, and for spending without any daily budget.
        let amountOver: Decimal?

        init(variable: Decimal, allowance: Decimal) {
            if allowance > 0 {
                share = max(NSDecimalNumber(decimal: variable / allowance).doubleValue, 0)
                amountOver = variable > allowance * 2 ? variable - allowance : nil
            } else {
                share = variable > 0 ? 1 : 0
                amountOver = variable > 0 ? variable - allowance : nil
            }
        }
    }
}
