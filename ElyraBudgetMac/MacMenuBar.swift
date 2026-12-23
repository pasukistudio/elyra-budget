import AppKit
import SwiftData
import SwiftUI

/// Der Blick aus der Menüleiste: was noch übrig ist, was fällig ist und eine
/// neue Buchung, ohne das Fenster zu suchen.
struct MacMenuBar: View {
    static let key = "mac.menuBarExtra"

    @Environment(MacModel.self) private var model
    @Environment(\.modelContext) private var context
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \BudgetGroup.sortOrder) private var groups: [BudgetGroup]
    @Query private var settings: [UserSettings]
    @Query private var transactions: [Transaction]
    @Query private var budgets: [Budget]
    @Query private var fixedCosts: [FixedCost]
    @Query private var savingsGoals: [SavingsGoal]
    @State private var failed = false
    @State private var booking = false

    var body: some View {
        let area = model.area(in: groups)
        let currency = area?.currencyRawValue ?? settings.first?.currencyRawValue ?? "EUR"
        // Immer der laufende Monat, unabhängig vom Fenster.
        let figures = MacMonthFigures(
            month: .now, area: area, transactions: transactions, budgets: budgets,
            fixedCosts: fixedCosts, savingsGoals: savingsGoals
        )
        let due = FixedCostScheduler.pendingManualBookings(
            fixedCosts: fixedCosts.filter { inArea($0.group, area) }, transactions: transactions
        )
        let status = MonthlyBudgetStatus.of(
            used: figures.spent, limit: figures.limit, group: area, settings: settings.first
        )
        let hasLimit = figures.limit > 0

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                MacIcon(symbol: area?.iconName ?? "person.fill", hex: area?.iconColorHex ?? BrandColor.lightHex, size: 22)
                Text(area?.name ?? String(localized: "Kein Bereich")).fontWeight(.semibold)
                Spacer()
                Text(Date.now.formatted(.dateTime.month(.wide)))
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                MacRollingAmount(value: hasLimit ? abs(figures.available) : figures.spent, currency: currency)
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                Text(!hasLimit ? "ausgegeben in diesem Monat"
                     : figures.available < 0 ? "über dem Monatsbudget" : "noch verfügbar")
                    .foregroundStyle(.secondary)
                if hasLimit {
                    MacBar(value: figures.share, color: status.color)
                        .padding(.vertical, 4)
                        .accessibilityElement()
                        .accessibilityValue(status.budgetTitle)
                }
                if let perDay = figures.perDay, figures.available > 0, perDay > 0 {
                    Text("\(money(perDay, currency)) je Resttag ohne Fixkosten")
                        .font(.callout)
                        .monospacedDigit()
                }
            }

            if !due.isEmpty {
                Divider()
                Text("Fällig").font(.headline)
                ForEach(due.prefix(3)) { item in
                    HStack {
                        Text(item.fixedCost.title).lineLimit(1)
                        Spacer()
                        Text(money(item.amount, currency)).monospacedDigit()
                        Button("Buchen") { book(item) }
                            .disabled(booking)
                    }
                }
                if due.count > 3 {
                    Text("und \(due.count - 3) weitere").foregroundStyle(.secondary)
                }
                if failed {
                    Text("Speichern fehlgeschlagen").font(.callout).foregroundStyle(DesignColor.over)
                }
            }

            Divider()
            HStack {
                Button("Neue Buchung …", systemImage: "plus") {
                    // Die Menüleiste zeigt heute, also auch die neue Buchung.
                    model.month = .now
                    open()
                    model.sheet = .transaction(nil)
                }
                .buttonStyle(.borderedProminent)
                Spacer()
                Button("App öffnen") { open() }
                Button("Beenden", systemImage: "power") { NSApp.terminate(nil) }
                    .labelStyle(.iconOnly)
                    .help("Elyra Budget beenden")
            }
        }
        .padding(16)
        .frame(width: 320)
        // Das Fenster kann zu sein; Fälliges trotzdem aktuell halten.
        .onAppear {
            model.refreshToday()
            guard !MacModel.isDemo else { return }
            MacMaintenance.run(context)
            Task { await SyncCoordinator.shared.syncAutomatically(context) }
        }
    }

    private func open() {
        openWindow(id: "main")
        NSApp.activate()
        dismiss()
    }

    /// Erst abgleichen: was inzwischen anderswo gebucht oder geändert wurde,
    /// darf dieser Klick nicht überschreiben.
    private func book(_ item: FixedCostDueItem) {
        guard !booking else { return }
        booking = true
        failed = false
        Task {
            defer { booking = false }
            if !MacModel.isDemo { await SyncCoordinator.shared.syncAutomatically(context) }
            do {
                let current = FixedCostScheduler.pendingManualBookings(
                    fixedCosts: try context.fetch(FetchDescriptor<FixedCost>()),
                    transactions: try context.fetch(FetchDescriptor<Transaction>())
                )
                guard let due = current.first(where: { $0.id == item.id }) else { return }
                try MacUndo.book(
                    [due], savingsGoals: try context.fetch(FetchDescriptor<SavingsGoal>()),
                    context: context, undo: nil
                )
            } catch {
                failed = true
            }
        }
    }
}
