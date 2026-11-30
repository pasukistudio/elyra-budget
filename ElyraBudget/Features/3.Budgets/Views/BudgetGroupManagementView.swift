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

    @State private var sharingGroup: BudgetGroup?
    @State private var takeOverGroup: BudgetGroup?
    @State private var groupPendingTakeOver: BudgetGroup?
    @State private var showingProUpgrade = false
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
                        HStack(spacing: 12) {
                            IconBadgeView(
                                iconName: group.iconName,
                                color: Color(hexString: group.iconColorHex),
                                size: 34
                            )
                            Text(group.name)
                                .foregroundStyle(.primary)
                            Spacer()

                            Menu {
                                Button {
                                    if proAccess.hasPro {
                                        sharingGroup = group
                                    } else {
                                        showingProUpgrade = true
                                    }
                                } label: {
                                    Label("Bereich teilen", systemImage: "person.2.badge.plus")
                                }

                                if isSharedAreaParticipant(group) {
                                    Button {
                                        groupPendingTakeOver = group
                                    } label: {
                                        Label(
                                            "Auf mein iCloud-Konto verschieben",
                                            systemImage: "icloud.and.arrow.up"
                                        )
                                    }
                                }

                                Button {
                                    guard groups.count > 1 else { return }
                                    archive(group)
                                } label: {
                                    Label("Archivieren", systemImage: "archivebox")
                                }
                                .disabled(groups.count == 1)

                                Button(role: .destructive) {
                                    groupPendingDeletion = group
                                } label: {
                                    Label(removalActionTitle(for: group), systemImage: "trash")
                                }
                                .disabled(groups.count == 1)
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .foregroundStyle(.secondary)
                            }
                            .accessibilityLabel("Optionen für \(group.name)")
                        }
                        .contentShape(Rectangle())
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button {
                                guard groups.count > 1 else { return }
                                archive(group)
                            } label: {
                                Label("Archivieren", systemImage: "archivebox")
                            }
                            .tint(.orange)
                            .disabled(groups.count == 1)
                        }
                    }
                    .onMove { source, destination in
                        var reordered = groups
                        reordered.move(fromOffsets: source, toOffset: destination)
                        for (index, group) in reordered.enumerated() {
                            group.sortOrder = index
                            group.updatedAt = .now
                        }
                        do {
                            try modelContext.save()
                        } catch {
                            modelContext.rollback()
                            saveErrorMessage = "Die Reihenfolge konnte nicht gespeichert werden."
                        }
                    }
                    if groups.count == 1 {
                        Text("Der letzte aktive Bereich kann nicht archiviert werden.")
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
                                Button {
                                    groupPendingDeletion = group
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
            #if os(iOS)
            .environment(\.editMode, .constant(.active))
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
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .sheet(item: $sharingGroup) { group in
                NavigationStack {
                    CloudKitSharingView(group: group)
                        .ignoresSafeArea()
                        .navigationTitle("Bereich teilen")
                        #if os(iOS)
                        .navigationBarTitleDisplayMode(.inline)
                        #endif
                }
            }
            .sheet(item: $takeOverGroup) { group in
                NavigationStack {
                    CloudKitSharingView(group: group, takeOverOwnership: true)
                        .ignoresSafeArea()
                        .navigationTitle("Auf mein Konto verschieben")
                        #if os(iOS)
                        .navigationBarTitleDisplayMode(.inline)
                        #endif
                }
            }
            .alert(
                "Auf dein iCloud-Konto verschieben?",
                isPresented: Binding(
                    get: { groupPendingTakeOver != nil },
                    set: { if !$0 { groupPendingTakeOver = nil } }
                )
            ) {
                Button("Verschieben") {
                    guard proAccess.hasPro else {
                        groupPendingTakeOver = nil
                        showingProUpgrade = true
                        return
                    }
                    takeOverGroup = groupPendingTakeOver
                    groupPendingTakeOver = nil
                }
                Button("Abbrechen", role: .cancel) {
                    groupPendingTakeOver = nil
                }
            } message: {
                Text("Der Bereich wird danach in deinem iCloud-Speicher abgelegt und zählt zu deinem Speicherplatz. Lade die andere Person anschließend erneut ein. Sobald sie die Einladung annimmt, wird ihr alter Bereich gelöscht und ihr Speicher frei. Bis dahin wird nicht zwischen euch synchronisiert. Deine Daten bleiben erhalten.")
            }
            .sheet(isPresented: $showingProUpgrade) {
                ProUpgradeView(feature: "Geteilte Budgetbereiche")
            }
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

    private func archive(_ group: BudgetGroup) {
        guard groups.count > 1 else {
            saveErrorMessage = "Mindestens ein Budgetbereich muss aktiv bleiben."
            return
        }

        group.isArchived = true
        group.updatedAt = .now
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            saveErrorMessage = "Der Budgetbereich konnte nicht archiviert werden."
        }
    }

    private func delete(_ group: BudgetGroup) {
        guard !groups.isEmpty else {
            saveErrorMessage = "Mindestens ein Budgetbereich muss aktiv bleiben."
            return
        }

        let groupID = group.id
        var deletedRecords: [(String, SharedBudgetAreaRecordKind)] = []
        deletedRecords += (group.monthlyAllocations ?? []).map {
            (CloudKitSharedAreaService.allocationKey(for: $0.monthStart), .allocation)
        }
        deletedRecords += (group.budgets ?? []).map { ($0.id.uuidString, .budget) }
        deletedRecords += (group.fixedCosts ?? []).map { ($0.id.uuidString, .fixedCost) }
        deletedRecords += (group.savingsGoals ?? []).flatMap { goal in
            [(goal.id.uuidString, SharedBudgetAreaRecordKind.savingsGoal)]
                + (goal.contributions ?? []).map { ($0.id.uuidString, .contribution) }
        }
        deletedRecords += (group.transactions ?? []).map { ($0.id.uuidString, .transaction) }

        for allocation in group.monthlyAllocations ?? [] {
            modelContext.delete(allocation)
        }
        for contribution in (group.savingsGoals ?? []).flatMap({ $0.contributions ?? [] }) {
            modelContext.delete(contribution)
        }
        for budget in group.budgets ?? [] {
            modelContext.delete(budget)
        }
        for fixedCost in group.fixedCosts ?? [] {
            modelContext.delete(fixedCost)
        }
        for savingsGoal in group.savingsGoals ?? [] {
            modelContext.delete(savingsGoal)
        }
        for transaction in group.transactions ?? [] {
            modelContext.delete(transaction)
        }

        let wasSelected = selectedGroup?.id == group.id
        if wasSelected {
            selectedGroup = nil
        }
        modelContext.delete(group)

        for (key, kind) in deletedRecords {
            CloudKitSharedAreaService.prepareDeletion(
                key: key,
                kind: kind,
                groupID: groupID,
                modelContext: modelContext
            )
        }

        do {
            try modelContext.save()
            for (key, kind) in deletedRecords {
                CloudKitSharedAreaService.finalizeDeletion(
                    key: key,
                    kind: kind,
                    groupID: groupID
                )
            }
            if CloudKitSharedAreaService.isShared(groupID: groupID) {
                CloudKitSharedAreaService.suppressSharedArea(groupID: groupID)
                Task {
                    do {
                        try await CloudKitSharedAreaService.deleteSharedArea(groupID: groupID)
                    } catch {
                        AppLogger.persistence.error(
                            "Geteilter Budgetbereich konnte nicht aus CloudKit gelöscht werden: \(error.localizedDescription)"
                        )
                    }
                }
            }
        } catch {
            modelContext.rollback()
            if wasSelected {
                selectedGroup = group
            }
            saveErrorMessage = "Der Bereich konnte nicht gelöscht werden."
        }
    }

    private func restore(_ group: BudgetGroup) {
        group.isArchived = false
        group.updatedAt = .now
        group.sortOrder = groups.count
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            saveErrorMessage = "Der Budgetbereich konnte nicht wiederhergestellt werden."
        }
    }
}
