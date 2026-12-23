import SwiftData
import SwiftUI

struct MacRootView: View {
    @Environment(MacModel.self) private var model
    @Query(sort: \BudgetGroup.sortOrder) private var groups: [BudgetGroup]
    @Query private var settings: [UserSettings]
    @Query private var fixedCosts: [FixedCost]
    @Query private var transactions: [Transaction]

    private var area: BudgetGroup? { model.area(in: groups) }

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: Binding<MacSection?>(
                get: { model.section },
                set: { model.section = $0 ?? model.section }
            )) {
                ForEach(MacSection.allCases) { section in
                    Label(section.title, systemImage: section.symbol)
                        .badge(section == .fixedCosts ? dueCount : 0)
                        .tag(section)
                }
            }
            .safeAreaInset(edge: .top) { areaMenu }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 280)
        } detail: {
            detail
                .navigationTitle(model.section.title)
                .navigationSubtitle(subtitle)
                .toolbar { toolbar }
                .macRespectsReducedMotion()
        }
        .environment(\.areaCurrency, area?.currencyRawValue ?? settings.first?.currencyRawValue ?? "EUR")
        .sheet(item: $model.sheet) { sheet in
            MacSheetView(sheet: sheet)
                .environment(\.areaCurrency, area?.currencyRawValue ?? "EUR")
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch model.section {
        case .overview: MacOverviewView(area: area)
        case .transactions: MacTransactionsView(area: area)
        case .budgets: MacBudgetsView(area: area)
        case .savings: MacSavingsView(area: area)
        case .fixedCosts: MacFixedCostsView(area: area)
        }
    }

    private var dueCount: Int {
        FixedCostScheduler.pendingManualBookings(
            fixedCosts: fixedCosts.filter { inArea($0.group, area) }, transactions: transactions
        ).count
    }

    private var usesMonth: Bool {
        [.overview, .transactions, .budgets].contains(model.section)
    }

    private var subtitle: String {
        // Suche und „Alle Monate“ zeigen mehr als den gewählten Monat.
        if model.section == .transactions, model.allMonths || !model.search.isEmpty {
            return String(localized: "Alle Monate")
        }
        return usesMonth ? model.month.formatted(.dateTime.month(.wide).year()) : (area?.name ?? "")
    }

    /// Bereichswahl über der Seitenleiste, wie die Kontowahl in Mail.
    private var areaMenu: some View {
        Menu {
            ForEach(groups.filter { !$0.isArchived }) { group in
                Toggle(isOn: Binding(get: { group === area }, set: { _ in model.areaID = group.id })) {
                    Label(group.name, systemImage: group.iconName)
                }
            }
            Divider()
            if let area {
                Button("Bereich bearbeiten …") { model.sheet = .area(area) }
            }
            Button("Neuer Bereich …") { model.sheet = .area(nil) }
        } label: {
            HStack(spacing: 8) {
                MacIcon(symbol: area?.iconName ?? "person.fill", hex: area?.iconColorHex ?? BrandColor.lightHex, size: 24)
                Text(area?.name ?? String(localized: "Kein Bereich"))
                    .fontWeight(.semibold)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Bereich")
        .accessibilityValue(area?.name ?? "")
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if usesMonth {
            ToolbarItemGroup(placement: .navigation) {
                Button("Voriger Monat", systemImage: "chevron.left") { model.shiftMonth(-1) }
                    .help("Voriger Monat")
                Button("Heute") { model.month = .now }
                    .disabled(model.isCurrentMonth)
                Button("Nächster Monat", systemImage: "chevron.right") { model.shiftMonth(1) }
                    .help("Nächster Monat")
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Button(addTitle, systemImage: "plus") { model.sheet = addSheet }
                .help(addTitle)
        }
    }

    private var addSheet: MacSheet {
        switch model.section {
        case .overview, .transactions: .transaction(nil)
        case .budgets: .budget(nil)
        case .savings: .savings(nil)
        case .fixedCosts: .fixedCost(nil)
        }
    }

    private var addTitle: String {
        switch model.section {
        case .overview, .transactions: String(localized: "Neue Buchung")
        case .budgets: String(localized: "Neues Budget")
        case .savings: String(localized: "Neues Sparziel")
        case .fixedCosts: String(localized: "Neue Fixkosten")
        }
    }
}

struct MacSheetView: View {
    let sheet: MacSheet

    var body: some View {
        switch sheet {
        case .transaction(let value): MacTransactionEditor(transaction: value)
        case .budget(let value): MacBudgetEditor(budget: value)
        case .savings(let value): MacSavingsEditor(goal: value)
        case .contribution(let goal, let deposit): MacContributionEditor(goal: goal, isDeposit: deposit)
        case .fixedCost(let value): MacFixedCostEditor(fixedCost: value)
        case .specialPayment(let value): MacSpecialPaymentEditor(fixedCost: value)
        case .area(let value): MacAreaEditor(area: value)
        }
    }
}
