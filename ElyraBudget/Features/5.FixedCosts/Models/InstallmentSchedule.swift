import Foundation

/// One payment of a fixed cost that is still to be booked.
struct PlannedPayment: Equatable {
    let date: Date
    let amount: Decimal
}

/// What is left of an installment plan: a fixed cost with a total amount.
/// Nothing of it is stored. It follows from the total, what was paid before
/// the plan was entered, and the bookings that point to the plan, so a deleted
/// or changed booking counts at once and on every device.
struct InstallmentSchedule {
    let total: Decimal
    /// Paid before the plan was entered plus every booked expense of the plan,
    /// rates and special payments alike.
    let paid: Decimal
    /// Booked rates plus the rates paid before. Special payments are no rate.
    let paidCount: Int
    /// What the booked rates add up to, and how many there are.
    let bookedCount: Int
    let bookedAmount: Decimal
    let specialAmount: Decimal
    /// The rates still to be booked, soonest first, overdue ones included. The
    /// last one is only what is left. Empty when the plan is paid off, and
    /// while it is paused without an end.
    let upcoming: [PlannedPayment]

    var open: Decimal { max(total - paid, 0) }
    /// More than the total, for example after two devices booked offline.
    var overpaid: Decimal { max(paid - total, 0) }
    var isPaidOff: Bool { open == 0 }
    /// Day of the last rate. `nil` when there is none to predict.
    var endDate: Date? { upcoming.last?.date }
    /// Rates in all, or `nil` while no end can be predicted.
    var totalCount: Int? {
        isPaidOff || !upcoming.isEmpty ? paidCount + upcoming.count : nil
    }

    /// `nil` for a fixed cost without a total. `additionalPayment` shows what a
    /// special payment would change.
    init?(
        _ fixedCost: FixedCost,
        transactions: [Transaction],
        additionalPayment: Decimal = 0,
        calendar: Calendar = .autoupdatingCurrent
    ) {
        guard fixedCost.installmentTotal != nil else { return nil }
        self.init(
            fixedCost,
            bookings: FixedCostBookings(
                transactions.filter { $0.fixedCostID == fixedCost.id },
                calendar: calendar
            ),
            additionalPayment: additionalPayment
        )
    }

    init?(
        _ fixedCost: FixedCost,
        bookings allBookings: FixedCostBookings,
        additionalPayment: Decimal = 0
    ) {
        guard let total = fixedCost.installmentTotal else { return nil }
        let calendar = allBookings.calendar
        let bookings = allBookings.transactions(of: fixedCost.id)
        let paid = bookings
            .filter { $0.type == .expense }
            .reduce(fixedCost.installmentPaidBeforeAmount + additionalPayment) { $0 + abs($1.amount) }
        let booked = allBookings.bookedMarkers(of: fixedCost.id)

        var upcoming: [PlannedPayment] = []
        var remaining = max(total - paid, 0)
        if remaining > 0, fixedCost.amount > 0 {
            fixedCost.forEachOpenOccurrence(booked: booked, calendar: calendar) { date in
                let amount = min(fixedCost.amount, remaining)
                upcoming.append(PlannedPayment(date: date, amount: amount))
                remaining -= amount
                return remaining > 0
            }
        }

        let expenses = bookings.filter { $0.type == .expense }
        let rates = expenses.filter { $0.fixedCostOccurrenceDate != nil }

        self.total = total
        self.paid = paid
        self.paidCount = fixedCost.installmentPaidBeforeCount + rates.count
        self.bookedCount = rates.count
        self.bookedAmount = rates.reduce(0) { $0 + abs($1.amount) }
        self.specialAmount = expenses
            .filter { $0.fixedCostOccurrenceDate == nil }
            .reduce(0) { $0 + abs($1.amount) }
        self.upcoming = upcoming
    }

    /// The rate when the number of rates is given: rounded up to cents, so the
    /// last rate is the smaller one and there is never one rate more.
    static func rate(total: Decimal, count: Int) -> Decimal {
        guard count > 0, total > 0 else { return 0 }
        var exact = total / Decimal(count)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &exact, 2, .up)
        return rounded
    }
}

extension FixedCost {
    var isInstallment: Bool { installmentTotal != nil }

    /// The payments from `startDate` through `endDate` with their amounts. A
    /// fixed cost repeats without end and lists booked dates too; an
    /// installment plan lists only what is still open and ends when paid.
    func plannedPayments(
        from startDate: Date? = nil,
        through endDate: Date,
        transactions: [Transaction],
        calendar: Calendar = .autoupdatingCurrent
    ) -> [PlannedPayment] {
        guard isInstallment else {
            return occurrenceDates(from: startDate, through: endDate, calendar: calendar)
                .map { PlannedPayment(date: $0, amount: amount) }
        }
        return plannedPayments(
            from: startDate,
            through: endDate,
            bookings: FixedCostBookings(
                transactions.filter { $0.fixedCostID == id },
                calendar: calendar
            )
        )
    }

    func plannedPayments(
        from startDate: Date? = nil,
        through endDate: Date,
        bookings: FixedCostBookings
    ) -> [PlannedPayment] {
        let calendar = bookings.calendar
        guard let plan = InstallmentSchedule(self, bookings: bookings) else {
            return occurrenceDates(from: startDate, through: endDate, calendar: calendar)
                .map { PlannedPayment(date: $0, amount: amount) }
        }
        let first = startDate.map { calendar.startOfDay(for: $0) }
        let last = calendar.startOfDay(for: endDate)
        return plan.upcoming.filter { payment in
            payment.date <= last && first.map { payment.date >= $0 } ?? true
        }
    }

    /// `plannedPayments` without the booked ones: what is still to be booked.
    /// Skipped dates are never planned.
    func openPayments(
        from startDate: Date? = nil,
        through endDate: Date,
        bookings: FixedCostBookings
    ) -> [PlannedPayment] {
        plannedPayments(from: startDate, through: endDate, bookings: bookings)
            .filter { !bookings.isBooked(id, on: $0.date) }
    }

    /// `monthlyEquivalent`, but nothing for a paid off installment plan and
    /// never more than what is left of it.
    func monthlyAmount(transactions: [Transaction]) -> Decimal {
        guard let plan = InstallmentSchedule(self, transactions: transactions) else {
            return monthlyEquivalent
        }
        return min(monthlyEquivalent, plan.open)
    }

    /// What the next twelve months take: for an installment plan at most what
    /// is left of it.
    func yearlyAmount(transactions: [Transaction]) -> Decimal {
        guard let plan = InstallmentSchedule(self, transactions: transactions) else {
            return monthlyEquivalent * 12
        }
        return min(monthlyEquivalent * 12, plan.open)
    }
}
