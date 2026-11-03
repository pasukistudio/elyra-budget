import SwiftData
import SwiftUI
import os

struct ArchivedSavingsView: View {
    let goals: [SavingsGoal]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var goalToDelete: SavingsGoal?
    @State private var saveErrorMessage: String?

    var body: some View {
        NavigationStack {
            List(goals) { goal in
                HStack {
                    IconBadgeView(
                        iconName: goal.iconName,
                        color: Color(hexString: goal.iconColorHex),
                        size: 36
                    )
                    VStack(alignment: .leading, spacing: 3) {
                        Text(goal.name)
                            .lineLimit(1)
                        Text(goal.type == .goal ? "Sparziel" : "Freie Rücklage")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Menu {
                        Button {
                            restore(goal)
                        } label: {
                            Label("Wiederherstellen", systemImage: "arrow.uturn.backward")
                        }
                        Divider()
                        Button(role: .destructive) {
                            goalToDelete = goal
                        } label: {
                            Label("Löschen", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .imageScale(.large)
                    }
                }
            }
            .navigationTitle("Archiv")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .alert(
                "Archivierten Eintrag löschen?",
                isPresented: deleteConfirmationIsPresented,
                presenting: goalToDelete
            ) { goal in
                Button("Löschen", role: .destructive) { delete(goal) }
                Button("Abbrechen", role: .cancel) { goalToDelete = nil }
            } message: { goal in
                Text("„\(goal.name)“ und seine Einzahlungen werden dauerhaft gelöscht.")
            }
            .saveErrorAlert(message: $saveErrorMessage)
        }
    }

    private var deleteConfirmationIsPresented: Binding<Bool> {
        Binding(
            get: { goalToDelete != nil },
            set: { if !$0 { goalToDelete = nil } }
        )
    }

    private func restore(_ goal: SavingsGoal) {
        goal.isArchived = false
        goal.updatedAt = .now
        saveChanges()
    }

    private func delete(_ goal: SavingsGoal) {
        let groupID = goal.group?.id
        let contributionIDs = (goal.contributions ?? []).map(\.id)
        do {
            try SavingsGoalDeletionService.detachTransactions(
                for: goal,
                modelContext: modelContext
            )
        } catch {
            modelContext.rollback()
            saveErrorMessage = error.localizedDescription
            goalToDelete = nil
            return
        }
        modelContext.delete(goal)
        if let groupID {
            CloudKitSharedAreaService.prepareDeletion(key: goal.id.uuidString, kind: .savingsGoal, groupID: groupID, modelContext: modelContext)
            for contributionID in contributionIDs {
                CloudKitSharedAreaService.prepareDeletion(key: contributionID.uuidString, kind: .contribution, groupID: groupID, modelContext: modelContext)
            }
        }
        if saveChanges(), let groupID {
            CloudKitSharedAreaService.finalizeDeletion(key: goal.id.uuidString, kind: .savingsGoal, groupID: groupID)
            for contributionID in contributionIDs {
                CloudKitSharedAreaService.finalizeDeletion(key: contributionID.uuidString, kind: .contribution, groupID: groupID)
            }
        }
        goalToDelete = nil
    }

    @discardableResult
    private func saveChanges() -> Bool {
        do {
            try modelContext.save()
            return true
        } catch {
            modelContext.rollback()
            saveErrorMessage = error.localizedDescription
            return false
        }
    }
}
