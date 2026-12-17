//
//  ArchivedBudgetsView.swift
//  ElyraBudget
//
//  Created by Pascal Smigielski on 06.08.26.
//


import SwiftData
import OSLog
import SwiftUI

struct ArchivedBudgetsView: View {
    @Environment(\.appCurrencyCode) private var currencyCode
    @Environment(\.dismiss)
    private var dismiss

    @Environment(\.modelContext)
    private var modelContext

    @Query
    private var allBudgets: [Budget]

    /// The chosen area; nil shows all.
    private let group: BudgetGroup?

    init(group: BudgetGroup?) {
        self.group = group
    }

    @State
    private var budgetToDelete: Budget?
    @State private var saveErrorMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if archivedBudgets.isEmpty {
                    emptyState
                } else {
                    budgetList
                }
            }
            .navigationTitle("Archivierte Budgets")

            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif

            .sheetToolbar(cancelTitle: "Fertig")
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
    }

    // MARK: - Archivierte Budgets

    private var archivedBudgets: [Budget] {
        Budget.inArea(group, of: allBudgets)
            .filter {
                $0.isArchived && !$0.isHidden
            }
            .sorted {
                $0.updatedAt > $1.updatedAt
            }
    }

    // MARK: - Liste

    private var budgetList: some View {
        List {
            ForEach(archivedBudgets) { budget in
                budgetRow(budget)
                    .swipeActions(
                        edge: .leading,
                        allowsFullSwipe: true
                    ) {
                        restoreButton(budget)
                    }
                    .swipeActions(
                        edge: .trailing,
                        allowsFullSwipe: false
                    ) {
                        deleteButton(budget)
                    }
                    .contextMenu {
                        restoreButton(budget)
                        deleteButton(budget)
                    }
            }
        }
    }

    // MARK: - Leere Ansicht

    private var emptyState: some View {
        ContentUnavailableView {
            Label(
                "Keine archivierten Budgets",
                systemImage: "archivebox"
            )
        } description: {
            Text(
                "Archivierte Budgets werden hier angezeigt und können wiederhergestellt werden."
            )
        }
    }

    // MARK: - Budgetzeile

    private func budgetRow(
        _ budget: Budget
    ) -> some View {
        HStack(spacing: 12) {
            BudgetIconView(budget: budget, size: 40)

            VStack(
                alignment: .leading,
                spacing: 3
            ) {
                Text(budget.name)
                    .font(.headline)
                    .lineLimit(1)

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

            Spacer()

            Image(
                systemName: "archivebox.fill"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    // MARK: - Buttons

    private func restoreButton(
        _ budget: Budget
    ) -> some View {
        Button {
            restoreBudget(budget)
        } label: {
            Label(
                "Wiederherstellen",
                systemImage: "arrow.uturn.backward"
            )
        }
        .tint(.green)
    }

    private func deleteButton(
        _ budget: Budget
    ) -> some View {
        Button(
            role: .destructive
        ) {
            budgetToDelete = budget
        } label: {
            Label(
                "Endgültig löschen",
                systemImage: "trash"
            )
        }
    }

    // MARK: - Wiederherstellen

    private func restoreBudget(
        _ budget: Budget
    ) {
        perform(String(localized: "Budget konnte nicht wiederhergestellt werden")) {
            try repository.restore(budget, sortOrder: nextSortOrder)
        }
    }

    private var nextSortOrder: Int {
        let activeBudgets = allBudgets.filter {
            !$0.isArchived
        }

        let highestSortOrder = activeBudgets
            .map(\.sortOrder)
            .max() ?? -1

        return highestSortOrder + 1
    }

    // MARK: - Löschen

    private func deleteBudget(
        _ budget: Budget
    ) {
        perform(String(localized: "Budget konnte nicht gelöscht werden")) {
            try repository.remove(budget, remaining: [])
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

    // MARK: - Löschen-Bestätigung

    private var deleteConfirmationIsPresented:
        Binding<Bool> {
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
}
