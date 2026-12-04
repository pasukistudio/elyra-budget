import Foundation

struct RecurringTransactionCandidate: Identifiable {
    let id = UUID()
    let title: String
    let amount: Decimal
    let lastDate: Date
    let budget: Budget?
    let group: BudgetGroup?
    let occurrenceCount: Int
}

enum RecurringTransactionDetector {
    /// - Parameter existingFixedCostTitles: Titles of fixed costs that already
    ///   exist; matching patterns are not suggested again.
    static func detect(
        in transactions: [Transaction],
        existingFixedCostTitles: [String] = []
    ) -> [RecurringTransactionCandidate] {
        let known = Set(existingFixedCostTitles.map { normalize($0) })
        // Bookings created by fixed costs or savings plans are already
        // recurring items and must not be suggested again.
        let expenseTransactions = transactions.filter {
            $0.type == .expense
                && $0.fixedCostID == nil
                && $0.savingsGoalID == nil
                && $0.savingsContributionID == nil
                && !known.contains(normalize($0.title))
        }
        let grouped = Dictionary(grouping: expenseTransactions) { normalize($0.title) }

        return grouped.compactMap { _, rows in
            let sorted = rows.sorted { $0.date < $1.date }
            guard sorted.count >= 2 else { return nil }
            let gaps = zip(sorted, sorted.dropFirst()).map { $1.date.timeIntervalSince($0.date) / 86_400 }
            let monthlyGaps = gaps.filter { 20...40 ~= $0 }
            guard monthlyGaps.count >= 1 else { return nil }
            let average = sorted.reduce(Decimal.zero) { $0 + abs($1.amount) } / Decimal(sorted.count)
            let stable = sorted.allSatisfy { amountDifference(abs($0.amount), average) <= 0.1 }
            guard stable else { return nil }
            guard let latest = sorted.last else { return nil }
            return RecurringTransactionCandidate(
                title: latest.title,
                amount: rounded(average),
                lastDate: latest.date,
                budget: latest.budget,
                group: latest.effectiveGroup,
                occurrenceCount: sorted.count
            )
        }
        .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    /// Creates the fixed cost for a suggestion. It starts with the next
    /// month after the last booking (that one already exists) on the same
    /// day, and is booked manually until the user decides otherwise.
    static func makeFixedCost(
        for candidate: RecurringTransactionCandidate,
        calendar: Calendar = .autoupdatingCurrent
    ) -> FixedCost {
        let lastDay = calendar.startOfDay(for: candidate.lastDate)
        let day = calendar.component(.day, from: lastDay)
        let start = RecurrenceCalendar.nextOccurrence(
            after: lastDay,
            frequency: .monthly,
            schedule: .fixedDay,
            dayOfMonth: day,
            calendar: calendar
        ) ?? lastDay
        return FixedCost(
            title: candidate.title.trimmingCharacters(in: .whitespacesAndNewlines),
            amount: candidate.amount,
            frequency: .monthly,
            schedule: .fixedDay,
            anchorDate: start,
            dayOfMonth: day,
            automaticBooking: false,
            reminderEnabled: true,
            budget: candidate.budget,
            group: candidate.group
        )
    }

    private static func rounded(_ value: Decimal) -> Decimal {
        var value = value
        var result = Decimal.zero
        NSDecimalRound(&result, &value, 2, .plain)
        return result
    }

    private static func normalize(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func amountDifference(_ lhs: Decimal, _ rhs: Decimal) -> Decimal {
        guard rhs > 0 else { return 1 }
        return abs(lhs - rhs) / rhs
    }
}
