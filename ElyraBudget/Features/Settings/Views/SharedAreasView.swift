import SwiftData
import SwiftUI

/// Sharing of all areas in one place. The same pages as in an area itself.
struct SharedAreasView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(
        filter: #Predicate<BudgetGroup> { !$0.isArchived },
        sort: [SortDescriptor<BudgetGroup>(\.sortOrder), SortDescriptor<BudgetGroup>(\.createdAt)]
    )
    private var areas: [BudgetGroup]
    @Query private var allGroups: [BudgetGroup]

    @State private var sharedArea: BudgetGroup?
    /// The area whose page was closed by leaving it.
    @State private var leftArea: BudgetGroup?
    @State private var showingJoin = false

    /// "Persönlich" is never shared.
    private var shareable: [BudgetGroup] {
        areas.filter { !$0.isPersonal(among: allGroups) }
    }

    var body: some View {
        Form {
            Section {
                ForEach(shareable) { area in
                    Button {
                        sharedArea = area
                    } label: {
                        HStack(spacing: 12) {
                            IconBadgeView(iconName: area.iconName, color: Color(hexString: area.iconColorHex), size: 34)
                            Text(area.name)
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "person.2.badge.plus")
                                .foregroundStyle(.tint)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Teilen & Mitglieder")
                    AreaSharingNotice(household: area.id)
                }
            } header: {
                Text("Gemeinsam nutzen")
            } footer: {
                Text("„Persönlich“ lässt sich nicht teilen. Zum gemeinsamen Nutzen lege einen eigenen Bereich an.")
            }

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
        .navigationTitle("Geteilte Bereiche")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheet(item: $sharedArea, onDismiss: removeLeftArea) { area in
            AccountSharingView(group: area) { leftArea = area }
        }
        .sheet(isPresented: $showingJoin) {
            AccountJoinView()
        }
    }

    /// Only once the page is gone, so it never shows a removed area.
    private func removeLeftArea() {
        guard let area = leftArea else { return }
        leftArea = nil
        AreaRemoval.leave.perform(on: area, context: modelContext)
    }
}
