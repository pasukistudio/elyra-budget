import Foundation
import Observation
import SwiftData

enum MacSection: String, CaseIterable, Identifiable {
    case overview, transactions, budgets, savings, fixedCosts

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: String(localized: "Übersicht")
        case .transactions: String(localized: "Buchungen")
        case .budgets: String(localized: "Budgets")
        case .savings: String(localized: "Sparziele")
        case .fixedCosts: String(localized: "Fixkosten")
        }
    }

    var symbol: String {
        switch self {
        case .overview: "chart.pie"
        case .transactions: "list.bullet.rectangle"
        case .budgets: "gauge.with.dots.needle.67percent"
        case .savings: "banknote"
        case .fixedCosts: "calendar.badge.clock"
        }
    }
}

/// Alle Blätter der App, damit Menü und Toolbar dieselben öffnen.
enum MacSheet: Identifiable {
    case transaction(Transaction?)
    case budget(Budget?)
    case savings(SavingsGoal?)
    case contribution(SavingsGoal, deposit: Bool)
    case fixedCost(FixedCost?)
    case specialPayment(FixedCost)
    case area(BudgetGroup?)

    var id: String {
        switch self {
        case .transaction(let value): "transaction-\(value?.id.uuidString ?? "new")"
        case .budget(let value): "budget-\(value?.id.uuidString ?? "new")"
        case .savings(let value): "savings-\(value?.id.uuidString ?? "new")"
        case .contribution(let value, let deposit): "contribution-\(value.id.uuidString)-\(deposit)"
        case .fixedCost(let value): "fixedCost-\(value?.id.uuidString ?? "new")"
        case .specialPayment(let value): "special-\(value.id.uuidString)"
        case .area(let value): "area-\(value?.id.uuidString ?? "new")"
        }
    }
}

@MainActor
@Observable
final class MacModel {
    var section: MacSection = .overview
    var sheet: MacSheet?
    /// Ein Datum im angezeigten Monat.
    var month: Date = .now
    var areaID: UUID? = UserDefaults.standard.string(forKey: "mac.areaID").flatMap(UUID.init) {
        didSet { UserDefaults.standard.set(areaID?.uuidString, forKey: "mac.areaID") }
    }

    /// Der gewählte Bereich, sonst der erste.
    func area(in groups: [BudgetGroup]) -> BudgetGroup? {
        let active = groups.filter { !$0.isArchived }
        return active.first { $0.id == areaID } ?? active.first
    }

    func shiftMonth(_ offset: Int) {
        month = Calendar.current.date(byAdding: .month, value: offset, to: month) ?? month
    }

    var isCurrentMonth: Bool {
        Calendar.current.isDate(month, equalTo: .now, toGranularity: .month)
    }
}

/// Ob etwas im gezeigten Bereich liegt. Einträge ohne Bereich zählen mit.
func inArea(_ group: BudgetGroup?, _ area: BudgetGroup?) -> Bool {
    guard let area, let group else { return true }
    return group === area
}
