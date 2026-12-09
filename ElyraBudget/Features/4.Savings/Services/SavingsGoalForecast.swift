import Foundation

struct SavingsGoalForecast {
    let monthlyRate: Decimal?
    let requiredMonthlyAmount: Decimal?
    let estimatedCompletionDate: Date?
    let isOnTrack: Bool?
    let explanation: String?

    static func calculate(
        for goal: SavingsGoal,
        asOf date: Date = .now,
        calendar: Calendar = .autoupdatingCurrent
    ) -> SavingsGoalForecast {
        let savedAmount = goal.savedAmount(asOf: date, calendar: calendar)
        let monthlyRate = monthlyRate(for: goal, asOf: date, calendar: calendar)
        let remainingAmount: Decimal? = {
            guard let targetAmount = goal.targetAmount, targetAmount > 0 else { return nil }
            return max(targetAmount - savedAmount, .zero)
        }()

        guard let remainingAmount else {
            return SavingsGoalForecast(
                monthlyRate: monthlyRate,
                requiredMonthlyAmount: nil,
                estimatedCompletionDate: nil,
                isOnTrack: nil,
                explanation: String(localized: "Für dieses Sparziel ist kein Zielbetrag festgelegt.")
            )
        }

        if remainingAmount == .zero {
            return SavingsGoalForecast(
                monthlyRate: monthlyRate,
                requiredMonthlyAmount: .zero,
                estimatedCompletionDate: nil,
                isOnTrack: true,
                explanation: String(localized: "Dieses Sparziel ist erreicht.")
            )
        }

        let requiredMonthlyAmount = requiredMonthlyAmount(
            remainingAmount: remainingAmount,
            targetDate: goal.targetDate,
            asOf: date,
            calendar: calendar
        )
        let automaticCompletion = automaticCompletionDate(
            for: goal,
            remainingAmount: remainingAmount,
            asOf: date,
            calendar: calendar
        )
        let estimatedCompletionDate = automaticCompletion ?? completionDate(
            remainingAmount: remainingAmount,
            monthlyRate: monthlyRate,
            countsCurrentMonth: !hasDeposit(in: goal, monthOf: date, calendar: calendar),
            asOf: date,
            calendar: calendar
        )

        let isOnTrack: Bool? = {
            guard let targetDate = goal.targetDate,
                  let completionDate = estimatedCompletionDate else {
                return nil
            }
            if automaticCompletion != nil {
                // Exact installment date of a savings plan.
                return completionDate <= calendar.startOfDay(for: targetDate)
            }
            // An average monthly rate only tells the month, not the day.
            let targetMonth = calendar.dateInterval(of: .month, for: targetDate)?.start ?? targetDate
            return completionDate <= targetMonth
        }()

        let explanation: String? = {
            if monthlyRate == nil {
                return String(localized: "Noch nicht genug Einzahlungen für eine verlässliche Prognose.")
            }
            if let targetDate = goal.targetDate, targetDate < calendar.startOfDay(for: date) {
                return String(localized: "Das Zieldatum ist bereits überschritten.")
            }
            if isOnTrack == false {
                return String(localized: "Der aktuelle Sparbetrag reicht voraussichtlich nicht bis zum Zieldatum.")
            }
            return nil
        }()

        return SavingsGoalForecast(
            monthlyRate: monthlyRate,
            requiredMonthlyAmount: requiredMonthlyAmount,
            estimatedCompletionDate: estimatedCompletionDate,
            isOnTrack: isOnTrack,
            explanation: explanation
        )
    }

    private static func monthlyRate(
        for goal: SavingsGoal,
        asOf date: Date,
        calendar: Calendar
    ) -> Decimal? {
        if goal.automaticBooking, goal.contributionAmount > 0 {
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

        let contributions = (goal.contributions ?? [])
            .filter { $0.date <= date }
        guard !contributions.isEmpty else {
            return nil
        }

        let total = contributions.reduce(.zero) { $0 + $1.amount }
        guard total > 0 else { return nil }

        let contributionMonths = Set(
            contributions.compactMap { calendar.dateInterval(of: .month, for: $0.date)?.start }
        )
        guard !contributionMonths.isEmpty else { return nil }
        return total / Decimal(contributionMonths.count)
    }

    private static func requiredMonthlyAmount(
        remainingAmount: Decimal,
        targetDate: Date?,
        asOf date: Date,
        calendar: Calendar
    ) -> Decimal? {
        guard let targetDate else { return nil }
        let currentMonth = calendar.dateInterval(of: .month, for: date)?.start ?? date
        let targetMonth = calendar.dateInterval(of: .month, for: targetDate)?.start ?? targetDate
        let months = max(
            calendar.dateComponents([.month], from: currentMonth, to: targetMonth).month ?? 0,
            1
        )
        return rounded(remainingAmount / Decimal(months))
    }

    /// Start of the month in which the remaining amount is reached. The
    /// current month counts as a savings month as long as nothing was paid
    /// in yet, otherwise the forecast would be a month too late.
    private static func completionDate(
        remainingAmount: Decimal,
        monthlyRate: Decimal?,
        countsCurrentMonth: Bool,
        asOf date: Date,
        calendar: Calendar
    ) -> Date? {
        guard let monthlyRate, monthlyRate > 0 else { return nil }
        let months = max(
            Int(ceil(NSDecimalNumber(decimal: remainingAmount / monthlyRate).doubleValue)),
            1
        )
        let currentMonth = calendar.dateInterval(of: .month, for: date)?.start ?? date
        return calendar.date(byAdding: .month, value: countsCurrentMonth ? months - 1 : months, to: currentMonth)
    }

    /// For an automatic savings plan: the date of the installment that
    /// completes the goal. Installments from today on count unless they are
    /// already booked or skipped.
    private static func automaticCompletionDate(
        for goal: SavingsGoal,
        remainingAmount: Decimal,
        asOf date: Date,
        calendar: Calendar
    ) -> Date? {
        guard goal.automaticBooking, goal.contributionAmount > 0 else { return nil }
        let today = calendar.startOfDay(for: date)
        let bookedDays = Set(
            (goal.contributions ?? []).compactMap { contribution -> Date? in
                contribution.occurrenceDate.map(calendar.startOfDay(for:))
            }
        )
        let installmentsNeeded = Int(
            ceil(NSDecimalNumber(decimal: remainingAmount / goal.contributionAmount).doubleValue)
        )
        guard installmentsNeeded > 0, installmentsNeeded < 5000 else { return nil }
        // Generous horizon: enough calendar time for the needed installments
        // plus the skipped ones.
        guard let horizon = calendar.date(byAdding: .year, value: 30, to: today) else { return nil }

        var counted = 0
        for occurrence in goal.occurrenceDates(through: horizon, calendar: calendar) where occurrence >= today {
            guard !bookedDays.contains(occurrence),
                  !SkippedOccurrences.contains(occurrence, in: goal.skippedOccurrences, calendar: calendar)
            else { continue }
            counted += 1
            if counted == installmentsNeeded { return occurrence }
        }
        return nil
    }

    private static func hasDeposit(in goal: SavingsGoal, monthOf date: Date, calendar: Calendar) -> Bool {
        guard let month = calendar.dateInterval(of: .month, for: date) else { return false }
        return (goal.contributions ?? []).contains {
            $0.amount > 0 && month.contains($0.date) && $0.date <= date
        }
    }

    private static func rounded(_ value: Decimal) -> Decimal {
        var value = value
        var roundedValue = Decimal.zero
        NSDecimalRound(&roundedValue, &value, 2, .plain)
        return roundedValue
    }
}
