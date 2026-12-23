import Foundation

/// The figures of the savings screen, apart from the views so they can be
/// tested.
enum SavingsFigures {
    /// The goals and reserves whose figures are added up: those of the chosen
    /// area in the shown currency.
    static func counted(_ goals: [SavingsGoal], selected: BudgetGroup?, currencyCode: String) -> [SavingsGoal] {
        goals.filter { AreaScope.contains($0.group, selected: selected, currencyCode: currencyCode) }
    }

    static func saved(_ goals: [SavingsGoal]) -> Decimal {
        goals.reduce(.zero) { $0 + $1.savedAmount }
    }

    /// What the automatic plans put aside in an average month. A reached goal
    /// gets no further bookings and does not count.
    static func monthlyRate(_ goals: [SavingsGoal]) -> Decimal {
        goals.reduce(.zero) { $0 + monthlyRate(of: $1) }
    }

    static func monthlyRate(of goal: SavingsGoal) -> Decimal {
        guard goal.automaticBooking, goal.contributionAmount > 0, !goal.isCompleted else { return .zero }
        let amount = goal.contributionAmount
        switch goal.frequency {
        case .daily: return amount * 365 / 12
        case .weekly: return amount * 52 / 12
        case .monthly: return amount
        case .quarterly: return amount / 3
        case .halfYearly: return amount / 6
        case .yearly: return amount / 12
        }
    }

    struct Point: Identifiable, Equatable {
        /// Start of the month.
        let month: Date
        /// Saved at the end of that month.
        let total: Decimal
        var id: Date { month }
    }

    /// The balance at the end of each of the last `months` months. It begins
    /// one month before the first contribution, so there is a line to draw.
    /// The current month counts every contribution, like the balance itself.
    static func history(
        of goal: SavingsGoal,
        months: Int = 6,
        now: Date = .now,
        calendar: Calendar = .autoupdatingCurrent
    ) -> [Point] {
        let contributions = goal.contributions ?? []
        guard let first = contributions.map({ $0.localDate(in: calendar) }).min(),
              let current = calendar.dateInterval(of: .month, for: now)?.start,
              let firstMonth = calendar.dateInterval(of: .month, for: first)?.start,
              let before = calendar.date(byAdding: .month, value: -1, to: min(firstMonth, current)),
              let oldest = calendar.date(byAdding: .month, value: 1 - months, to: current)
        else { return [] }

        var points: [Point] = []
        var month = max(before, oldest)
        while month <= current {
            guard let next = calendar.date(byAdding: .month, value: 1, to: month) else { break }
            let total = contributions
                .filter { month == current || $0.localDate(in: calendar) < next }
                .reduce(Decimal.zero) { $0 + $1.amount }
            points.append(Point(month: month, total: total))
            month = next
        }
        return points
    }
}
