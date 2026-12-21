import SwiftUI

/// A card of the month view of the overview. Hints above the cards and the day
/// view are not among them. The order of the cases is the standard order.
enum OverviewCard: String, CaseIterable, Identifiable {
    case status
    case fixedCosts
    case budgets
    case distribution
    case recent
    case savings
    case statistics

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .status: "Monatsbudget"
        case .fixedCosts: "Fixkosten"
        case .budgets: "Budgets"
        case .distribution: "Ausgabenverteilung"
        case .recent: "Letzte Buchungen"
        case .savings: "Sparen"
        case .statistics: "Statistik"
        }
    }

    var symbol: String {
        switch self {
        case .status: "gauge.with.dots.needle.67percent"
        case .fixedCosts: "calendar.badge.clock"
        case .budgets: "chart.pie.fill"
        case .distribution: "chart.pie"
        case .recent: "list.bullet"
        case .savings: "banknote.fill"
        case .statistics: "chart.xyaxis.line"
        }
    }
}

/// Order and visibility of the cards, kept as JSON in the user defaults of this
/// device. Unknown cards are dropped on reading; a card new in an update goes
/// behind the one in front of it in the standard order.
struct OverviewCardLayout: Equatable {
    static let storageKey = "elyraBudget.overview.cardLayout"
    static let standard = OverviewCardLayout(order: OverviewCard.allCases, hidden: [])

    /// Every card once, in the chosen order.
    private(set) var order: [OverviewCard]
    private(set) var hidden: Set<OverviewCard>

    init(order: [OverviewCard], hidden: Set<OverviewCard>) {
        self.order = Self.completed(order)
        self.hidden = hidden
    }

    /// Empty or unreadable data is the standard.
    init(data: Data) {
        guard let stored = try? JSONDecoder().decode(Stored.self, from: data) else {
            self = .standard
            return
        }
        self.init(
            order: stored.order.compactMap(OverviewCard.init(rawValue:)),
            hidden: Set(stored.hidden.compactMap(OverviewCard.init(rawValue:)))
        )
    }

    var data: Data {
        let stored = Stored(order: order.map(\.rawValue), hidden: order.filter(hidden.contains).map(\.rawValue))
        return (try? JSONEncoder().encode(stored)) ?? Data()
    }

    var visibleCards: [OverviewCard] {
        order.filter { !hidden.contains($0) }
    }

    func isVisible(_ card: OverviewCard) -> Bool {
        !hidden.contains(card)
    }

    mutating func setVisible(_ visible: Bool, for card: OverviewCard) {
        if visible {
            hidden.remove(card)
        } else {
            hidden.insert(card)
        }
    }

    mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        order.move(fromOffsets: source, toOffset: destination)
    }

    private struct Stored: Codable {
        var order: [String]
        var hidden: [String]
    }

    private static func completed(_ cards: [OverviewCard]) -> [OverviewCard] {
        var result: [OverviewCard] = []
        for card in cards where !result.contains(card) {
            result.append(card)
        }
        let standardOrder = OverviewCard.allCases
        for (index, card) in standardOrder.enumerated() where !result.contains(card) {
            if let anchor = standardOrder[..<index].last(where: result.contains),
               let position = result.firstIndex(of: anchor) {
                result.insert(card, at: position + 1)
            } else {
                result.insert(card, at: 0)
            }
        }
        return result
    }
}
