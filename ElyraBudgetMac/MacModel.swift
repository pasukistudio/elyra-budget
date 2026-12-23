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
    /// Ein Datum im angezeigten Monat. Ohne eigene Wahl ist es heute, auch
    /// wenn die App seit Tagen läuft.
    var month: Date {
        get { chosenMonth ?? today }
        set { chosenMonth = Calendar.current.isDate(newValue, equalTo: .now, toGranularity: .month) ? nil : newValue }
    }
    private var chosenMonth: Date?
    private var today = Date.now

    /// Nach Mitternacht und beim Zurückkommen.
    func refreshToday() {
        today = .now
    }
    var areaID: UUID? = MacModel.isDemo
        ? nil : UserDefaults.standard.string(forKey: "mac.areaID").flatMap(UUID.init) {
        didSet {
            // Der Demo-Stand hinterlässt nichts in den echten Einstellungen.
            guard !Self.isDemo else { return }
            UserDefaults.standard.set(areaID?.uuidString, forKey: "mac.areaID")
        }
    }

    // Auswahl und Suche bleiben beim Wechsel der Seite erhalten.
    var budgetSelection: UUID?
    var savingsSelection: UUID?
    var fixedCostSelection: UUID?
    var transactionSelection: Set<UUID> = []
    var search = ""
    var searchPresented = false
    var allMonths = false
    var showsInspector = true

    static var isDemo: Bool {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        return environment["ELYRA_MAC_SNAPSHOT"] != nil || environment["ELYRA_MAC_DEMO"] != nil
        #else
        return false
        #endif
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

/// Ob etwas im gezeigten Bereich liegt. Einträge ohne Bereich ordnet der
/// Start einem Bereich zu.
func inArea(_ group: BudgetGroup?, _ area: BudgetGroup?) -> Bool {
    guard let area else { return true }
    return group === area
}
