import Foundation

// Regeln, die iPhone und Uhr gemeinsam nutzen, damit beide dieselbe Zahl
// und dieselbe Farbe zeigen. Nur Foundation.

/// Zustand des Monatsbudgets in der Übersicht.
nonisolated enum MonthlyBudgetStatus: Equatable {
    /// Kein Monatsbudget festgelegt.
    case noLimit
    case green
    case orange
    /// Rote Warnstufe (Orange-Schwelle erreicht), Limit noch nicht ausgeschöpft.
    case warning
    /// Genau 100 % des Limits verbraucht.
    case exhausted
    /// Mehr als 100 % des Limits verbraucht.
    case exceeded

    /// Schwellen werden abgesichert: nie negativ, Orange nie unter Grün
    /// (z. B. nach einem Sync mit vertauschten Werten).
    static func resolve(
        used: Decimal,
        limit: Decimal,
        greenThreshold: Double,
        orangeThreshold: Double
    ) -> MonthlyBudgetStatus {
        guard limit > 0 else { return .noLimit }
        let green = max(greenThreshold, 0)
        let orange = max(orangeThreshold, green)
        if used > limit { return .exceeded }
        if used == limit { return .exhausted }
        let ratio = NSDecimalNumber(decimal: used).doubleValue
            / NSDecimalNumber(decimal: limit).doubleValue
        if ratio < green { return .green }
        if ratio < orange { return .orange }
        return .warning
    }
}

nonisolated enum BudgetShare {
    /// `amount` spread over `days`, rounded down to cents, never below zero.
    static func perDay(of amount: Decimal, over days: Int, limit: Decimal) -> Decimal {
        guard limit > 0, amount > 0, days > 0 else { return 0 }
        var exact = amount / Decimal(days)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &exact, 2, .down)
        return rounded
    }
}
