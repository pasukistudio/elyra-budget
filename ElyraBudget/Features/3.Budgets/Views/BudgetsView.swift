import SwiftData
import OSLog
import SwiftUI

struct BudgetsView: View {
    @Binding var showingBudgetEditor: Bool
    @Binding var selectedDate: Date
    @Binding var selectedGroup: BudgetGroup?
    /// The day chosen in overview and transactions.
    var selectedDay: Date?
    @Environment(\.appCurrencyCode) private var currencyCode

    @Environment(\.modelContext)
    private var modelContext

    @Query
    private var userSettings: [UserSettings]

    /// Archived ones too: they still count for past months.
    @Query
    private var allBudgets: [Budget]

    @State private var showingMonthlyBudget = false
    @State private var showingOrder = false
    @State private var editingBudget: Budget?
    @State private var budgetToDelete: Budget?
    @State private var budgetToEnd: Budget?
    @State private var saveErrorMessage: String?


    init(
        showingBudgetEditor: Binding<Bool> = .constant(false),
        selectedDate: Binding<Date> = .constant(.now),
        selectedGroup: Binding<BudgetGroup?> = .constant(nil),
        selectedDay: Date? = nil
    ) {
        _showingBudgetEditor = showingBudgetEditor
        _selectedDate = selectedDate
        _selectedGroup = selectedGroup
        self.selectedDay = selectedDay
    }

    /// What counts in the chosen month: ended and deleted budgets stay in the
    /// months where they were used, and are gone from the current one on.
    private var visibleBudgets: [Budget] {
        let inMonth = allBudgets
            .filter { $0.countsTowardsLimit(in: selectedDate) }
            .sorted { ($0.sortOrder, $0.createdAt) < ($1.sortOrder, $1.createdAt) }
        guard let selectedGroup else { return inMonth }
        return inMonth.filter { $0.group === selectedGroup }
    }

