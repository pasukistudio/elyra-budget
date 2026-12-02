import SwiftData
import SwiftUI
import os

struct BudgetGroupManagementView: View {
    @Binding var selectedGroup: BudgetGroup?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(ProAccessManager.self) private var proAccess

    @Query(
        filter: #Predicate<BudgetGroup> { !$0.isArchived },
        sort: [
            SortDescriptor<BudgetGroup>(\.sortOrder),
            SortDescriptor<BudgetGroup>(\.createdAt)
        ]
    ) private var groups: [BudgetGroup]

    @Query(
        filter: #Predicate<BudgetGroup> { $0.isArchived },
        sort: [SortDescriptor<BudgetGroup>(\.updatedAt, order: .reverse)]
    ) private var archivedGroups: [BudgetGroup]

    @State private var editingGroup: BudgetGroup?
    @State private var showingJoin = false
    @State private var isReordering = false
    @State private var groupPendingDeletion: BudgetGroup?
    @State private var saveErrorMessage: String?

    init(selectedGroup: Binding<BudgetGroup?> = .constant(nil)) {
        _selectedGroup = selectedGroup
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Budgetbereiche") {
                    ForEach(groups) { group in
                        Button {
                            editingGroup = group
                        } label: {
                            HStack(spacing: 12) {
                                IconBadgeView(
                                    iconName: group.iconName,
                                    color: Color(hexString: group.iconColorHex),
                                    size: 34
                                )
                                Text(group.name)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if !isReordering {
                                    Image(systemName: "chevron.right")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isReordering)
                        .accessibilityHint("Öffnet die Einstellungen des Bereichs")
                    }
                    .onMove { source, destination in
                        var reordered = groups
                        reordered.move(fromOffsets: source, toOffset: destination)
                        do {
                            try repository.reorder(reordered)
                        } catch {
                            saveErrorMessage = "Die Reihenfolge konnte nicht gespeichert werden."
                        }
                    }
                }

                if AppRuntimeConfiguration.isAccountSwitched {
                    Section {
                        Button {
                            showingJoin = true
                        } label: {
                            Label("Bereich beitreten", systemImage: "person.crop.circle.badge.plus")
                        }
                    } footer: {
                        Text("Mit einem Einladungscode von jemand anderem.")
                    }
                }

                if !archivedGroups.isEmpty {
                    Section("Archivierte Bereiche") {
                        ForEach(archivedGroups) { group in
                            HStack(spacing: 12) {
                                IconBadgeView(
                                    iconName: group.iconName,
                                    color: Color(hexString: group.iconColorHex),
                                    size: 34
                                )
                                Text(group.name)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Wiederherstellen") {
                                    restore(group)
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.tint)
                                if !BudgetGroup.isPermanent(group, among: groups + archivedGroups) {
                                    Button {
                                        // After the switch the area's page
                                        // knows what removing it means.
                                        if AppRuntimeConfiguration.isAccountSwitched {
                                            editingGroup = group
                                        } else {
                                            groupPendingDeletion = group
                                        }
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.borderless)
                                    .foregroundStyle(.red)
                                    .accessibilityLabel("\(group.name) löschen")
                                }
                            }
                        }
                    }
                }
            }
            #if os(iOS)
            .environment(\.editMode, .constant(isReordering ? .active : .inactive))
            #else
            .listStyle(.inset)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            #endif
            .navigationTitle("Budgetbereiche")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                #if os(iOS)
                if groups.count > 1, !isReordering {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Reihenfolge") {
                            withAnimation { isReordering = true }
                        }
                    }
                }
                #endif
                ToolbarItem(placement: .confirmationAction) {
                    // While sorting, it ends the sorting first.
                    Button("Fertig") {
                        if isReordering {
                            withAnimation { isReordering = false }
                        } else {
                            dismiss()
                        }
                    }
                }
            }
            .sheet(item: $editingGroup) { group in
                BudgetGroupEditorView(group: group)
            }
            #if ACCOUNT
            .sheet(isPresented: $showingJoin) {
                AccountJoinView()
            }
            #endif
            .alert(
                removalAlertTitle,
                isPresented: Binding(
                    get: { groupPendingDeletion != nil },
                    set: { if !$0 { groupPendingDeletion = nil } }
                )
            ) {
                Button(removalActionTitle(for: groupPendingDeletion), role: .destructive) {
                    guard let group = groupPendingDeletion else { return }
                    delete(group)
                    groupPendingDeletion = nil
                }
                Button("Abbrechen", role: .cancel) {
                    groupPendingDeletion = nil
                }
            } message: {
                Text(removalAlertMessage)
            }
            .saveErrorAlert(message: $saveErrorMessage)
        }
    }

    private func isSharedAreaParticipant(_ group: BudgetGroup?) -> Bool {
        guard let group else { return false }
        return CloudKitSharedAreaService.isShared(groupID: group.id)
            && !CloudKitSharedAreaService.isSharedAreaOwner(groupID: group.id)
    }

    private func removalActionTitle(for group: BudgetGroup?) -> String {
        isSharedAreaParticipant(group) ? "Bereich verlassen" : "Bereich löschen"
    }

    private var removalAlertTitle: String {
        isSharedAreaParticipant(groupPendingDeletion) ? "Bereich verlassen?" : "Bereich löschen?"
    }

    private var removalAlertMessage: String {
        guard let group = groupPendingDeletion else { return "" }
        if isSharedAreaParticipant(group) {
            return "Du verlässt \(group.name). Deine lokale Kopie wird entfernt; die Daten der anderen Teilnehmenden bleiben erhalten."
        }
        return "Der Bereich \(group.name) und alle darin enthaltenen Daten werden dauerhaft gelöscht."
    }

    private var repository: any BudgetGroupRepository {
        SwiftDataBudgetGroupRepository(modelContext: modelContext)
    }

    private func delete(_ group: BudgetGroup) {
        guard !groups.isEmpty else {
            saveErrorMessage = "Mindestens ein Budgetbereich muss aktiv bleiben."
            return
        }

        let wasSelected = selectedGroup?.id == group.id
        if wasSelected {
            selectedGroup = nil
        }
        do {
            try repository.delete(group)
        } catch {
            if wasSelected {
                selectedGroup = group
            }
            saveErrorMessage = "Der Bereich konnte nicht gelöscht werden."
        }
    }

    private func restore(_ group: BudgetGroup) {
        do {
            try repository.restore(group, sortOrder: groups.count)
        } catch {
            saveErrorMessage = "Der Budgetbereich konnte nicht wiederhergestellt werden."
        }
    }
}
