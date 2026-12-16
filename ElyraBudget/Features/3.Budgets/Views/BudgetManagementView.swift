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

    @State private var draggedBudgetID: PersistentIdentifier?
    @State private var finishingBudgetID: PersistentIdentifier?
    @State private var dragStartIndex: Int?
    @State private var dragOffset: CGFloat = 0

    private let rowHeight: CGFloat = 74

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
    }

    // MARK: - Budgetliste

    private var budgetList: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(
                    Array(budgets.enumerated()),
                    id: \.element.persistentModelID
                ) { index, budget in
                    budgetRow(
                        budget,
                        index: index
                    )

                    if index < budgets.count - 1 {
                        Divider()
                            .padding(.leading, 114)
                            .padding(.trailing, 18)
                    }
                }
            }
            .padding(.vertical, 4)
            .background(
                .regularMaterial,
                in: RoundedRectangle(
                    cornerRadius: 24,
                    style: .continuous
                )
            )
            .padding(.horizontal)
            .padding(.top, 12)

            Text(
                "Ziehe den Griff links, um die Reihenfolge der Budgets zu ändern."
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(
                maxWidth: .infinity,
                alignment: .leading
            )
            .padding(.horizontal, 34)
            .padding(.top, 8)
        }
        .scrollDisabled(
            draggedBudgetID != nil
        )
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

    private func budgetRow(
        _ budget: Budget,
        index: Int
    ) -> some View {
        let isDragging =
            draggedBudgetID == budget.persistentModelID

        let shouldHideMenu =
            draggedBudgetID == budget.persistentModelID ||
            finishingBudgetID == budget.persistentModelID

        return HStack(spacing: 10) {
            dragHandle(
                budget,
                index: index
            )

            BudgetIconView(budget: budget, size: 42)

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

            Spacer(minLength: 8)

            Group {
                if shouldHideMenu {
                    Color.clear
                        .frame(
                            width: 44,
                            height: 44
                        )
                } else {
                    budgetActionsMenu(budget)
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: rowHeight)
        .background(
            isDragging
                ? Color.primary.opacity(0.05)
                : Color.clear
        )
        .contentShape(Rectangle())
        .offset(
            y: isDragging
                ? dragOffset
                : 0
        )
        .scaleEffect(
            isDragging
                ? 1.015
                : 1
        )
        .shadow(
            color:
                isDragging
                    ? .black.opacity(0.14)
                    : .clear,
            radius: isDragging ? 10 : 0,
            y: isDragging ? 5 : 0
        )
        .zIndex(
            isDragging
                ? 10
                : 0
        )
    }

    // MARK: - Sortiergriff

    private func dragHandle(
        _ budget: Budget,
        index: Int
    ) -> some View {
        Image(
            systemName: "line.3.horizontal"
        )
        .font(
            .system(
                size: 17,
                weight: .semibold
            )
        )
        .foregroundStyle(.tertiary)
        .frame(
            width: 44,
            height: 52
        )
        .contentShape(Rectangle())
        .gesture(
            reorderGesture(
                for: budget,
                index: index
            )
        )
        .accessibilityLabel(
            "\(budget.name) verschieben"
        )
        .accessibilityHint(
            "Nach oben oder unten ziehen"
        )
    }

    // MARK: - Verschiebegeste

    private func reorderGesture(
        for budget: Budget,
        index: Int
    ) -> some Gesture {
        DragGesture(
            minimumDistance: 4,
            coordinateSpace: .global
        )
        .onChanged { value in
            beginDraggingIfNeeded(
                budget,
                index: index
            )

            guard
                draggedBudgetID ==
                    budget.persistentModelID
            else {
                return
            }

            var transaction = SwiftUI.Transaction()
            transaction.disablesAnimations = true

            withTransaction(transaction) {
                dragOffset = limitedDragOffset(
                    value.translation.height,
                    from: index
                )
            }
        }
        .onEnded { value in
            guard
                draggedBudgetID ==
                    budget.persistentModelID
            else {
                resetDragState()
                return
            }

            finishDragging(
                translation:
                    value.translation.height
            )
        }
    }

    private func beginDraggingIfNeeded(
        _ budget: Budget,
        index: Int
    ) {
        guard draggedBudgetID == nil else {
            return
        }

        draggedBudgetID =
            budget.persistentModelID

        dragStartIndex = index
        dragOffset = 0
    }

    // MARK: - Begrenzung der Bewegung

    private func limitedDragOffset(
        _ proposedOffset: CGFloat,
        from index: Int
    ) -> CGFloat {
        let maximumUpwardDistance =
            -CGFloat(index) * rowHeight

        let maximumDownwardDistance =
            CGFloat(
                budgets.count - index - 1
            ) * rowHeight

        return min(
            max(
                proposedOffset,
                maximumUpwardDistance
            ),
            maximumDownwardDistance
        )
    }

    // MARK: - Verschieben abschließen

    private func finishDragging(
        translation: CGFloat
    ) {
        guard
            let sourceIndex = dragStartIndex,
            budgets.indices.contains(sourceIndex),
            let movedBudgetID = draggedBudgetID
        else {
            resetDragState()
            return
        }

        let movedRows = Int(
            (
                translation / rowHeight
            ).rounded()
        )

        let targetIndex = min(
            max(
                sourceIndex + movedRows,
                budgets.startIndex
            ),
            budgets.index(
                before: budgets.endIndex
            )
        )

        finishingBudgetID = movedBudgetID

        guard targetIndex != sourceIndex else {
            resetDragState()

            Task {
                try? await Task.sleep(for: .milliseconds(120))
                finishingBudgetID = nil
            }

            return
        }

        var reorderedBudgets = budgets

        let movedBudget =
            reorderedBudgets.remove(
                at: sourceIndex
            )

        reorderedBudgets.insert(
            movedBudget,
            at: targetIndex
        )

        var animationTransaction = SwiftUI.Transaction()
        animationTransaction.disablesAnimations = true

        withTransaction(animationTransaction) {
            perform(String(localized: "Budget-Reihenfolge konnte nicht gespeichert werden")) {
                try repository.reorder(reorderedBudgets)
            }

            resetDragState()
        }

        Task {
            try? await Task.sleep(for: .milliseconds(150))
            finishingBudgetID = nil
        }
    }

    private func resetDragState() {
        draggedBudgetID = nil
        dragStartIndex = nil
        dragOffset = 0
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
                    "Beenden",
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

    // MARK: - Löschbestätigung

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
