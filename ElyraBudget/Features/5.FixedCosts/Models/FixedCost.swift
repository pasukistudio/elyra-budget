import Foundation
import SwiftData

@Model
final class FixedCost {
    var id: UUID = UUID()
    var title: String = ""
    var amount: Decimal = 0
    var frequencyRawValue: String = FixedCostFrequency.monthly.rawValue
    var scheduleRawValue: String = FixedCostSchedule.fixedDay.rawValue
    var anchorDate: Date = Date()
    /// Start date of the active configuration. Historical bookings before
    /// this date are never recalculated or rewritten.
    var configurationEffectiveDate: Date?
    var dayOfMonth: Int = 1
    var automaticBooking: Bool = true
    /// Sends a local reminder for manual bookings on the due date.
    var reminderEnabled: Bool = true
    var isPaused: Bool = false
    var pauseUntil: Date?
    var note: String = ""
    /// See `SkippedOccurrences`.
    var skippedOccurrences: String = ""
    /// Set for an installment plan: what is to be paid in all. `amount` is then
    /// the regular rate. See `InstallmentSchedule`.
    var installmentTotal: Decimal?
    /// Paid before the plan was entered here.
    var installmentPaidBeforeAmount: Decimal = 0
    var installmentPaidBeforeCount: Int = 0
    var budget: Budget?
    @Relationship(
        deleteRule: .nullify,
        inverse: \SavingsGoal.fixedCost
    )
    var savingsGoals: [SavingsGoal]? = []
    var activeSavingsGoal: SavingsGoal? { savingsGoals?.first { !$0.isArchived } }
    /// Optional until the user assigns the fixed cost to a budget group.
    var group: BudgetGroup?
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    init(
        title: String = "",
        amount: Decimal = 0,
        frequency: FixedCostFrequency = .monthly,
        schedule: FixedCostSchedule = .fixedDay,
        anchorDate: Date = .now,
        dayOfMonth: Int = 1,
        automaticBooking: Bool = true,
        reminderEnabled: Bool = true,
        budget: Budget? = nil,
        group: BudgetGroup? = nil
    ) {
        self.id = UUID()
        self.title = title
        self.amount = amount
        self.frequencyRawValue = frequency.rawValue
        self.scheduleRawValue = schedule.rawValue
        self.anchorDate = anchorDate
        self.configurationEffectiveDate = anchorDate
        self.dayOfMonth = min(max(dayOfMonth, 1), 31)
        self.automaticBooking = automaticBooking
        self.reminderEnabled = reminderEnabled
        self.budget = budget
        self.group = group
        self.createdAt = .now
        self.updatedAt = .now
    }

    var frequency: FixedCostFrequency {
        get { FixedCostFrequency(rawValue: frequencyRawValue) ?? .monthly }
        set { frequencyRawValue = newValue.rawValue }
    }

    var schedule: FixedCostSchedule {
        get { FixedCostSchedule(rawValue: scheduleRawValue) ?? .fixedDay }
        set { scheduleRawValue = newValue.rawValue }
    }

    /// Normalizes every recurrence to a comparable monthly amount.
    var monthlyEquivalent: Decimal {
        switch frequency {
        case .daily:
            return amount * 365 / 12
        case .weekly:
            return amount * 52 / 12
        case .monthly:
            return amount
        case .quarterly:
            return amount / 3
        case .halfYearly:
            return amount / 6
        case .yearly:
            return amount / 12
        }
    }

    func isActive(on date: Date, calendar: Calendar = .autoupdatingCurrent) -> Bool {
        guard isPaused else { return true }
        guard let pauseUntil else { return false }
        return calendar.startOfDay(for: date) > calendar.startOfDay(for: pauseUntil)
    }

    /// Whether the pause is still running. An expired pause counts as active.
    func isCurrentlyPaused(on date: Date = .now, calendar: Calendar = .autoupdatingCurrent) -> Bool {
        isPaused && !isActive(on: date, calendar: calendar)
    }

    /// The dates the fixed cost falls on from `startDate` through `endDate`,
    /// booked ones included; not those before the anchor or the start of the
    /// configuration, in a pause, or skipped.
    func occurrenceDates(
        from startDate: Date? = nil,
        through endDate: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> [Date] {
        let endOfDay = calendar.startOfDay(for: endDate)
        var occurrences: [Date] = []
        forEachScheduledOccurrence(from: startDate, through: endOfDay, calendar: calendar) { date in
            occurrences.append(date)
            return true
        }
        return occurrences
    }

    /// The first date on or after `date` that is due: not before the start of
    /// the configuration, not paused and not skipped. Booked ones count.
    func nextDueDate(
        after date: Date = .now,
        calendar: Calendar = .autoupdatingCurrent
    ) -> Date? {
        let target = calendar.startOfDay(for: date)
        var next: Date?
        forEachScheduledOccurrence(from: target, calendar: calendar) { date in
            next = date
            return false
        }
        return next
    }

    /// The earliest occurrence that is neither booked nor skipped. It lies in
    /// the past when a due date is still unbooked (overdue).
    func nextOpenDueDate(
        transactions: [Transaction],
        through horizon: Date? = nil,
        calendar: Calendar = .autoupdatingCurrent
    ) -> Date? {
        nextOpenDueDate(
            bookings: FixedCostBookings(transactions.filter { $0.fixedCostID == id }, calendar: calendar)
        )
    }

    func nextOpenDueDate(bookings: FixedCostBookings) -> Date? {
        if let plan = InstallmentSchedule(self, bookings: bookings) {
            return plan.upcoming.first?.date
        }
        var first: Date?
        forEachOpenOccurrence(booked: bookings.bookedMarkers(of: id), calendar: bookings.calendar) { date in
            first = date
            return false
        }
        return first
    }

    /// Walks the dates that are neither booked, skipped nor paused, soonest
    /// first, until `body` returns false.
    func forEachOpenOccurrence(
        booked: Set<String>,
        calendar: Calendar,
        _ body: (Date) -> Bool
    ) {
        forEachScheduledOccurrence(calendar: calendar) { date in
            guard !booked.contains(OccurrenceDay.marker(id: id, date: date, calendar: calendar)) else {
                return true
            }
            return body(date)
        }
    }

    /// Walks the dates the fixed cost falls on, soonest first, until `body`
    /// returns false. Booked dates are included; see `occurrenceDates`.
    private func forEachScheduledOccurrence(
        from startDate: Date? = nil,
        through endOfDay: Date? = nil,
        calendar: Calendar,
        _ body: (Date) -> Bool
    ) {
        // Paused without an end: there is no next date.
        guard !isPaused || pauseUntil != nil else { return }
        let configuredStart = configurationEffectiveDate ?? anchorDate
        let lowerBound = [anchorDate, configuredStart, startDate]
            .compactMap { $0 }
            .map { OccurrenceDay.start(of: $0, calendar: calendar) }
            .max() ?? OccurrenceDay.start(of: anchorDate, calendar: calendar)
        for occurrence in occurrences(calendar: calendar) {
            if let endOfDay, occurrence > endOfDay { return }
            guard occurrence >= lowerBound,
                  isActive(on: occurrence, calendar: calendar),
                  !SkippedOccurrences.contains(occurrence, in: skippedOccurrences, calendar: calendar)
            else { continue }
            if !body(occurrence) { return }
        }
    }

    private func occurrences(calendar: Calendar) -> RecurrenceCalendar.Occurrences {
        RecurrenceCalendar.Occurrences(
            anchorDate: anchorDate,
            frequency: frequency,
            schedule: schedule,
            dayOfMonth: dayOfMonth,
            calendar: calendar
        )
    }
}
