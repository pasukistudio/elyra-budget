import SwiftData
import SwiftUI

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
                goalToDelete?.type == .reserve ? "Rücklage löschen?" : "Sparziel löschen?",
                isPresented: deleteConfirmationIsPresented,
                presenting: goalToDelete
            ) { goal in
                Button("Löschen", role: .destructive) { delete(goal) }
                Button("Abbrechen", role: .cancel) { goalToDelete = nil }
            } message: { goal in
                Text(
                    goal.type == .reserve
                        ? "„\(goal.name)“ und ihre Einzahlungen werden dauerhaft gelöscht."
                        : "„\(goal.name)“ und seine Einzahlungen werden dauerhaft gelöscht."
                )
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
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .menuOrder(.fixed)
            .accessibilityLabel("Aktionen für \(goal.name)")
        }
    }

    private var repository: any SavingsRepository {
        SwiftDataSavingsRepository(modelContext: modelContext)
    }

    private func move(
        _ source: IndexSet,
        to destination: Int,
        within items: [SavingsGoal]
    ) {
        var reordered = items
        reordered.move(fromOffsets: source, toOffset: destination)
        do {
            try repository.reorder(reordered)
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    private func archive(_ goal: SavingsGoal) {
        do {
            try repository.setArchived(true, for: goal)
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    private func delete(_ goal: SavingsGoal) {
        do {
            try repository.delete(goal)
        } catch {
            saveErrorMessage = error.localizedDescription
        }
        goalToDelete = nil
    }
}
