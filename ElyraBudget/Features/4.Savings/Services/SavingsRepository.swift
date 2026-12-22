import Foundation
import SwiftData

/// The values a user can edit on a savings goal or reserve.
struct SavingsGoalDraft {
    var name: String
    var type: SavingsGoalType
    var iconName: String
    var iconColorHex: String
    var targetAmount: Decimal?
    var targetDate: Date?
    var contributionAmount: Decimal?
    var frequency: SavingsFrequency
    var schedule: SavingsSchedule
    var anchorDate: Date
    var automaticBooking: Bool
    var note: String
    var budget: Budget?
    var fixedCost: FixedCost?
    var group: BudgetGroup?
}

/// A manual deposit into or withdrawal from a savings goal.
struct SavingsContributionDraft {
    var amount: Decimal
    var isDeposit: Bool
    var date: Date
    var note: String
    var budget: Budget?
    var group: BudgetGroup?
}

/// All writes to savings goals. Views depend on this instead of
/// `ModelContext` so the storage behind it can be replaced later.
@MainActor
protocol SavingsRepository {
    /// Creates a goal, or updates `existing`.
    @discardableResult
    func save(_ draft: SavingsGoalDraft, to existing: SavingsGoal?) throws -> SavingsGoal
    /// Stores the position of each goal in `goals` as its sort order.
    func reorder(_ goals: [SavingsGoal]) throws
    func setArchived(_ isArchived: Bool, for goal: SavingsGoal) throws
    /// Goals without a target amount are reserves.
    func migrateLegacyGoals(_ goals: [SavingsGoal]) throws
    /// Deletes the goal and its contributions; transactions stay.
    func delete(_ goal: SavingsGoal) throws
    /// Books the contribution together with its matching transaction.
    func add(_ draft: SavingsContributionDraft, to goal: SavingsGoal) throws
    func processAutomaticBookings(for goal: SavingsGoal, transactions: [Transaction]) throws
}

@MainActor
struct SwiftDataSavingsRepository: SavingsRepository {
    let modelContext: ModelContext
    var calendar: Calendar = .autoupdatingCurrent

    /// The day of the month a plan books on. It follows the start date the
    /// person picked. A plan on the 31st can have its start date moved to the
    /// 28th of a short month; saving the plan unchanged must not turn that
    /// into the day of the plan.
    nonisolated static func dayOfMonth(
        storedDay: Int?,
        storedAnchor: Date?,
        draftAnchor: Date,
        calendar: Calendar
    ) -> Int {
        let wanted = OccurrenceDay.components(for: draftAnchor, calendar: calendar)
        if let storedDay, let storedAnchor,
           OccurrenceDay.components(for: storedAnchor, calendar: calendar) == wanted {
            return storedDay
        }
        return min(max(wanted.day, 1), 31)
    }

    @discardableResult
    func save(_ draft: SavingsGoalDraft, to existing: SavingsGoal?) throws -> SavingsGoal {
        // Checked before anything is changed.
        try BudgetGroup.requireSameCurrency(from: existing?.group, to: draft.group)
        let value = existing ?? SavingsGoal()
        let isGoal = draft.type == .goal
        // A higher target must not bring back the dates passed while the goal
        // was full.
        if isGoal, Self.cents(abs(draft.targetAmount ?? 0)) > value.targetAmount ?? 0 {
            value.skipPassedOccurrences(calendar: calendar)
        }
        // Switching the automation on saves from now on, not for the time before.
        let switchedOn = existing?.automaticBooking == false && draft.automaticBooking
        value.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        value.type = draft.type
        value.iconName = draft.iconName
        value.iconColorHex = draft.iconColorHex
        value.targetAmount = isGoal ? Self.cents(abs(draft.targetAmount ?? 0)) : nil
        value.targetDate = isGoal ? draft.targetDate.map { calendar.startOfDay(for: $0) } : nil
        value.contributionAmount = Self.cents(abs(draft.contributionAmount ?? 0))
        // The anchor is compared as a day, so saving after a trip to another
        // zone changes nothing and keeps the stored instant (see `OccurrenceDay`).
        let draftAnchor = OccurrenceDay.start(of: draft.anchorDate, calendar: calendar)
        let newAnchor: Date = {
            guard existing != nil else { return draftAnchor }
            let current = OccurrenceDay.components(for: value.anchorDate, calendar: calendar)
            let wanted = OccurrenceDay.components(for: draftAnchor, calendar: calendar)
            return current == wanted ? value.anchorDate : draftAnchor
        }()
        var newDayOfMonth = Self.dayOfMonth(
            storedDay: existing?.dayOfMonth,
            storedAnchor: existing?.anchorDate,
            draftAnchor: draft.anchorDate,
            calendar: calendar
        )
        // The start the editor suggests on switching on can fall on the last
        // day of a short month; that keeps the day of the plan.
        if switchedOn, let existing, draftAnchor == Self.nextAnchor(
            from: OccurrenceDay.start(of: existing.anchorDate, calendar: calendar),
            frequency: draft.frequency,
            schedule: draft.schedule,
            dayOfMonth: existing.dayOfMonth,
            calendar: calendar
        ) {
            newDayOfMonth = existing.dayOfMonth
        }
        // Changing the rhythm of an existing plan must not book the past
        // again: continue from today instead.
        let rhythmChanged = existing != nil && (
            value.frequency != draft.frequency
                || value.schedule != draft.schedule
                || value.dayOfMonth != newDayOfMonth
                || value.anchorDate != newAnchor
        )
        value.frequency = draft.frequency
        value.schedule = draft.schedule
        value.dayOfMonth = newDayOfMonth
        value.anchorDate = rhythmChanged || switchedOn ? nextAnchor(for: value, from: newAnchor) : newAnchor
        value.automaticBooking = draft.automaticBooking
        value.note = draft.note
        value.budget = draft.budget
        value.fixedCost = isGoal ? draft.fixedCost : nil
        value.group = draft.group
        value.updatedAt = .now
        if existing == nil { modelContext.insert(value) }
        try modelContext.saveOrRollback()
        return value
    }

