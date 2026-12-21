import SwiftData
import SwiftUI

enum MacSection: String, CaseIterable, Identifiable {
    case overview, transactions, budgets, savings, fixedCosts

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .overview: "Übersicht"
        case .transactions: "Buchungen"
        case .budgets: "Budgets"
        case .savings: "Sparziele"
        case .fixedCosts: "Fixkosten"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "chart.pie.fill"
        case .transactions: "list.bullet.rectangle.fill"
        case .budgets: "gauge.with.dots.needle.67percent"
        case .savings: "banknote.fill"
        case .fixedCosts: "calendar.badge.clock"
        }
    }
}

struct MacRootView: View {
    @State private var selection: MacSection?

    init(initialSection: MacSection = .overview) {
        _selection = State(initialValue: initialSection)
    }

    var body: some View {
        NavigationSplitView {
            List(MacSection.allCases, selection: $selection) { section in
                Label(section.title, systemImage: section.symbol)
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 280)
            .navigationTitle("Elyra Budget")
        } detail: {
            switch selection ?? .overview {
            case .overview: MacOverviewView()
            case .transactions: MacTransactionsView()
            case .budgets: MacBudgetsView()
            case .savings: MacSavingsView()
            case .fixedCosts: MacFixedCostsView()
            }
        }
    }
}
