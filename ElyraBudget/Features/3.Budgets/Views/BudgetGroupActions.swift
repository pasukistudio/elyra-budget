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

    @Environment(ProAccessManager.self) private var proAccess
    @State private var sharing = false
    @State private var inviting = false
    @State private var left = false
    @State private var takingOver = false
    @State private var confirmingTakeOver = false
    @State private var showingProUpgrade = false

    private var isParticipant: Bool { group.isICloudParticipant }

    /// An area that is already shared over iCloud stays manageable.
    private var staysPrivate: Bool {
        group.isPersonal && !CloudKitSharedAreaService.isShared(groupID: group.id)
    }

    var body: some View {
        if staysPrivate {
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
                if AppRuntimeConfiguration.isAccountSwitched {
                    // Members may look and leave without Pro.
                    inviting = true
                } else if proAccess.hasPro {
                    sharing = true
                } else {
                    showingProUpgrade = true
                }
            } label: {
                Label(
                    AppRuntimeConfiguration.isAccountSwitched ? "Teilen & Mitglieder" : "Bereich teilen",
                    systemImage: "person.2.badge.plus"
                )
            }
            .sheet(isPresented: $sharing) {
                NavigationStack {
                    CloudKitSharingView(group: group)
                        .ignoresSafeArea()
                        .navigationTitle("Bereich teilen")
                        #if os(iOS)
                        .navigationBarTitleDisplayMode(.inline)
                        #endif
                }
            }
            #if ACCOUNT
            .sheet(isPresented: $inviting, onDismiss: { if left { remove(.leave) } }) {
                AccountSharingView(group: group) { left = true }
            }
            #endif
            .sheet(isPresented: $takingOver) {
                NavigationStack {
                    CloudKitSharingView(group: group, takeOverOwnership: true)
                        .ignoresSafeArea()
                        .navigationTitle("Auf mein Konto verschieben")
                        #if os(iOS)
                        .navigationBarTitleDisplayMode(.inline)
                        #endif
                }
            }
            .alert("Auf dein iCloud-Konto verschieben?", isPresented: $confirmingTakeOver) {
                Button("Verschieben") {
                    if proAccess.hasPro {
                        takingOver = true
                    } else {
                        showingProUpgrade = true
                    }
                }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Der Bereich wird danach in deinem iCloud-Speicher abgelegt und zählt zu deinem Speicherplatz. Lade die andere Person anschließend erneut ein. Sobald sie die Einladung annimmt, wird ihr alter Bereich gelöscht und ihr Speicher frei. Bis dahin wird nicht zwischen euch synchronisiert. Deine Daten bleiben erhalten.")
            }
            .sheet(isPresented: $showingProUpgrade) {
                ProUpgradeView(feature: "Geteilte Budgetbereiche")
            }
            if !AppRuntimeConfiguration.isAccountSwitched, isParticipant {
                Button {
                    confirmingTakeOver = true
                } label: {
                    Label("Auf mein iCloud-Konto verschieben", systemImage: "icloud.and.arrow.up")
                }
            }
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

    private var isParticipant: Bool { group.isICloudParticipant }

    private var removalTitle: String {
        isParticipant ? "Bereich verlassen" : "Bereich löschen"
    }

    private var removalMessage: String {
        if isParticipant {
            return "Du verlässt \(group.name). Deine lokale Kopie wird entfernt; die Daten der anderen Teilnehmenden bleiben erhalten."
        }
        return "Der Bereich \(group.name) und alle darin enthaltenen Daten werden dauerhaft gelöscht."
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

private extension BudgetGroup {
    /// Member of someone else's iCloud area.
    @MainActor
    var isICloudParticipant: Bool {
        CloudKitSharedAreaService.isShared(groupID: id)
            && !CloudKitSharedAreaService.isSharedAreaOwner(groupID: id)
    }
}
