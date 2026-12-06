import Supabase
import SwiftData
import SwiftUI
import os

extension Notification.Name {
    /// Sent with the area's ID before it is archived or removed, so nothing
    /// keeps showing it.
    static let elyraAreaWillBeRemoved = Notification.Name("elyraBudget.areaWillBeRemoved")
}

enum AreaRemoval {
    case archive
    case delete
    /// Left a shared area of the account; only the local copy goes.
    case leave

    @MainActor
    func perform(on group: BudgetGroup, context: ModelContext) {
        NotificationCenter.default.post(name: .elyraAreaWillBeRemoved, object: group.id)
        let repository = SwiftDataBudgetGroupRepository(modelContext: context)
        Task {
            do {
                switch self {
                case .archive:
                    try repository.archive(group)
                case .delete:
                    try repository.delete(group)
                case .leave:
                    #if ACCOUNT
                    // A running sync must not write its memory back afterwards.
                    while SyncCoordinator.shared.isRunning {
                        try await Task.sleep(for: .milliseconds(200))
                    }
                    let store = SyncStateStore(user: try await BackendClient.shared.auth.session.user.id)
                    try AreaMembers.forget(group, context: context, loadState: store.load, saveState: store.save)
                    #endif
                }
            } catch {
                AppLogger.persistence.error("Bereich konnte nicht entfernt werden: \(error.localizedDescription)")
            }
        }
    }
}

/// Sharing the area, near the top of its page.
struct BudgetGroupSharingSection: View {
    let group: BudgetGroup
    /// The page closes and then carries this out.
    let remove: (AreaRemoval) -> Void

    @State private var inviting = false
    @State private var left = false

    var body: some View {
        if group.isPersonal {
            Section {
                Label("Nur für dich", systemImage: "lock")
                    .foregroundStyle(.secondary)
            } header: {
                Text("Gemeinsam nutzen")
            } footer: {
                Text("„Persönlich“ lässt sich nicht teilen. Zum gemeinsamen Nutzen lege einen eigenen Bereich an.")
            }
        } else {
            sharingSection
        }
    }

    // Sheets and alerts hang on the button: on the section they would be
    // added to every row and close again right after opening.
    private var sharingSection: some View {
        Section("Gemeinsam nutzen") {
            Button {
                // Members may look and leave without Pro.
                inviting = true
            } label: {
                Label("Teilen & Mitglieder", systemImage: "person.2.badge.plus")
            }
            #if ACCOUNT
            .sheet(isPresented: $inviting, onDismiss: { if left { remove(.leave) } }) {
                AccountSharingView(group: group) { left = true }
            }
            #endif
        }
    }
}

/// Archiving and removing, at the end of an area's page.
struct BudgetGroupRemovalSection: View {
    let group: BudgetGroup
    let remove: (AreaRemoval) -> Void

    @Query(filter: #Predicate<BudgetGroup> { !$0.isArchived }) private var activeGroups: [BudgetGroup]
    @Query private var allGroups: [BudgetGroup]
    @State private var confirmingRemoval = false

    private var isLast: Bool {
        activeGroups.count <= 1 && !group.isArchived
    }

    private var removalTitle: String { "Bereich löschen" }

    private var removalMessage: String {
        "Der Bereich \(group.name) und alle darin enthaltenen Daten werden dauerhaft gelöscht."
    }

    var body: some View {
        if BudgetGroup.isPermanent(group, among: allGroups) {
            Section {
            } footer: {
                Text("„Persönlich“ bleibt immer erhalten und lässt sich weder archivieren noch löschen.")
            }
        } else {
            removalSection
        }
    }

    private var removalSection: some View {
        Section {
            if !group.isArchived {
                Button {
                    remove(.archive)
                } label: {
                    Label("Archivieren", systemImage: "archivebox")
                }
                .disabled(isLast)
            }
            #if ACCOUNT
            if AppRuntimeConfiguration.isAccountSwitched {
                AccountAreaRemovalRows(group: group, isLast: isLast, remove: remove)
            } else {
                localRemovalButton
            }
            #else
            localRemovalButton
            #endif
        } footer: {
            if isLast {
                Text("Der letzte aktive Bereich kann nicht archiviert oder gelöscht werden.")
            }
        }
    }
}

extension BudgetGroupRemovalSection {
    /// Before the switch, with iCloud.
    private var localRemovalButton: some View {
        Button(role: .destructive) {
            confirmingRemoval = true
        } label: {
            Label(removalTitle, systemImage: "trash")
        }
        .disabled(isLast)
        .alert("\(removalTitle)?", isPresented: $confirmingRemoval) {
            Button(removalTitle, role: .destructive) { remove(.delete) }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text(removalMessage)
        }
    }
}
