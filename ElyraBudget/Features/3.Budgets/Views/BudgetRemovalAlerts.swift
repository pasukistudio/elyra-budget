import SwiftUI

extension View {
    /// The confirmation alerts for archiving and deleting a budget, shared by
    /// every list that offers these actions. A nil binding hides the alert.
    func budgetRemovalAlerts(
        budgetToEnd: Binding<Budget?>,
        budgetToDelete: Binding<Budget?>,
        onEnd: @escaping (Budget) -> Void,
        onDelete: @escaping (Budget) -> Void
    ) -> some View {
        self
            .alert(
                "Budget archivieren?",
                isPresented: Binding(
                    get: { budgetToEnd.wrappedValue != nil },
                    set: { if !$0 { budgetToEnd.wrappedValue = nil } }
                ),
                presenting: budgetToEnd.wrappedValue
            ) { budget in
                Button("Archivieren") {
                    onEnd(budget)
                    budgetToEnd.wrappedValue = nil
                }
                Button("Abbrechen", role: .cancel) {
                    budgetToEnd.wrappedValue = nil
                }
            } message: { budget in
                Text(verbatim: DeletionMessage.endBudget(
                    name: budget.name,
                    hasBookingThisMonth: !budget.transactions(in: .now).isEmpty
                ))
            }
            .budgetDeletionAlert(budgetToDelete: budgetToDelete, onDelete: onDelete)
    }

    /// The confirmation alert for deleting a budget.
    func budgetDeletionAlert(
        budgetToDelete: Binding<Budget?>,
        onDelete: @escaping (Budget) -> Void
    ) -> some View {
        alert(
            "Budget löschen?",
            isPresented: Binding(
                get: { budgetToDelete.wrappedValue != nil },
                set: { if !$0 { budgetToDelete.wrappedValue = nil } }
            ),
            presenting: budgetToDelete.wrappedValue
        ) { budget in
            Button("Löschen", role: .destructive) {
                onDelete(budget)
            }
            Button("Abbrechen", role: .cancel) {
                budgetToDelete.wrappedValue = nil
            }
        } message: { budget in
            Text(verbatim: budget.isUsed
                ? DeletionMessage.deleteUsedBudget(
                    name: budget.name,
                    hasBookingThisMonth: !budget.transactions(in: .now).isEmpty
                )
                : DeletionMessage.budget(name: budget.name))
        }
    }
}
