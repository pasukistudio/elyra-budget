import SwiftData
import SwiftUI
import os

struct SavingsView: View {
    @Binding private var managementRequested: Bool
    @Binding private var archiveRequested: Bool
    @Binding private var selectedGroup: BudgetGroup?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.appCurrencyCode) private var currencyCode
    @Environment(\.dynamicTypeSize) private var typeSize

    @Query(
        filter: #Predicate<SavingsGoal> { !$0.isArchived },
        sort: [
            SortDescriptor<SavingsGoal>(\.sortOrder),
            SortDescriptor<SavingsGoal>(\.createdAt)
        ]
    )
    private var goals: [SavingsGoal]

    @Query(filter: #Predicate<SavingsGoal> { $0.isArchived })
    private var archivedGoals: [SavingsGoal]

    @Query(
        filter: #Predicate<Budget> { !$0.isArchived },
        sort: [
            SortDescriptor<Budget>(\.sortOrder),
            SortDescriptor<Budget>(\.createdAt)
        ]
    )
    private var budgets: [Budget]

    @State private var savingsEditorRequest: SavingsEditorRequest?
    @State private var showingManagement = false
    @State private var showingArchived = false
    @State private var contributionRequest: SavingsContributionRequest?
    @State private var detailGoal: SavingsGoal?
    @State private var goalToArchive: SavingsGoal?
    @State private var goalToDelete: SavingsGoal?
    @State private var saveErrorMessage: String?

    init(
        managementRequested: Binding<Bool> = .constant(false),
        archiveRequested: Binding<Bool> = .constant(false),
        selectedGroup: Binding<BudgetGroup?> = .constant(nil)
    ) {
        _managementRequested = managementRequested
        _archiveRequested = archiveRequested
        _selectedGroup = selectedGroup
    }

    private var groupedGoals: [SavingsGoal] {
        guard let selectedGroup else { return goals }
        return goals.filter { $0.group === selectedGroup }
    }

    private var visibleArchivedGoals: [SavingsGoal] {
        guard let selectedGroup else { return archivedGoals }
        return archivedGoals.filter { $0.group === selectedGroup }
    }

    private var visibleBudgets: [Budget] {
        guard let selectedGroup else { return budgets }
        return budgets.filter { $0.group === selectedGroup }
    }

    var body: some View {
        Group {
            if groupedGoals.isEmpty {
                emptyState
                    .underRootHeader()
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else {
                content
                    .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.3), value: groupedGoals.isEmpty)
        .sheet(item: $savingsEditorRequest) { request in
            if request.type == .goal {
                SavingsGoalEditorView(goal: request.goal, budgets: visibleBudgets, type: .goal, group: request.group)
            } else {
                FreeReserveEditorView(reserve: request.goal, budgets: visibleBudgets, group: request.group)
            }
        }
        .sheet(isPresented: $showingManagement) {
            SavingsManagementView(goals: groupedGoals, archivedGoals: visibleArchivedGoals, budgets: visibleBudgets)
        }
        .sheet(isPresented: $showingArchived) {
            ArchivedSavingsView(goals: visibleArchivedGoals)
        }
        .sheet(item: $contributionRequest) { request in
            SavingsContributionEditorView(
                goal: request.goal,
                budgets: visibleBudgets,
                kind: request.kind
            )
        }
        .navigationDestination(item: $detailGoal) { goal in
            SavingsGoalDetailView(
                goal: goal,
                currencyCode: currencyCode,
                budgets: visibleBudgets,
                group: selectedGroup
            )
        }
        // Archived or removed by a sync, or another area was chosen.
        .onChange(of: groupedGoals.map(\.persistentModelID)) {
            guard let detailGoal, !groupedGoals.contains(where: { $0 === detailGoal }) else { return }
            self.detailGoal = nil
        }
        .alert(
            "Ins Archiv verschieben?",
            isPresented: archiveConfirmationIsPresented,
            presenting: goalToArchive
        ) { goal in
            Button("Archivieren") { archive(goal) }
            Button("Abbrechen", role: .cancel) { goalToArchive = nil }
        } message: { goal in
            Text("„\(goal.name)“ bleibt erhalten und kann später im Archiv wiederhergestellt werden.")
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
        .task {
            migrateLegacyGoals()
        }
        .onChange(of: managementRequested) { _, requested in
            guard requested else { return }
            showingManagement = true
            managementRequested = false
        }
        .onChange(of: archiveRequested) { _, requested in
            guard requested else { return }
            showingArchived = true
            archiveRequested = false
        }
    }

    /// Goals and reserves of this area in the shown currency. Without a chosen
    /// area, the totals must not add up different currencies.
    private var countedGoals: [SavingsGoal] {
        SavingsFigures.counted(goals, selected: selectedGroup, currencyCode: currencyCode)
    }

    private var content: some View {
        List {
            let activeGoals = groupedGoals.filter { $0.type == .goal }
            let reserves = groupedGoals.filter { $0.type == .reserve }

            RootHeaderSection()

            Section { summary }

            goalSections(activeGoals, title: Text("Sparziele"))
            goalSections(reserves, title: Text("Freie Rücklagen"))

            Section {
                addButtons
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .designContentWidth()
    }

    private var summary: some View {
        AdaptiveStack {
            StatValue(
                title: Text("Gespart"),
                value: Text(SavingsFigures.saved(countedGoals), format: .currency(code: currencyCode)),
                color: DesignColor.saving
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            StatValue(
                title: Text("Sparrate je Monat"),
                value: Text(SavingsFigures.monthlyRate(countedGoals), format: .currency(code: currencyCode))
            )
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
    }

    /// One card per goal, the heading above the first one.
    @ViewBuilder
    private func goalSections(_ items: [SavingsGoal], title: Text) -> some View {
        ForEach(items) { goal in
            Section {
                goalRow(goal)
            } header: {
                if goal === items.first {
                    SectionTitle(title: title)
                        .foregroundStyle(.primary)
                        .textCase(nil)
                        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 6, trailing: 0))
                }
            }
        }
    }

    /// Side by side while both titles fit whole, else one below the other.
    private var addButtons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                addButton("Sparziel", type: .goal, keepsWidth: true)
                addButton("Freie Rücklage", type: .reserve, keepsWidth: true)
            }
            VStack(spacing: 8) {
                addButton("Sparziel", type: .goal)
                addButton("Freie Rücklage", type: .reserve)
            }
        }
        .controlSize(.large)
    }

    private func addButton(_ title: LocalizedStringKey, type: SavingsGoalType, keepsWidth: Bool = false) -> some View {
        Button { openEditor(for: type) } label: {
            Label(title, systemImage: "plus")
                .labelStyle(.button)
                // The longer title gets more than half of the row.
                .fixedSize(horizontal: keepsWidth, vertical: false)
                .frame(maxWidth: .infinity)
        }
        .designButtonStyle()
    }

    private func goalRow(_ goal: SavingsGoal) -> some View {
        SavingsGoalCardView(
            goal: goal,
            currencyCode: currencyCode,
            open: { detailGoal = goal },
            contribute: {
                contributionRequest = SavingsContributionRequest(goal: goal, kind: .deposit)
            }
        )
        .contextMenu {
            Button {
                savingsEditorRequest = SavingsEditorRequest(
                    goal: goal,
                    type: goal.type,
                    group: selectedGroup
                )
            } label: {
                Label("Bearbeiten", systemImage: "pencil")
            }

            Button {
                goalToArchive = goal
            } label: {
                Label("Archivieren", systemImage: "archivebox")
            }

            Divider()

            Button(role: .destructive) {
                goalToDelete = goal
            } label: {
                Label("Löschen", systemImage: "trash")
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                goalToDelete = goal
            } label: {
                Label("Löschen", systemImage: "trash")
            }
            .tint(.red)
            Button {
                goalToArchive = goal
            } label: {
                Label("Archivieren", systemImage: "archivebox")
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Noch keine Sparziele", systemImage: "banknote")
        } description: {
            Text("Lege Sparziele oder freie Rücklagen an und behalte deine Fortschritte im Blick.")
        } actions: {
            // The same buttons as below the goals. The place for actions is
            // narrow; at usual text sizes they take what their words need.
            addButtons
                .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
        }
    }

    private var archiveConfirmationIsPresented: Binding<Bool> {
        Binding(
            get: { goalToArchive != nil },
            set: { if !$0 { goalToArchive = nil } }
        )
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

    private func openEditor(for type: SavingsGoalType) {
        savingsEditorRequest = SavingsEditorRequest(
            goal: nil,
            type: type,
            group: selectedGroup
        )
    }

    private func migrateLegacyGoals() {
        do {
            try repository.migrateLegacyGoals(goals)
        } catch {
            AppLogger.persistence.error("Legacy-Sparziele konnten nicht migriert werden: \(error.localizedDescription)")
        }
    }

    private func archive(_ goal: SavingsGoal) {
        do {
            try repository.setArchived(true, for: goal)
        } catch {
            saveErrorMessage = error.localizedDescription
        }
        goalToArchive = nil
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

#Preview {
    SavingsView()
        .modelContainer(for: [UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self, Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self, SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self], inMemory: true)
}
