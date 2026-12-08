import SwiftData
import SwiftUI

struct ArchivedSavingsView: View {
    let goals: [SavingsGoal]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var goalToDelete: SavingsGoal?
    @State private var saveErrorMessage: String?

    var body: some View {
        NavigationStack {
            List(goals) { goal in
                archivedRow(goal)
            }
            .overlay {
                if goals.isEmpty {
                    ContentUnavailableView(
                        "Archiv ist leer",
                        systemImage: "archivebox",
                        description: Text("Archivierte Sparziele und Rücklagen erscheinen hier und lassen sich wiederherstellen.")
                    )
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
                Text(
                    goal.type == .reserve
                        ? "„\(goal.name)“ und ihre Einzahlungen werden dauerhaft gelöscht."
                        : "„\(goal.name)“ und seine Einzahlungen werden dauerhaft gelöscht."
                )
            }
            .saveErrorAlert(message: $saveErrorMessage)
        }
    }

    private func archivedRow(_ goal: SavingsGoal) -> some View {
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
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Aktionen für \(goal.name)")
        }
    }

    private var deleteConfirmationIsPresented: Binding<Bool> {
        Binding(
            get: { goalToDelete != nil },
            set: { if !$0 { goalToDelete = nil } }
        )
    }

    private var repository: any SavingsRepository {
        SwiftDataSavingsRepository(modelContext: modelContext)
    }

    private func restore(_ goal: SavingsGoal) {
        do {
            try repository.setArchived(false, for: goal)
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