    /// Amounts are stored with at most two decimal places.
    static func cents(_ amount: Decimal) -> Decimal {
        var value = amount
        var rounded = Decimal.zero
        NSDecimalRound(&rounded, &value, 2, .plain)
        return rounded
    }

    func reorder(_ goals: [SavingsGoal]) throws {
        for (index, goal) in goals.enumerated() {
            goal.sortOrder = index
            goal.updatedAt = .now
        }
        try modelContext.saveOrRollback()
    }

    func setArchived(_ isArchived: Bool, for goal: SavingsGoal) throws {
        // Restoring must not book the paused time again: continue from today.
        if goal.isArchived && !isArchived {
            goal.anchorDate = nextAnchor(for: goal, from: goal.anchorDate)
        }
        goal.isArchived = isArchived
        goal.updatedAt = .now
        try modelContext.saveOrRollback()
    }

    func migrateLegacyGoals(_ goals: [SavingsGoal]) throws {
        let legacyGoals = goals.filter { $0.type == .goal && $0.targetAmount == nil }
        guard !legacyGoals.isEmpty else { return }
        for goal in legacyGoals {
            goal.type = .reserve
            goal.updatedAt = .now
        }
        try modelContext.saveOrRollback()
    }

    func delete(_ goal: SavingsGoal) throws {
        do {
            try SavingsGoalDeletionService.detachTransactions(for: goal, modelContext: modelContext)
        } catch {
            modelContext.rollback()
            throw error
        }
        modelContext.delete(goal)
        try modelContext.saveOrRollback()
    }

    func add(_ draft: SavingsContributionDraft, to goal: SavingsGoal) throws {
        goal.skipPassedOccurrences(calendar: calendar)
        if goal.group == nil {
            goal.group = draft.group
        }
        let contribution = SavingsContribution(
            amount: draft.isDeposit ? draft.amount : -draft.amount,
            date: draft.date,
            note: draft.note,
            goal: goal
        )
        let transaction = Transaction(
            title: goal.name,
            amount: draft.amount,
            date: draft.date,
            note: draft.note.isEmpty ? goal.note : draft.note,
            // A withdrawal returns money from the savings pot to the chosen
            // budget. Recording it as a refund prevents it from being counted
            // as a second expense after the original deposit.
            type: draft.isDeposit ? .expense : .refund,
            budget: draft.budget,
            group: draft.group
        )
        transaction.savingsGoalID = goal.id
        transaction.savingsContributionID = contribution.id
        contribution.transactionID = transaction.id
        modelContext.insert(contribution)
        modelContext.insert(transaction)
        try modelContext.saveOrRollback()
    }

    func processAutomaticBookings(for goal: SavingsGoal, transactions: [Transaction]) throws {
        try SavingsGoalScheduler.processAutomaticBookings(
            goals: [goal],
            transactions: transactions,
            modelContext: modelContext
        )
    }

    private func nextAnchor(for goal: SavingsGoal, from anchor: Date) -> Date {
        Self.nextAnchor(
            from: anchor,
            frequency: goal.frequency,
            schedule: goal.schedule,
            dayOfMonth: goal.dayOfMonth,
            calendar: calendar
        )
    }

    /// The first scheduled date on or after today (and after `anchor`), so a
    /// changed plan continues from the next due date without backdating.
    nonisolated static func nextAnchor(
        from anchor: Date,
        frequency: SavingsFrequency,
        schedule: SavingsSchedule,
        dayOfMonth: Int,
        calendar: Calendar = .autoupdatingCurrent
    ) -> Date {
        let lowerBound = max(calendar.startOfDay(for: anchor), calendar.startOfDay(for: .now))
        let dates = RecurrenceCalendar.Occurrences(
            anchorDate: anchor,
            frequency: frequency,
            schedule: schedule,
            dayOfMonth: dayOfMonth,
            calendar: calendar
        )
        return dates.first { $0 >= lowerBound } ?? lowerBound
    }

}
