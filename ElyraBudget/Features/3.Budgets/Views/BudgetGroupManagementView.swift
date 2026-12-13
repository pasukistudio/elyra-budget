import SwiftData
import SwiftUI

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

    @State private var editingGroup: BudgetGroup?
    @State private var showingJoin = false
    @State private var showingNewGroup = false
    @State private var sharing: [UUID: AccountAreaStatus] = [:]
    @State private var isReordering = false
    @State private var groupPendingDeletion: BudgetGroup?
    @State private var saveErrorMessage: String?

    init(selectedGroup: Binding<BudgetGroup?> = .constant(nil)) {
        _selectedGroup = selectedGroup
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(groups) { group in
                        Button {
                            editingGroup = group
                        } label: {
                            areaRow(group)
                        }
                        .buttonStyle(.plain)
                        .disabled(isReordering)
                        .accessibilityIdentifier("area-\(group.name)")
                        .accessibilityHint("Öffnet die Einstellungen des Bereichs")
                    }
                    .onMove { source, destination in
                        var reordered = groups
                        reordered.move(fromOffsets: source, toOffset: destination)
                        do {
                            try repository.reorder(reordered)
                        } catch {
                            saveErrorMessage = String(localized: "Die Reihenfolge konnte nicht gespeichert werden.")
                        }
                    }
                } footer: {
                    Text("Die Währung wird je Bereich gewählt.")
                }

                Section {
                    actionRow("Neuer Bereich", symbol: "plus") { showingNewGroup = true }
                    actionRow("Bereich beitreten", symbol: "person.crop.circle.badge.plus") { showingJoin = true }
                    NavigationLink {
                        ArchivedAreasView()
                    } label: {
                        SettingsRowLabel(title: "Archivierte Bereiche", symbol: "archivebox")
                    }
                } footer: {
                    Text("Mit einem Einladungscode von jemand anderem.")
                }
                .disabled(isReordering)
            }
            .environment(\.editMode, .constant(isReordering ? .active : .inactive))
            .navigationTitle("Bereiche")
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
            }
            // While sorting, the checkmark ends the sorting first.
            .sheetToolbar(
                confirmTitle: "Fertig",
                showsCancel: false,
                onConfirm: {
                    if isReordering {
                        withAnimation { isReordering = false }
                    } else {
                        dismiss()
                    }
                }
            )
            .sheet(item: $editingGroup) { group in
                BudgetGroupEditorView(group: group)
            }
            .sheet(isPresented: $showingJoin) {
                AccountJoinView()
            }
            .sheet(isPresented: $showingNewGroup) {
                BudgetGroupEditorView(group: nil) { selectedGroup = $0 }
            }
            // Read only: who else is in an area, to say it in its row.
            .task(id: groups.map(\.id)) {
                for group in groups {
                    sharing[group.id] = await AreaOwnership.status(of: group.id)
                }
            }
            .alert(
                removalAlertTitle,
                isPresented: Binding(
                    get: { groupPendingDeletion != nil },
                    set: { if !$0 { groupPendingDeletion = nil } }
                )
            ) {
                Button("Bereich löschen", role: .destructive) {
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

    private var removalAlertTitle: String { String(localized: "Bereich löschen?") }

    private var removalAlertMessage: String {
        guard let group = groupPendingDeletion else { return "" }
        return String(localized: "Der Bereich \(group.name) und alle darin enthaltenen Daten werden dauerhaft gelöscht.")
    }

    private var repository: any BudgetGroupRepository {
        SwiftDataBudgetGroupRepository(modelContext: modelContext)
    }

    private func delete(_ group: BudgetGroup) {
        guard !groups.isEmpty else {
            saveErrorMessage = String(localized: "Mindestens ein Budgetbereich muss aktiv bleiben.")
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
            saveErrorMessage = String(localized: "Der Bereich konnte nicht gelöscht werden.")
        }
    }

    private func areaRow(_ group: BudgetGroup) -> some View {
        HStack(spacing: 12) {
            MoneyRow(
                symbol: group.iconName,
                color: Color(hexString: group.iconColorHex),
                title: Text(group.name),
                subtitle: Text(AreaSharingSubtitle.text(
                    for: sharing[group.id] ?? .checking,
                    knownShared: SharingStatusStore.shared.statuses[group.id]?.shared == true
                ) ?? ""),
                amount: Text(group.standardMonthlyBudget > 0
                    ? group.standardMonthlyBudget.formatted(.currency(code: group.currencyRawValue))
                    : ""),
                note: group.standardMonthlyBudget > 0 ? Text("je Monat") : nil
            )
            if !isReordering {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }

    private func actionRow(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                SettingsRowLabel(title: title, symbol: symbol)
                Spacer()
                SettingsChevron()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// What an area's row says about who can see it.
enum AreaSharingSubtitle {
    /// Nil while the account cannot say.
    static func text(for status: AccountAreaStatus, knownShared: Bool) -> String? {
        switch status {
        case .owner(let others) where others > 0: String(localized: "Geteilt mit \(others)")
        case .owner, .signedOut, .notInAccount: String(localized: "Nur du")
        case .member: String(localized: "Geteilt")
        case .checking, .unknown: knownShared ? String(localized: "Geteilt") : nil
        }
    }
}

/// The archived areas, on a page of their own.
private struct ArchivedAreasView: View {
    @Environment(\.modelContext) private var modelContext

    @Query(
        filter: #Predicate<BudgetGroup> { !$0.isArchived }
    ) private var groups: [BudgetGroup]

    @Query(
        filter: #Predicate<BudgetGroup> { $0.isArchived },
        sort: [SortDescriptor<BudgetGroup>(\.updatedAt, order: .reverse)]
    ) private var archivedGroups: [BudgetGroup]

    @State private var editingGroup: BudgetGroup?
    @State private var saveErrorMessage: String?

    var body: some View {
        List {
            ForEach(archivedGroups) { group in
                AdaptiveStack {
                    IconTile(symbol: group.iconName, color: Color(hexString: group.iconColorHex), size: 34)
                    Text(group.name)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("Wiederherstellen") {
                        restore(group)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.tint)
                    if !BudgetGroup.isPermanent(group, among: groups + archivedGroups) {
                        Button {
                            // The area's page knows what removing it means.
                            editingGroup = group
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
        .overlay {
            if archivedGroups.isEmpty {
                ContentUnavailableView("Keine archivierten Bereiche", systemImage: "archivebox")
            }
        }
        .navigationTitle("Archivierte Bereiche")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheet(item: $editingGroup) { group in
            BudgetGroupEditorView(group: group)
        }
        .saveErrorAlert(message: $saveErrorMessage)
    }

    private func restore(_ group: BudgetGroup) {
        do {
            try SwiftDataBudgetGroupRepository(modelContext: modelContext)
                .restore(group, sortOrder: groups.count)
        } catch {
            saveErrorMessage = String(localized: "Der Budgetbereich konnte nicht wiederhergestellt werden.")
        }
    }
}
