import Foundation

/// How often a recurring item (fixed cost or savings plan) repeats.
enum RecurrenceFrequency: String, CaseIterable, Codable, Identifiable {
    case daily
    case weekly
    case monthly
    case quarterly
    case halfYearly
    case yearly

    var id: Self { self }

    var title: String {
        switch self {
        case .daily: String(localized: "Täglich")
        case .weekly: String(localized: "Wöchentlich")
        case .monthly: String(localized: "Monatlich")
        case .quarterly: String(localized: "Vierteljährlich")
        case .halfYearly: String(localized: "Halbjährlich")
        case .yearly: String(localized: "Jährlich")
        }
    }

    var automaticTitle: String {
        switch self {
        case .daily: String(localized: "Automatisch täglich")
        case .weekly: String(localized: "Automatisch wöchentlich")
        case .monthly: String(localized: "Automatisch monatlich")
        case .quarterly: String(localized: "Automatisch vierteljährlich")
        case .halfYearly: String(localized: "Automatisch halbjährlich")
        case .yearly: String(localized: "Automatisch jährlich")
        }
    }

    /// Number of months between two occurrences, or `nil` for day based rules.
    var months: Int? {
        switch self {
        case .monthly: 1
        case .quarterly: 3
        case .halfYearly: 6
        case .yearly: 12
        case .daily, .weekly: nil
        }
    }
}

/// Which day of the month a month based recurrence falls on.
enum RecurrenceSchedule: String, CaseIterable, Codable, Identifiable {
    case fixedDay
    case firstDayOfMonth
    case middleOfMonth
    case lastDayOfMonth

    var id: Self { self }

    var title: String {
        switch self {
        case .fixedDay: String(localized: "Festes Datum")
        case .firstDayOfMonth: String(localized: "Erster Tag des Monats")
        case .middleOfMonth: String(localized: "Mitte des Monats")
        case .lastDayOfMonth: String(localized: "Letzter Tag des Monats")
        }
    }
}

// Fixed costs and savings plans share one recurrence model. The aliases keep
// the existing names; the raw values are persisted and must not change.
typealias FixedCostFrequency = RecurrenceFrequency
typealias SavingsFrequency = RecurrenceFrequency
typealias FixedCostSchedule = RecurrenceSchedule
typealias SavingsSchedule = RecurrenceSchedule

/// Date arithmetic shared by `FixedCost` and `SavingsGoal`.
enum RecurrenceCalendar {
    static func firstOccurrence(
        anchorDate: Date,
        frequency: RecurrenceFrequency,
        schedule: RecurrenceSchedule,
        dayOfMonth: Int,
        calendar: Calendar
    ) -> Date {
        // The anchor is the midnight of the day it was set in. Read in another
        // zone it can fall on the evening before; that would move a weekly
        // plan to another weekday.
        let anchorDay = OccurrenceDay.start(of: anchorDate, calendar: calendar)
        guard frequency.months != nil else {
            return anchorDay
        }
        return scheduledDate(
            in: anchorDay,
            schedule: schedule,
            dayOfMonth: dayOfMonth,
            calendar: calendar
        ) ?? anchorDay
    }

    static func nextOccurrence(
        after date: Date,
        frequency: RecurrenceFrequency,
        schedule: RecurrenceSchedule,
        dayOfMonth: Int,
        calendar: Calendar
    ) -> Date? {
        switch frequency {
        case .daily:
            return calendar.date(byAdding: .day, value: 1, to: date)
        case .weekly:
            return calendar.date(byAdding: .day, value: 7, to: date)
        case .monthly, .quarterly, .halfYearly, .yearly:
            guard let months = frequency.months,
                  let nextMonth = calendar.date(byAdding: .month, value: months, to: date)
            else { return nil }
            return scheduledDate(
                in: nextMonth,
                schedule: schedule,
                dayOfMonth: dayOfMonth,
                calendar: calendar
            )
        }
    }

    static func scheduledDate(
        in date: Date,
        schedule: RecurrenceSchedule,
        dayOfMonth: Int,
        calendar: Calendar
    ) -> Date? {
        guard let interval = calendar.dateInterval(of: .month, for: date) else { return nil }
        let start = interval.start
        let day: Int
        switch schedule {
        case .firstDayOfMonth:
            day = 1
        case .middleOfMonth:
            day = 15
        case .lastDayOfMonth:
            day = calendar.component(.day, from: interval.end.addingTimeInterval(-1))
        case .fixedDay:
            day = min(
                max(dayOfMonth, 1),
                calendar.range(of: .day, in: .month, for: start)?.count ?? dayOfMonth
            )
        }
        return calendar.date(bySetting: .day, value: day, of: start)
    }
}

extension RecurrenceCalendar {
    /// The dates of one rule, soonest first, starting with the first one the
    /// rule yields for its anchor. Every loop over the dates of a fixed cost or
    /// a savings plan walks this sequence and filters it; it stops after
    /// `limit` dates.
    struct Occurrences: Sequence, IteratorProtocol {
        static let limit = 5000

        private let frequency: RecurrenceFrequency
        private let schedule: RecurrenceSchedule
        private let dayOfMonth: Int
        private let calendar: Calendar
        private var upcoming: Date?
        private var remaining = Occurrences.limit

        init(
            anchorDate: Date,
            frequency: RecurrenceFrequency,
            schedule: RecurrenceSchedule,
            dayOfMonth: Int,
            calendar: Calendar
        ) {
            self.frequency = frequency
            self.schedule = schedule
            self.dayOfMonth = dayOfMonth
            self.calendar = calendar
            self.upcoming = RecurrenceCalendar.firstOccurrence(
                anchorDate: anchorDate,
                frequency: frequency,
                schedule: schedule,
                dayOfMonth: dayOfMonth,
                calendar: calendar
            )
        }

        mutating func next() -> Date? {
            guard remaining > 0, let current = upcoming else { return nil }
            remaining -= 1
            upcoming = RecurrenceCalendar.nextOccurrence(
                after: current,
                frequency: frequency,
                schedule: schedule,
                dayOfMonth: dayOfMonth,
                calendar: calendar
            )
            return current
        }
    }
}
