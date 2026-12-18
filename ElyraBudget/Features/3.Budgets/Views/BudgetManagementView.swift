import SwiftData
import OSLog
import SwiftUI

struct BudgetManagementView: View {
    @Environment(\.appCurrencyCode) private var currencyCode
    @Environment(\.dismiss)
    private var dismiss

    @Environment(\.modelContext)
    private var modelContext

    @Query(
        filter: #Predicate<Budget> {
            !$0.isArchived
        },
        sort: [
            SortDescriptor(\Budget.sortOrder),
            SortDescriptor(\Budget.createdAt)
        ]
    )
    private var allBudgets: [Budget]

    /// The chosen area; nil shows all.
    private let group: BudgetGroup?

    init(group: BudgetGroup?) {
        self.group = group
    }

    /// Sorting renumbers this list only, so other areas keep their order.
    private var budgets: [Budget] {
        Budget.inArea(group, of: allBudgets)
    }

    @State private var editingBudget: Budget?
    @State private var budgetToDelete: Budget?
    @State private var budgetToEnd: Budget?
    @State private var saveErrorMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if budgets.isEmpty {
                    emptyState
                } else {
                    budgetList
                }
            }
            .navigationTitle("Budgets verwalten")

            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif

            .sheetToolbar(cancelTitle: "Fertig")
            .sheet(item: $editingBudget) { budget in
                BudgetEditorView(
                    budget: budget
                )
            }
            .budgetRemovalAlerts(
                budgetToEnd: $budgetToEnd,
                budgetToDelete: $budgetToDelete,
                onEnd: archiveBudget,
                onDelete: deleteBudget
            )
            .saveErrorAlert(message: $saveErrorMessage)
        }
    }

    // MARK: - Budgetliste

    private var budgetList: some View {
        List {
            Section {
                ForEach(budgets, id: \.persistentModelID) { budget in
                    budgetRow(budget)
                }
                .onMove { source, destination in
                    move(source, to: destination)
                }
            } footer: {
                Text("Ziehe den Griff rechts, um die Reihenfolge der Budgets zu ändern.")
            }
        }
        #if os(iOS)
        .environment(\.editMode, .constant(.active))
        #endif
    }

    // MARK: - Leere Ansicht

    private var emptyState: some View {
        ContentUnavailableView {
            Label(
                "Keine Budgets",
                systemImage: "chart.pie"
            )
        } description: {
            Text(
                "Erstelle zuerst ein Budget, um es hier verwalten zu können."
            )
        }
    }

    // MARK: - Budgetzeile

    private func budgetRow(_ budget: Budget) -> some View {
        HStack(spacing: 12) {
            BudgetIconView(budget: budget, size: 42)

            VStack(alignment: .leading, spacing: 3) {
                Text(budget.name)
                    .font(.headline)

                if budget.limit > 0 {
                    Text(
                        budget.limit,
                        format: .currency(
                            code: budget.group?.currencyRawValue ?? currencyCode
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else {
                    Text("Kein Limit")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)

            budgetActionsMenu(budget)
        }
    }

    // MARK: - Reihenfolge

    /// Renumbers only the visible area, so other areas keep their order.
    private func move(_ source: IndexSet, to destination: Int) {
        var reordered = budgets
        reordered.move(fromOffsets: source, toOffset: destination)
        perform(String(localized: "Budget-Reihenfolge konnte nicht gespeichert werden")) {
            try repository.reorder(reordered)
        }
    }

    // MARK: - Aktionsmenü

    private func budgetActionsMenu(
        _ budget: Budget
    ) -> some View {
        Menu {
            Button {
                editingBudget = budget
            } label: {
                Label(
                    "Bearbeiten",
                    systemImage: "pencil"
                )
            }

            Divider()

            Button {
                budgetToEnd = budget
            } label: {
                Label(
                    "Archivieren",
                    systemImage: "archivebox"
                )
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
        } label: {
            Image(
                systemName: "ellipsis.circle"
            )
            .font(.title3)
            .foregroundStyle(.secondary)
            .frame(
                width: 44,
                height: 44
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "Aktionen für \(budget.name)"
        )
    }

    // MARK: - Archivieren

    private func archiveBudget(
        _ budget: Budget
    ) {
        let remainingBudgets = budgets.filter {
            $0.persistentModelID != budget.persistentModelID
        }
        perform(String(localized: "Budget konnte nicht archiviert werden")) {
            try repository.archive(budget, remaining: remainingBudgets)
        }
    }

    // MARK: - Löschen

    private func deleteBudget(
        _ budget: Budget
    ) {
        let remainingBudgets = budgets.filter {
            $0.persistentModelID != budget.persistentModelID
        }
        perform(String(localized: "Budget konnte nicht gelöscht werden")) {
            try repository.remove(budget, remaining: remainingBudgets)
        }
        budgetToDelete = nil
    }

    // MARK: - Speichern

    private var repository: any BudgetRepository {
        SwiftDataBudgetRepository(modelContext: modelContext)
    }

    private func perform(_ errorMessage: String, _ write: () throws -> Void) {
        do {
            try write()
        } catch {
            AppLogger.persistence.error("\(errorMessage): \(error)")
            saveErrorMessage = errorMessage
        }
    }
}
