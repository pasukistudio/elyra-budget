import SwiftData
import SwiftUI
import os

struct SavingsManagementView: View {
    let goals: [SavingsGoal]
    let archivedGoals: [SavingsGoal]
    let budgets: [Budget]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var savingsEditorRequest: SavingsEditorRequest?
    @State private var showingArchived = false
    @State private var goalToDelete: SavingsGoal?
    @State private var saveErrorMessage: String?

    private var activeGoals: [SavingsGoal] {
        goals.filter { $0.type == .goal }
    }

    private var activeReserves: [SavingsGoal] {
        goals.filter { $0.type == .reserve }
    }

    var body: some View {
        NavigationStack {
            List {
                if !activeGoals.isEmpty {
                    Section {
                        ForEach(activeGoals) { goal in
                            managementRow(for: goal)
                        }
                        .onMove { source, destination in
                            move(source, to: destination, within: activeGoals)
                        }
                    } header: {
                        Text("Sparziele")
                    }
                }

                if !activeReserves.isEmpty {
                    Section {
                        ForEach(activeReserves) { goal in
                            managementRow(for: goal)
                        }
                        .onMove { source, destination in
                            move(source, to: destination, within: activeReserves)
                        }
                    } header: {
                        Text("Freie Rücklagen")
                    }
                }

                if goals.isEmpty {
                    Section {
                        ContentUnavailableView(
                            "Keine aktiven Einträge",
                            systemImage: "arrow.up.arrow.down",
                            description: Text("Lege zuerst ein Sparziel oder eine freie Rücklage an.")
                        )
                    }
                }

                Section {
                    Button("Archiv öffnen") { showingArchived = true }
                }
            }
            #if os(iOS)
            .environment(\.editMode, .constant(.active))
            #endif
            .navigationTitle("Verwalten")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .alert(
                "Sparziel löschen?",
                isPresented: deleteConfirmationIsPresented,
                presenting: goalToDelete
            ) { goal in
                Button("Löschen", role: .destructive) { delete(goal) }
                Button("Abbrechen", role: .cancel) { goalToDelete = nil }
            } message: { goal in
                Text("„\(goal.name)“ und seine Einzahlungen werden dauerhaft gelöscht.")
            }
            .saveErrorAlert(message: $saveErrorMessage)
            .sheet(item: $savingsEditorRequest) { request in
                if request.type == .goal {
                    SavingsGoalEditorView(goal: request.goal, budgets: budgets, type: .goal, group: request.group)
                } else {
                    FreeReserveEditorView(reserve: request.goal, budgets: budgets, group: request.group)
                }
            }
            .sheet(isPresented: $showingArchived) {
                ArchivedSavingsView(goals: archivedGoals)
            }
        }
    }

    private var deleteConfirmationIsPresented: Binding<Bool> {
        Binding(
            get: { goalToDelete != nil },
            set: { if !$0 { goalToDelete = nil } }
        )
    }

    @ViewBuilder
    private func managementRow(for goal: SavingsGoal) -> some View {
        HStack(spacing: 12) {
            IconBadgeView(
                iconName: goal.iconName,
                color: Color(hexString: goal.iconColorHex),
                size: 38
            )
            VStack(alignment: .leading, spacing: 3) {
                Text(goal.name)
                    .font(.headline)
                    .lineLimit(1)
                Text(goal.type.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                Button {
                    savingsEditorRequest = SavingsEditorRequest(
                        goal: goal,
                        type: goal.type,
                        group: goal.group
                    )
                } label: {
                    Label("Bearbeiten", systemImage: "pencil")
                }
                Button { archive(goal) } label: {
                    Label("Archivieren", systemImage: "archivebox")
                }
                Divider()
                Button(role: .destructive) { goalToDelete = goal } label: {
                    Label("Löschen", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .menuOrder(.fixed)
        }
    }

    private func move(
        _ source: IndexSet,
        to destination: Int,
        within items: [SavingsGoal]
    ) {
        var reordered = items
        reordered.move(fromOffsets: source, toOffset: destination)
        for (index, goal) in reordered.enumerated() {
            goal.sortOrder = index
            goal.updatedAt = .now
        }

        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            saveErrorMessage = error.localizedDescription
        }
    }

    private func archive(_ goal: SavingsGoal) {
        goal.isArchived = true
        goal.updatedAt = .now
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            saveErrorMessage = error.localizedDescription
        }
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
        do {
            try modelContext.save()
            if let groupID {
                CloudKitSharedAreaService.finalizeDeletion(key: goal.id.uuidString, kind: .savingsGoal, groupID: groupID)
                for contributionID in contributionIDs {
                    CloudKitSharedAreaService.finalizeDeletion(key: contributionID.uuidString, kind: .contribution, groupID: groupID)
                }
            }
        } catch {
            modelContext.rollback()
            saveErrorMessage = error.localizedDescription
        }
        goalToDelete = nil
    }
}
