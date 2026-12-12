import SwiftUI

/// The one place that says which colour a budget state has. Month, single
/// budgets and the day view all take it from here.
extension MonthlyBudgetStatus {
    var color: Color {
        switch self {
        case .noLimit: .secondary
        case .green: DesignColor.ok
        case .orange: DesignColor.warn
        case .warning, .exhausted, .exceeded: DesignColor.over
        }
    }

    /// Same as `resolve`, with the thresholds in percent as areas store them.
    nonisolated static func resolve(
        used: Decimal,
        limit: Decimal,
        greenPercent: Int,
        orangePercent: Int
    ) -> MonthlyBudgetStatus {
        resolve(
            used: used,
            limit: limit,
            greenThreshold: Double(greenPercent) / 100,
            orangeThreshold: Double(orangePercent) / 100
        )
    }
}
