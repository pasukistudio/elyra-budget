import SwiftUI

/// The tabs of the app. `capture` is the plus next to the bar: it never
/// becomes the selection, it opens the capture sheet.
enum AppSection: String, Identifiable {
    case overview
    case transactions
    case budgets
    case plan
    case capture

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .overview: "Übersicht"
        case .transactions: "Buchungen"
        case .budgets: "Budgets"
        case .plan: "Planen"
        case .capture: "Erfassen"
        }
    }

    var icon: String {
        switch self {
        case .overview: "house"
        case .transactions: "list.bullet.rectangle"
        case .budgets: "chart.pie"
        case .plan: "calendar.badge.clock"
        case .capture: "plus"
        }
    }
}

/// The two views inside the plan tab.
enum PlanSection: String, CaseIterable, Identifiable {
    case savings
    case fixedCosts

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .savings: "Sparen"
        case .fixedCosts: "Fixkosten"
        }
    }
}