    var body: some View {
        // Filtered and sorted once per update, shared by everything below.
        let visible = visibleBudgets
        return Group {
            if visible.isEmpty {
                emptyState
                    .underRootHeader()
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else {
                budgetList(visible)
                    .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.3), value: visible.isEmpty)
        .task { try? repository.purgeHidden() }
        .sheet(item: $editingBudget) { budget in
            BudgetEditorView(
                budget: budget,
                group: selectedGroup
            )
        }
        .sheet(isPresented: $showingMonthlyBudget) {
            MonthlyBudgetEditorView(
                selectedGroup: selectedGroup,
                selectedDate: selectedDate
            )
        }
        .sheet(isPresented: $showingOrder) {
            BudgetManagementView(group: selectedGroup)
        }
        .alert(
            "Budget beenden?",
            isPresented: Binding(get: { budgetToEnd != nil }, set: { if !$0 { budgetToEnd = nil } }),
            presenting: budgetToEnd
        ) { budget in
            Button("Beenden") {
                archiveBudget(budget)
                budgetToEnd = nil
            }
            Button("Abbrechen", role: .cancel) {
                budgetToEnd = nil
            }
        } message: { budget in
            Text(verbatim: DeletionMessage.endBudget(
                name: budget.name,
                hasBookingThisMonth: !budget.transactions(in: .now).isEmpty
            ))
        }
        .alert(
            "Budget löschen?",
            isPresented: deleteConfirmationIsPresented,
            presenting: budgetToDelete
        ) { budget in
            Button(
                "Löschen",
                role: .destructive
            ) {
                deleteBudget(budget)
            }

            Button(
                "Abbrechen",
                role: .cancel
            ) {
                budgetToDelete = nil
            }
        } message: { budget in
            Text(verbatim: budget.isUsed
                ? DeletionMessage.deleteUsedBudget(name: budget.name, hasBookingThisMonth: !budget.transactions(in: .now).isEmpty)
                : DeletionMessage.budget(name: budget.name))
        }
        .saveErrorAlert(message: $saveErrorMessage)
    }

    // MARK: - Löschbestätigung

    private var deleteConfirmationIsPresented: Binding<Bool> {
        Binding(
            get: {
                budgetToDelete != nil
            },
            set: { isPresented in
                if !isPresented {
                    budgetToDelete = nil
                }
            }
        )
    }

    // MARK: - Budgetliste

    private func budgetList(_ visibleBudgets: [Budget]) -> some View {
        // Added up once per pass, for the cards and the sum above them.
        let spent = Dictionary(
            visibleBudgets.map { ($0.persistentModelID, $0.spentAmount(in: selectedDate)) },
            uniquingKeysWith: { first, _ in first }
        )

        return ScrollView {
            LazyVStack(spacing: 14) {
                RootHeader()

                if let selectedDay {
                    WholeMonthHint(subject: .budgets, day: selectedDay)
                }

                planCard(visibleBudgets, spent: spent)

                ForEach(visibleBudgets, id: \.persistentModelID) { budget in
                    budgetLink(budget, spent: spent[budget.persistentModelID] ?? 0)
                }

                listButtons(count: visibleBudgets.count)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .designContentWidth()
        }
    }

    private func budgetLink(_ budget: Budget, spent: Decimal) -> some View {
        let status = MonthlyBudgetStatus.of(budget, spent: spent, settings: userSettings.first)

        return NavigationLink {
            BudgetDetailView(
                budget: budget,
                selectedDate: selectedDate
            )
        } label: {
            BudgetCardView(
                budget: budget,
                currencyCode: currencyCode,
                spent: spent,
                status: status,
                showsGroupContext: selectedGroup == nil
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            budgetContextMenu(budget)
        }
        .accessibilityValue(accessibilityValue(of: budget, spent: spent, status: status))
        .accessibilityAction(named: "Budget bearbeiten") {
            editingBudget = budget
        }
        .accessibilityAction(named: "Budget beenden") {
            if !budget.isArchived { budgetToEnd = budget }
        }
        .accessibilityAction(named: "Budget löschen") {
            budgetToDelete = budget
        }
    }

    private func accessibilityValue(
        of budget: Budget,
        spent: Decimal,
        status: MonthlyBudgetStatus
    ) -> String {
        guard budget.limit > 0 else { return "" }
        let percentage = Int((spent.progress(of: budget.limit) * 100).rounded())
        return "\(String(localized: "\(percentage) % verwendet")), \(status.budgetTitle)"
    }

    // MARK: - Summe

    /// Nothing to show without a limit and without an area to set one for.
    @ViewBuilder
    private func planCard(_ visibleBudgets: [Budget], spent: [PersistentIdentifier: Decimal]) -> some View {
        // Never add up over currencies.
        let figures = BudgetPlanFigures(
            visibleBudgets
                .filter { AreaScope.contains($0.group, selected: selectedGroup, currencyCode: currencyCode) }
                .map { ($0.limit, spent[$0.persistentModelID] ?? 0) }
        )

        if figures.planned > 0 || selectedGroup != nil {
            DesignCard {
                VStack(alignment: .leading, spacing: 12) {
                    if figures.planned > 0 {
                        AdaptiveStack {
                            StatValue(
                                title: Text("In Budgets verplant"),
                                value: Text(figures.planned, format: .currency(code: currencyCode))
                            )
                            .frame(maxWidth: .infinity, alignment: .leading)
                            StatValue(
                                title: Text("Davon verwendet"),
                                value: Text(figures.used, format: .currency(code: currencyCode))
                            )
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        ProgressBar(
                            progress: figures.used.progress(of: figures.planned),
                            color: MonthlyBudgetStatus.of(
                                used: figures.used,
                                limit: figures.planned,
                                group: selectedGroup,
                                settings: userSettings.first
                            ).color
                        )
                    }
                    if let selectedGroup {
                        if figures.planned > 0 {
                            Divider()
                        }
                        monthlyBudgetButton(for: selectedGroup)
                    }
                }
            }
        }
    }

    private func monthlyBudgetButton(for group: BudgetGroup) -> some View {
        let limit = BudgetPlanFigures.monthlyBudget(of: group, budgets: allBudgets, month: selectedDate)

        return Button {
            showingMonthlyBudget = true
        } label: {
            AdaptiveStack(spacing: 4) {
                Text(limit > 0 ? String(localized: "Monatsbudget anpassen") : String(localized: "Monatsbudget festlegen"))
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    if limit > 0 {
                        Text(limit, format: .currency(code: currencyCode))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .font(.subheadline)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("budgets-monthly-budget")
    }

    // MARK: - Knöpfe

    private func listButtons(count: Int) -> some View {
        VStack(spacing: 10) {
            Button {
                showingBudgetEditor = true
            } label: {
                Label("Budget erstellen", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            if count > 1 {
                Button {
                    showingOrder = true
                } label: {
                    Label("Reihenfolge ändern", systemImage: "arrow.up.arrow.down")
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .designButtonStyle()
        .controlSize(.large)
    }

    // MARK: - Leere Ansicht

    private var emptyState: some View {
        ContentUnavailableView {
            Label(
                "Noch keine Budgets",
                systemImage: "chart.pie"
            )
        } description: {
            Text(
                "Erstelle Budgets für Lebensmittel, Wohnen, Mobilität und weitere Bereiche."
            )
        } actions: {
            // The same button as below a list of budgets.
            Button {
                showingBudgetEditor = true
            } label: {
                Label("Budget erstellen", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .designButtonStyle()
            .controlSize(.large)
        }
    }

    // MARK: - Kontextmenü

    @ViewBuilder
    private func budgetContextMenu(
        _ budget: Budget
    ) -> some View {
        Button {
            editingBudget = budget
        } label: {
            Label(
                "Bearbeiten",
                systemImage: "pencil"
            )
        }

        Divider()

        if !budget.isArchived {
            Button {
                budgetToEnd = budget
            } label: {
                Label(
                    "Beenden",
                    systemImage: "archivebox"
                )
            }
        }

        Button(
            role: .destructive
        ) {
            budgetToDelete = budget
        } label: {
            Label(
                "Löschen",
                systemImage: "trash"
            )
        }
    }

    // MARK: - Archivieren

    private var repository: any BudgetRepository {
        SwiftDataBudgetRepository(modelContext: modelContext)
    }

    private func archiveBudget(
        _ budget: Budget
    ) {
        do {
            try repository.archive(budget, remaining: [])
        } catch {
            AppLogger.persistence.error(
                "Budget konnte nicht archiviert werden: \(error)"
            )
            saveErrorMessage = String(localized: "Das Budget konnte nicht archiviert werden.")
        }
    }

    // MARK: - Löschen

    private func deleteBudget(
        _ budget: Budget
    ) {
        do {
            try repository.remove(budget, remaining: [])
            budgetToDelete = nil
        } catch {
            AppLogger.persistence.error(
                "Budget konnte nicht gelöscht werden: \(error)"
            )
            saveErrorMessage = String(localized: "Das Budget konnte nicht gelöscht werden.")
        }
    }
}
