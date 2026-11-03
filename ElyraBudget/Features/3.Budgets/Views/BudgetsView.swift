import SwiftData
import OSLog
import SwiftUI

struct BudgetsView: View {
    @Binding var showingBudgetEditor: Bool
    @Binding var selectedDate: Date
    @Binding var selectedGroup: BudgetGroup?
    @Environment(\.appCurrencyCode) private var currencyCode

    @Environment(\.modelContext)
    private var modelContext

    @State private var editingBudget: Budget?
    @State private var budgetToDelete: Budget?
    @State private var saveErrorMessage: String?

    @Query(
        filter: #Predicate<Budget> {
            !$0.isArchived
        },
        sort: [
            SortDescriptor(\Budget.sortOrder),
            SortDescriptor(\Budget.createdAt)
        ]
    )
    private var budgets: [Budget]

    init(
        showingBudgetEditor: Binding<Bool> = .constant(false),
        selectedDate: Binding<Date> = .constant(.now),
        selectedGroup: Binding<BudgetGroup?> = .constant(nil)
    ) {
        _showingBudgetEditor = showingBudgetEditor
        _selectedDate = selectedDate
        _selectedGroup = selectedGroup
    }

    private var visibleBudgets: [Budget] {
        guard let selectedGroup else { return budgets }
        return budgets.filter { $0.group === selectedGroup }
    }

    var body: some View {
        Group {
            if visibleBudgets.isEmpty {
                emptyState
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else {
                budgetList
                    .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.3), value: visibleBudgets.isEmpty)
        .sheet(item: $editingBudget) { budget in
            BudgetEditorView(
                budget: budget,
                group: selectedGroup
            )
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
            Text(
                "Das Budget „\(budget.name)“ wird dauerhaft gelöscht."
            )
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

    private var budgetList: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                ForEach(visibleBudgets, id: \.persistentModelID) { budget in
                    NavigationLink {
                        BudgetDetailView(
                            budget: budget,
                            selectedDate: selectedDate
                        )
                    } label: {
                        BudgetCardView(
                            budget: budget,
                            currencyCode: currencyCode,
                            selectedMonth: selectedDate,
                            showsGroupContext: selectedGroup == nil
                        )
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        budgetContextMenu(budget)
                    }
                    .accessibilityAction(
                        named: "Budget öffnen"
                    ) {
                        // NavigationLink übernimmt das Öffnen.
                    }
                    .accessibilityAction(
                        named: "Budget bearbeiten"
                    ) {
                        editingBudget = budget
                    }
                    .accessibilityAction(
                        named: "Budget archivieren"
                    ) {
                        archiveBudget(budget)
                    }
                    .accessibilityAction(
                        named: "Budget löschen"
                    ) {
                        budgetToDelete = budget
                    }
                }
            }
            #if os(macOS)
            .frame(maxWidth: 1_120, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            #else
            .padding()
            #endif
        }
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
            Button("Budget erstellen") {
                showingBudgetEditor = true
            }
            .buttonStyle(.borderedProminent)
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

        Button {
            archiveBudget(budget)
        } label: {
            Label(
                "Archivieren",
                systemImage: "archivebox"
            )
        }

        Divider()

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

    private func archiveBudget(
        _ budget: Budget
    ) {
        budget.isArchived = true
        budget.updatedAt = .now

        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            AppLogger.persistence.error(
                "Budget konnte nicht archiviert werden: \(error)"
            )
            saveErrorMessage = "Das Budget konnte nicht archiviert werden."
        }
    }

    // MARK: - Löschen

    private func deleteBudget(
        _ budget: Budget
    ) {
        let groupID = budget.group?.id
        modelContext.delete(budget)
        if let groupID {
            CloudKitSharedAreaService.prepareDeletion(
                key: budget.id.uuidString,
                kind: .budget,
                groupID: groupID,
                modelContext: modelContext
            )
        }

        do {
            try modelContext.save()
            if let groupID {
                CloudKitSharedAreaService.finalizeDeletion(
                    key: budget.id.uuidString,
                    kind: .budget,
                    groupID: groupID
                )
            }
            budgetToDelete = nil
        } catch {
            AppLogger.persistence.error(
                "Budget konnte nicht gelöscht werden: \(error)"
            )
            modelContext.rollback()
            saveErrorMessage = "Das Budget konnte nicht gelöscht werden."
        }
    }

    // MARK: - Währung

}
