import Foundation
import SwiftData

enum SavingsGoalScheduler {
    static func processAutomaticBookings(
        goals: [SavingsGoal],
        transactions: [Transaction],
        modelContext: ModelContext,
        through date: Date = .now,
        calendar: Calendar = .autoupdatingCurrent
    ) throws {
        // The list of the interface can be older than the store: the watch may
        // have booked since. So the store is asked as well.
        let stored = try modelContext.fetch(
            FetchDescriptor<Transaction>(predicate: #Predicate { $0.savingsGoalID != nil })
        )
        var existing = Set(
            (transactions + stored).compactMap { transactionMarker(for: $0, calendar: calendar) }
        )

        for goal in goals where !goal.isArchived && goal.automaticBooking && goal.contributionAmount > 0 {
            guard BudgetGroupRelationshipValidator.isValid(budget: goal.budget?.ifActive, in: goal.group) else {
                continue
            }

            // Stop once the target is reached; the last installment is cut
            // down to the remaining amount.
            var remaining: Decimal?
            if goal.type == .goal, let target = goal.targetAmount, target > 0 {
                remaining = target - goal.savedAmount
            }

            let open = goal.openOccurrenceDates(through: date, calendar: calendar) {
                existing.contains(marker(for: goal.id, date: $0, calendar: calendar))
            }
            for occurrenceDate in open {
                let marker = marker(for: goal.id, date: occurrenceDate, calendar: calendar)

                var amount = goal.contributionAmount
                if let left = remaining {
                    guard left > 0 else { break }
                    amount = min(amount, left)
                    remaining = left - amount
                }

                let contribution = SavingsContribution(
                    amount: amount,
                    date: occurrenceDate,
                    note: goal.note,
                    automatic: true,
                    occurrenceDate: occurrenceDate,
                    goal: goal
                )

                let transaction = Transaction(
                    title: goal.name,
                    amount: amount,
                    date: occurrenceDate,
                    note: goal.note,
                    type: .expense,
                    budget: goal.budget?.ifActive,
                    group: goal.group ?? goal.budget?.group
                )
                // Stable IDs let two devices that book the same occurrence
                // independently converge on one record when they sync.
                contribution.id = DeterministicID.uuid(for: "savings-contribution|" + marker)
                transaction.id = DeterministicID.uuid(for: "savings-booking|" + marker)
                transaction.savingsGoalID = goal.id
                transaction.savingsGoalOccurrenceDate = occurrenceDate
                transaction.savingsContributionID = contribution.id
                contribution.transactionID = transaction.id
                modelContext.insert(contribution)
                modelContext.insert(transaction)
                existing.insert(marker)
            }
        }

        guard modelContext.hasChanges else { return }
        try modelContext.saveOrRollback()
    }

    static func marker(
        for id: UUID,
        date: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> String {
        OccurrenceDay.marker(id: id, date: date, calendar: calendar)
    }

    private static func transactionMarker(
        for transaction: Transaction,
        calendar: Calendar
    ) -> String? {
        guard let id = transaction.savingsGoalID,
              let date = transaction.savingsGoalOccurrenceDate
        else { return nil }
        return marker(for: id, date: date, calendar: calendar)
    }
}
