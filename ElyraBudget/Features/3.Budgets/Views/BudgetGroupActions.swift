import Supabase
import SwiftData
import SwiftUI
import os

extension Notification.Name {
    /// Sent with the area's ID before it is archived or removed, so nothing
    /// keeps showing it.
    static let elyraAreaWillBeRemoved = Notification.Name("elyraBudget.areaWillBeRemoved")
    /// Sent with the area's ID when archiving or removing did not work. The
    /// text for the person is in `userInfo["message"]`.
    static let elyraAreaRemovalFailed = Notification.Name("elyraBudget.areaRemovalFailed")
}

enum AreaRemoval {
    case archive
    case delete
    /// Left a shared area of the account; only the local copy goes.
    case leave

    /// The area is hidden first. If the work fails, the person is told and the
    /// area is shown again.
    @MainActor
    @discardableResult
    func perform(on group: BudgetGroup, context: ModelContext) -> Task<Void, Never> {
        NotificationCenter.default.post(name: .elyraAreaWillBeRemoved, object: group.id)
        let repository = SwiftDataBudgetGroupRepository(modelContext: context)
        let id = group.id
        return Task {
            do {
                switch self {
                case .archive:
                    try repository.archive(group)
                case .delete:
                    try repository.delete(group)
                case .leave:
                    let store = SyncStateStore(user: try await BackendClient.shared.auth.session.user.id)
                    // A running sync must not write its memory back afterwards.
                    try await SyncCoordinator.shared.exclusively {
                        try AreaMembers.forget(group, context: context, loadState: store.load, saveState: store.save)
                    }
                }
            } catch {
                AppLogger.persistence.error("Bereich konnte nicht entfernt werden: \(error.localizedDescription)")
                NotificationCenter.default.post(
                    name: .elyraAreaRemovalFailed,
                    object: id,
                    userInfo: ["message": ServerMessage.german(error)]
                )
            }
        }
    }
}

/// Sharing the area, near the top of its page.
struct BudgetGroupSharingSection: View {
    let group: BudgetGroup
    /// The page closes and then carries this out.
    let remove: (AreaRemoval) -> Void

    @Query private var allGroups: [BudgetGroup]
    @State private var inviting = false
    @State private var left = false

    var body: some View {
        if group.isPersonal(among: allGroups) {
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
            .sheet(isPresented: $inviting, onDismiss: { if left { remove(.leave) } }) {
                AccountSharingView(group: group) { left = true }
            }
            AreaSharingNotice(household: group.id)
        }
    }
}

/// Archiving and removing, at the end of an area's page.
struct BudgetGroupRemovalSection: View {
    let group: BudgetGroup
    let remove: (AreaRemoval) -> Void

    @Query(filter: #Predicate<BudgetGroup> { !$0.isArchived }) private var activeGroups: [BudgetGroup]
    @Query private var allGroups: [BudgetGroup]

    private var isLast: Bool {
        activeGroups.count <= 1 && !group.isArchived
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
            AccountAreaRemovalRows(group: group, isLast: isLast, remove: remove)
        } footer: {
            if isLast {
                Text("Der letzte aktive Bereich kann nicht archiviert oder gelöscht werden.")
            }
        }
    }
}
