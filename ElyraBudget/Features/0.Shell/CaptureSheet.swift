import SwiftData
import SwiftUI

/// Everything new starts here. A tile swaps the sheet's content for the
/// editor, which closes the whole sheet when it is done.
struct CaptureSheet: View {
    let group: BudgetGroup?
    let currencyCode: String
    let accent: Color

    @Query(
        filter: #Predicate<Budget> { !$0.isArchived },
        sort: [
            SortDescriptor<Budget>(\.sortOrder),
            SortDescriptor<Budget>(\.createdAt)
        ]
    )
    private var budgets: [Budget]

    @State private var choice: CaptureChoice?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss

    private var areaBudgets: [Budget] {
        guard let group else { return budgets }
        return budgets.filter { $0.group === group }
    }

    var body: some View {
        if let choice {
            editor(for: choice)
        } else {
            tiles
        }
    }

    private var tiles: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let group {
                        Label("in \(group.name) · \(currencyCode)", systemImage: group.iconName)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    LazyVGrid(
                        columns: Array(
                            repeating: GridItem(.flexible(), spacing: 12),
                            count: typeSize.isAccessibilitySize ? 1 : 2
                        ),
                        spacing: 12
                    ) {
                        ForEach(CaptureChoice.allCases) { tile($0) }
                    }
                }
                .padding()
                .designContentWidth()
            }
            .background(DesignColor.page)
            .navigationTitle("Erfassen")
            .navigationBarTitleDisplayMode(.inline)
            .sheetToolbar()
        }
    }

    private func tile(_ choice: CaptureChoice) -> some View {
        Button {
            self.choice = choice
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                IconTile(symbol: choice.symbol, color: choice.color ?? accent, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.title).font(.headline)
                    Text(choice.subtitle).font(.caption).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(14)
            .background(DesignColor.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("capture-\(choice.rawValue)")
    }

    @ViewBuilder
    private func editor(for choice: CaptureChoice) -> some View {
        switch choice {
        case .expense, .income:
            TransactionEditorView(initialType: choice == .income ? .income : .expense, group: group)
        case .budget:
            BudgetEditorView(group: group)
        case .fixedCost:
            FixedCostEditorView(fixedCost: nil, budgets: areaBudgets, group: group)
        case .savingsGoal:
            SavingsGoalEditorView(goal: nil, budgets: areaBudgets, type: .goal, group: group)
        case .reserve:
            FreeReserveEditorView(reserve: nil, budgets: areaBudgets, group: group)
        }
    }
}

enum CaptureChoice: String, CaseIterable, Identifiable {
    case expense
    case income
    case budget
    case fixedCost
    case savingsGoal
    case reserve

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .expense: "Ausgabe"
        case .income: "Einnahme"
        case .budget: "Budget"
        case .fixedCost: "Fixkosten / Rate"
        case .savingsGoal: "Sparziel"
        case .reserve: "Freie Rücklage"
        }
    }

    var subtitle: LocalizedStringResource {
        switch self {
        case .expense: "Was du bezahlt hast"
        case .income: "Gehalt, Geschenk"
        case .budget: "Limit je Monat"
        case .fixedCost: "Regelmäßig"
        case .savingsGoal: "Mit Zielbetrag"
        case .reserve: "Ohne Ziel"
        }
    }

    var symbol: String {
        switch self {
        case .expense: "arrow.up.right"
        case .income: "arrow.down.left"
        case .budget: "chart.pie.fill"
        case .fixedCost: "calendar.badge.clock"
        case .savingsGoal: "target"
        case .reserve: "tray.full.fill"
        }
    }

    /// Nil means the accent colour.
    var color: Color? {
        switch self {
        case .expense: .gray
        case .income: DesignColor.income
        case .budget: nil
        case .fixedCost: DesignColor.fixedCost
        case .savingsGoal, .reserve: DesignColor.saving
        }
    }
}
