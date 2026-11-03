import SwiftData
import SwiftUI
import os

struct SavingsView: View {
    @Binding private var addRequested: Bool
    @Binding private var reserveRequested: Bool
    @Binding private var managementRequested: Bool
    @Binding private var archiveRequested: Bool
    @Binding private var selectedDate: Date
    @Binding private var selectedGroup: BudgetGroup?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.appCurrencyCode) private var currencyCode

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
        addRequested: Binding<Bool> = .constant(false),
        reserveRequested: Binding<Bool> = .constant(false),
        managementRequested: Binding<Bool> = .constant(false),
        archiveRequested: Binding<Bool> = .constant(false),
        selectedDate: Binding<Date> = .constant(.now),
        selectedGroup: Binding<BudgetGroup?> = .constant(nil)
    ) {
        _addRequested = addRequested
        _reserveRequested = reserveRequested
        _managementRequested = managementRequested
        _archiveRequested = archiveRequested
        _selectedDate = selectedDate
        _selectedGroup = selectedGroup
    }

    private var selectedMonthEnd: Date {
        let calendar = Calendar.autoupdatingCurrent
        let interval = calendar.dateInterval(of: .month, for: selectedDate)
        return interval?.end.addingTimeInterval(-1) ?? selectedDate
    }

    private var groupedGoals: [SavingsGoal] {
        guard let selectedGroup else { return goals }
        return goals.filter { $0.group === selectedGroup }
    }

    private var visibleGoals: [SavingsGoal] {
        groupedGoals.filter { $0.createdAt <= selectedMonthEnd }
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
            if visibleGoals.isEmpty {
                emptyState
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else {
                content
                    .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.3), value: visibleGoals.isEmpty)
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
        .sheet(item: $detailGoal) { goal in
            SavingsGoalDetailView(
                goal: goal,
                currencyCode: currencyCode,
                onEdit: {
                    detailGoal = nil
                    savingsEditorRequest = SavingsEditorRequest(
                        goal: goal,
                        type: goal.type,
                        group: selectedGroup
                    )
                },
                onContribute: { kind in
                    detailGoal = nil
                    contributionRequest = SavingsContributionRequest(goal: goal, kind: kind)
                }
            )
        }
        .alert(
            "In den Archiv verschieben?",
            isPresented: archiveConfirmationIsPresented,
            presenting: goalToArchive
        ) { goal in
            Button("Archivieren") { archive(goal) }
            Button("Abbrechen", role: .cancel) { goalToArchive = nil }
        } message: { goal in
            Text("„\(goal.name)“ bleibt erhalten und kann später im Archiv wiederhergestellt werden.")
        }
        .alert(
            "Sparziel löschen?",
            isPresented: deleteConfirmationIsPresented,
            presenting: goalToDelete
        ) { goal in
            Button("Löschen", role: .destructive) { delete(goal) }
            Button("Abbrechen", role: .cancel) { goalToDelete = nil }
        } message: { goal in
            Text("„\(goal.name)“ und seine Einzahlungen werden dauerhaft gelöscht.")
        }
        .saveErrorAlert(message: $saveErrorMessage)
        .task {
            migrateLegacyGoals()
        }
        .onChange(of: addRequested) { _, requested in
            guard requested else { return }
            openEditor(for: .goal)
            addRequested = false
        }
        .onChange(of: reserveRequested) { _, requested in
            guard requested else { return }
            openEditor(for: .reserve)
            reserveRequested = false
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

    private var content: some View {
        List {
            let activeGoals = visibleGoals.filter { $0.type == .goal }
            let reserves = visibleGoals.filter { $0.type == .reserve }

            if !activeGoals.isEmpty {
                Section("Sparziele") { }
                ForEach(activeGoals) { goal in
                    Section { goalRow(goal) }
                }
            }
            if !reserves.isEmpty {
                Section("Freie Rücklagen") { }
                ForEach(reserves) { goal in
                    Section { goalRow(goal) }
                }
            }
            if visibleGoals.isEmpty {
                Section {
                    Text("Noch keine aktiven Sparziele oder freien Rücklagen.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        #else
        .listStyle(.inset)
        .frame(maxWidth: 1_120)
        .frame(maxWidth: .infinity)
        #endif
    }

    @ViewBuilder
    private func goalRow(_ goal: SavingsGoal) -> some View {
        SavingsGoalCardView(
            goal: goal,
            currencyCode: currencyCode,
            asOf: selectedMonthEnd,
            contribute: {
                contributionRequest = SavingsContributionRequest(goal: goal, kind: .deposit)
            }
        )
        .contentShape(Rectangle())
        .onTapGesture {
            detailGoal = goal
        }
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
        .swipeActions {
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
            Menu("Hinzufügen") {
                Button("Neues Sparziel") { openEditor(for: .goal) }
                Button("Neue freie Rücklage") { openEditor(for: .reserve) }
            }
            .buttonStyle(.borderedProminent)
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

    private func moveGoals(from source: IndexSet, to destination: Int) {
        var reordered = goals
        reordered.move(fromOffsets: source, toOffset: destination)
        for (index, goal) in reordered.enumerated() {
            goal.sortOrder = index
            goal.updatedAt = .now
        }
        do { try modelContext.save() }
        catch {
            modelContext.rollback()
            saveErrorMessage = error.localizedDescription
        }
    }

    private func openEditor(for type: SavingsGoalType) {
        savingsEditorRequest = SavingsEditorRequest(
            goal: nil,
            type: type,
            group: selectedGroup
        )
    }

    private func migrateLegacyGoals() {
        let legacyGoals = goals.filter { $0.type == .goal && $0.targetAmount == nil }
        guard !legacyGoals.isEmpty else { return }

        for goal in legacyGoals {
            goal.type = .reserve
            goal.updatedAt = .now
        }
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            AppLogger.persistence.error("Legacy-Sparziele konnten nicht migriert werden: \(error.localizedDescription)")
        }
    }

    private func archive(_ goal: SavingsGoal) {
        goal.isArchived = true
        goal.updatedAt = .now
        do { try modelContext.save() }
        catch {
            modelContext.rollback()
            saveErrorMessage = error.localizedDescription
        }
        goalToArchive = nil
    }

    private func delete(_ goal: SavingsGoal) {
        let groupID = goal.group?.id
        let contributionIDs = (goal.contributions ?? []).map(\.id)
        do {
            try SavingsGoalDeletionService.detachTransactions(
                for: goal,
                modelContext: modelContext
            )
        } catch {
            modelContext.rollback()
            saveErrorMessage = error.localizedDescription
            goalToDelete = nil
            return
        }
        modelContext.delete(goal)
        if let groupID {
            CloudKitSharedAreaService.prepareDeletion(key: goal.id.uuidString, kind: .savingsGoal, groupID: groupID, modelContext: modelContext)
            for contributionID in contributionIDs {
                CloudKitSharedAreaService.prepareDeletion(key: contributionID.uuidString, kind: .contribution, groupID: groupID, modelContext: modelContext)
            }
        }
        do {
            try modelContext.save()
            if let groupID {
                CloudKitSharedAreaService.finalizeDeletion(key: goal.id.uuidString, kind: .savingsGoal, groupID: groupID)
                for contributionID in contributionIDs {
                    CloudKitSharedAreaService.finalizeDeletion(key: contributionID.uuidString, kind: .contribution, groupID: groupID)
                }
            }
        }
        catch {
            modelContext.rollback()
            saveErrorMessage = error.localizedDescription
        }
        goalToDelete = nil
    }
}

#Preview {
    SavingsView()
        .modelContainer(for: [UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self, Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self, SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self], inMemory: true)
}
