import Foundation
import SwiftData

@Model
final class SavingsGoal {
    var id: UUID = UUID()
    var name: String = ""
    var typeRawValue: String = SavingsGoalType.goal.rawValue
    var targetAmount: Decimal?
    /// Optional date by which a goal should be completed.
    var targetDate: Date?
    var contributionAmount: Decimal = 0
    var frequencyRawValue: String = SavingsFrequency.monthly.rawValue
    var scheduleRawValue: String = SavingsSchedule.fixedDay.rawValue
    var anchorDate: Date = Date()
    var dayOfMonth: Int = 1
    var automaticBooking: Bool = false
    var note: String = ""
    /// See `SkippedOccurrences`.
    var skippedOccurrences: String = ""
    var iconName: String = "banknote"
    var iconColorHex: String = "#34C759"
    var sortOrder: Int = 0
    var isArchived: Bool = false
    /// Optional until the user assigns the savings item to a budget group.
    var group: BudgetGroup?
    var budget: Budget?
    var fixedCost: FixedCost?

    @Relationship(
        deleteRule: .cascade,
        inverse: \SavingsContribution.goal
    )
    var contributions: [SavingsContribution]? = []

    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    init(
        name: String = "",
        type: SavingsGoalType = .goal,
        targetAmount: Decimal? = nil,
        targetDate: Date? = nil,
        contributionAmount: Decimal = 0,
        frequency: SavingsFrequency = .monthly,
        schedule: SavingsSchedule = .fixedDay,
        anchorDate: Date = .now,
        automaticBooking: Bool = false,
        budget: Budget? = nil,
        fixedCost: FixedCost? = nil,
        group: BudgetGroup? = nil
    ) {
        self.id = UUID()
        self.name = name
        self.typeRawValue = type.rawValue
        self.targetAmount = targetAmount
        self.targetDate = targetDate
        self.contributionAmount = contributionAmount
        self.frequencyRawValue = frequency.rawValue
        self.scheduleRawValue = schedule.rawValue
        self.anchorDate = anchorDate
        self.dayOfMonth = min(max(Calendar.current.component(.day, from: anchorDate), 1), 31)
        self.automaticBooking = automaticBooking
        self.budget = budget
        self.fixedCost = fixedCost
        self.group = group
        self.createdAt = .now
        self.updatedAt = .now
    }

    var type: SavingsGoalType {
        get { SavingsGoalType(rawValue: typeRawValue) ?? .goal }
        set { typeRawValue = newValue.rawValue }
    }

    var frequency: SavingsFrequency {
        get { SavingsFrequency(rawValue: frequencyRawValue) ?? .monthly }
        set { frequencyRawValue = newValue.rawValue }
    }

    var schedule: SavingsSchedule {
        get { SavingsSchedule(rawValue: scheduleRawValue) ?? .fixedDay }
        set { scheduleRawValue = newValue.rawValue }
    }

    var savedAmount: Decimal {
        savedAmount(asOf: .distantFuture)
    }

    func savedAmount(
        asOf date: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> Decimal {
        let endOfDay = calendar.dateInterval(of: .day, for: date)?.end
            .addingTimeInterval(-1) ?? date
        return (contributions ?? [])
            .filter { $0.date <= endOfDay }
            .reduce(.zero) { $0 + $1.amount }
    }

    /// What a fixed cost due on `date` can take: what was saved by then, but
    /// not what has been paid out since. Booked late, it would otherwise take
    /// the same money twice.
    func availableAmount(on date: Date, calendar: Calendar = .autoupdatingCurrent) -> Decimal {
        max(min(savedAmount(asOf: date, calendar: calendar), savedAmount), 0)
    }

    var remainingAmount: Decimal? {
        guard let targetAmount, targetAmount > 0 else { return nil }
        return max(targetAmount - savedAmount, 0)
    }

    var progress: Double {
        guard let targetAmount, targetAmount > 0 else { return 0 }
        return NSDecimalNumber(decimal: savedAmount / targetAmount).doubleValue
    }

    var visualProgress: Double { min(max(progress, 0), 1) }

    var isCompleted: Bool {
        guard let targetAmount, targetAmount > 0 else { return false }
        return savedAmount >= targetAmount
    }

    /// The dates of the plan from its anchor through `endDate`. Skipped and
    /// booked ones are included; see `openOccurrenceDates`.
    func occurrenceDates(
        through endDate: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> [Date] {
        let endOfDay = calendar.startOfDay(for: endDate)
        let start = OccurrenceDay.start(of: anchorDate, calendar: calendar)
        return occurrences(calendar: calendar)
            .prefix { $0 <= endOfDay }
            .filter { $0 >= start }
    }

    /// The dates through `endDate` that are neither skipped nor booked, nor
    /// passed while the goal was full. `asOf` is today for a look ahead.
    func openOccurrenceDates(
        through endDate: Date,
        asOf today: Date? = nil,
        calendar: Calendar = .autoupdatingCurrent,
        isBooked: (Date) -> Bool
    ) -> [Date] {
        let resume = resumeDate(asOf: today ?? endDate, calendar: calendar)
        return occurrenceDates(through: endDate, calendar: calendar).filter {
            if let resume, $0 < resume { return false }
            return !isBooked($0) && !SkippedOccurrences.contains($0, in: skippedOccurrences, calendar: calendar)
        }
    }

    /// Dates before this one are never booked any more, because the goal was
    /// full after them: today while it is full, else the day it last fell
    /// below the target. Nil if it was never full.
    func resumeDate(asOf date: Date, calendar: Calendar = .autoupdatingCurrent) -> Date? {
        guard type == .goal, let targetAmount, targetAmount > 0 else { return nil }
        let today = calendar.startOfDay(for: date)
        let days = Dictionary(grouping: (contributions ?? []).filter { !$0.isDeleted }) {
            calendar.startOfDay(for: $0.localDate(in: calendar))
        }
        var saved = Decimal.zero
        var isFull = false
        var resume: Date?
        for day in days.keys.sorted() where day <= today {
            saved += days[day, default: []].reduce(.zero) { $0 + $1.amount }
            if isFull && saved < targetAmount { resume = day }
            isFull = saved >= targetAmount
        }
        return isFull ? today : resume
    }

    /// Writes down the dates `resumeDate` rules out. Call it before the target
    /// or the savings history changes: afterwards they could look open again.
    func skipPassedOccurrences(asOf date: Date = .now, calendar: Calendar = .autoupdatingCurrent) {
        guard let resume = resumeDate(asOf: date, calendar: calendar) else { return }
        let booked = Set(
            (contributions ?? []).filter { $0.amount > 0 }.compactMap { contribution in
                contribution.occurrenceDate.map { OccurrenceDay.start(of: $0, calendar: calendar) }
            }
        )
        var skipped = skippedOccurrences
        for occurrence in occurrenceDates(through: resume, calendar: calendar)
        where occurrence < resume && !booked.contains(occurrence) {
            skipped = SkippedOccurrences.adding(occurrence, to: skipped, calendar: calendar)
        }
        guard skipped != skippedOccurrences else { return }
        skippedOccurrences = skipped
        updatedAt = .now
    }

    func occurrences(calendar: Calendar) -> RecurrenceCalendar.Occurrences {
        RecurrenceCalendar.Occurrences(
            anchorDate: anchorDate,
            frequency: frequency,
            schedule: schedule,
            dayOfMonth: dayOfMonth,
            calendar: calendar
        )
    }
}
