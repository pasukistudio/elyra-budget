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
        var existing = Set(
            transactions.compactMap { transactionMarker(for: $0, calendar: calendar) }
        )

        for goal in goals where !goal.isArchived && goal.automaticBooking && goal.contributionAmount > 0 {
            guard BudgetGroupRelationshipValidator.isValid(budget: goal.budget, in: goal.group) else {
                continue
            }

            // Stop once the target is reached; the last installment is cut
            // down to the remaining amount.
            var remaining: Decimal?
            if goal.type == .goal, let target = goal.targetAmount, target > 0 {
                remaining = target - goal.savedAmount
            }

            for occurrenceDate in goal.occurrenceDates(through: date, calendar: calendar) {
                let marker = marker(for: goal.id, date: occurrenceDate, calendar: calendar)
                guard !existing.contains(marker),
                      !SkippedOccurrences.contains(occurrenceDate, in: goal.skippedOccurrences, calendar: calendar)
                else { continue }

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
                    budget: goal.budget,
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
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    static func marker(
        for id: UUID,
        date: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(id.uuidString)-\(components.year ?? 0)-\(components.month ?? 0)-\(components.day ?? 0)"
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
