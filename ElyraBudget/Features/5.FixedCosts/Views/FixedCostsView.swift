import SwiftData
import SwiftUI
import os

private struct FixedCostEditorRequest: Identifiable {
    let id = UUID()
    let fixedCost: FixedCost?
}

struct FixedCostsView: View {
    @Binding private var selectedGroup: BudgetGroup?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.appCurrencyCode) private var currencyCode
    @Environment(BookingUndo.self) private var bookingUndo: BookingUndo?

    @Query(sort: [SortDescriptor<FixedCost>(\.createdAt)])
    private var fixedCosts: [FixedCost]

    @Query(
        filter: #Predicate<Budget> { !$0.isArchived },
        sort: [
            SortDescriptor<Budget>(\.sortOrder),
            SortDescriptor<Budget>(\.createdAt)
        ]
    )
    private var budgets: [Budget]

    @Query(sort: [SortDescriptor<Transaction>(\.date)])
    private var transactions: [Transaction]

    @Query(sort: [SortDescriptor<SavingsGoal>(\.createdAt)])
    private var savingsGoals: [SavingsGoal]

    @Query(sort: [SortDescriptor<SavingsContribution>(\.date)])
    private var savingsContributions: [SavingsContribution]

    @State private var fixedCostEditorRequest: FixedCostEditorRequest?
    @State private var savingsGoalFromFixedCost: FixedCost?
    @State private var showingSavingsGoalEditor = false
    @State private var fixedCostToDelete: FixedCost?
    @State private var historyFixedCost: FixedCost?
    @State private var specialPaymentFixedCost: FixedCost?
    @State private var saveErrorMessage: String?

    init(
        selectedGroup: Binding<BudgetGroup?> = .constant(nil)
    ) {
        _selectedGroup = selectedGroup
    }

    private var visibleFixedCosts: [FixedCost] {
        let costs = selectedGroup.map { group in fixedCosts.filter { $0.group === group } } ?? fixedCosts
        return FixedCost.inDisplayOrder(costs)
    }

    private var visibleBudgets: [Budget] {
        guard let selectedGroup else { return budgets }
        return budgets.filter { $0.group === selectedGroup }
    }

    var body: some View {
        Group {
            if visibleFixedCosts.isEmpty {
                emptyState
                    .underRootHeader()
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else {
                content
                    .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.3), value: visibleFixedCosts.isEmpty)
        .sheet(item: $fixedCostEditorRequest) { request in
            FixedCostEditorView(fixedCost: request.fixedCost, budgets: visibleBudgets, group: selectedGroup)
        }
        .sheet(isPresented: $showingSavingsGoalEditor) {
            SavingsGoalEditorView(
                goal: savingsGoalFromFixedCost?.activeSavingsGoal,
                budgets: visibleBudgets,
                type: .goal,
                group: savingsGoalFromFixedCost?.group ?? selectedGroup,
                linkedFixedCost: savingsGoalFromFixedCost?.activeSavingsGoal == nil ? savingsGoalFromFixedCost : nil
            )
        }
        .sheet(item: $specialPaymentFixedCost) { fixedCost in
            SpecialPaymentView(fixedCost: fixedCost)
        }
        .sheet(item: $historyFixedCost) { fixedCost in
            FixedCostHistoryView(fixedCost: fixedCost)
        }
        .alert(
            "Fixkosten löschen?",
            isPresented: deleteConfirmationIsPresented,
            presenting: fixedCostToDelete
        ) { fixedCost in
            Button("Löschen", role: .destructive) { delete(fixedCost) }
            Button("Abbrechen", role: .cancel) { fixedCostToDelete = nil }
        } message: { fixedCost in
            Text(verbatim: DeletionMessage.fixedCost(title: fixedCost.title))
        }
        .saveErrorAlert(message: $saveErrorMessage)
    }

    private var content: some View {
        let figures = FixedCostFigures(costs: visibleFixedCosts, transactions: transactions)
        return List {
            RootHeaderSection()

            Section { summary(figures) }

            if !figures.due.isEmpty {
                Section {
                    dueCard(figures.due)
                } header: {
                    header(Text("Fällig"), trailing: Text(figures.due.count, format: .number))
                }
            }

            ForEach(figures.plans) { fixedCost in
                Section {
                    InstallmentCard(
                        fixedCost: fixedCost,
                        figures: figures,
                        currencyCode: currencyCode,
                        open: { edit(fixedCost) },
                        specialPayment: { specialPaymentFixedCost = fixedCost }
                    )
                    .modifier(actions(for: fixedCost))
                } header: {
                    if fixedCost === figures.plans.first {
                        header(
                            Text("Ratenzahlungen"),
                            trailing: Text("Noch \(figures.openInPlans.formatted(.currency(code: currencyCode))) offen")
                        )
                    }
                }
            }

            rows(figures.active, title: Text("Aktiv"), figures: figures)
            rows(figures.paused, title: Text("Pausiert"), figures: figures)
            rows(figures.paidOff, title: Text("Abbezahlt"), figures: figures)

            Section {
                Button { fixedCostEditorRequest = FixedCostEditorRequest(fixedCost: nil) } label: {
                    Label("Fixkosten oder Rate hinzufügen", systemImage: "plus")
                        .labelStyle(.button)
                        .frame(maxWidth: .infinity)
                }
                .designButtonStyle()
                .controlSize(.large)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .designContentWidth()
    }

    private func summary(_ figures: FixedCostFigures) -> some View {
        AdaptiveStack {
            StatValue(
                title: Text("Monatlich"),
                value: Text(figures.monthly, format: .currency(code: currencyCode)),
                color: DesignColor.fixedCost
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            StatValue(
                title: Text("Nächste 12 Monate"),
                value: Text(figures.yearly, format: .currency(code: currencyCode))
            )
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
    }

    /// One row, so no lines run between the entries; only one before the
    /// button for all of them.
    private func dueCard(_ items: [FixedCostDueItem]) -> some View {
        VStack(spacing: 6) {
            ForEach(items) { item in
                DueFixedCostRow(item: item, currencyCode: currencyCode) { book(item) }
            }
            if items.count > 1 {
                Divider()
                Button("Alle zum Fälligkeitstag buchen") { bookAll(items) }
                    .font(.subheadline.weight(.semibold))
                    // Otherwise a tap on the row presses it.
                    .buttonStyle(.borderless)
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .padding(.top, 6)
            }
        }
    }

    private func header(_ title: Text, trailing: Text? = nil) -> some View {
        SectionTitle(title: title, trailing: trailing)
            .foregroundStyle(.primary)
            .textCase(nil)
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 6, trailing: 0))
    }

    @ViewBuilder
    private func rows(_ costs: [FixedCost], title: Text, figures: FixedCostFigures) -> some View {
        if !costs.isEmpty {
            Section {
                ForEach(costs) { fixedCost in
                    Button { edit(fixedCost) } label: {
                        FixedCostRow(fixedCost: fixedCost, figures: figures, currencyCode: currencyCode)
                            .contentShape(Rectangle())
                    }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isButton)
                        .accessibilityHint(fixedCost.isInstallment ? String(localized: "Ratenzahlung bearbeiten") : String(localized: "Fixkosten bearbeiten"))
                        .modifier(actions(for: fixedCost))
                }
            } header: {
                header(title)
            }
        }
    }

    private func edit(_ fixedCost: FixedCost) {
        fixedCostEditorRequest = FixedCostEditorRequest(fixedCost: fixedCost)
    }

    private func actions(for fixedCost: FixedCost) -> FixedCostActions {
        FixedCostActions(
            isInstallment: fixedCost.isInstallment,
            edit: { edit(fixedCost) },
            hasSavingsGoal: fixedCost.activeSavingsGoal != nil,
            history: { historyFixedCost = fixedCost },
            savingsGoal: {
                savingsGoalFromFixedCost = fixedCost
                showingSavingsGoalEditor = true
            },
            delete: { fixedCostToDelete = fixedCost }
        )
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Noch keine Fixkosten", systemImage: "calendar.badge.clock")
        } description: {
            Text("Lege regelmäßige Ausgaben an und behalte deine monatliche Belastung im Blick.")
        } actions: {
            // The same button as below a list of fixed costs.
            Button {
                fixedCostEditorRequest = FixedCostEditorRequest(fixedCost: nil)
            } label: {
                Label("Fixkosten oder Rate hinzufügen", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .designButtonStyle()
            .controlSize(.large)
        }
    }

    private var deleteConfirmationIsPresented: Binding<Bool> {
        Binding(
            get: { fixedCostToDelete != nil },
            set: { if !$0 { fixedCostToDelete = nil } }
        )
    }

    private var repository: any FixedCostRepository {
        SwiftDataFixedCostRepository(modelContext: modelContext)
    }

    private func delete(_ fixedCost: FixedCost) {
        do {
            try repository.delete(fixedCost)
            rescheduleNotifications()
        } catch {
            saveErrorMessage = error.localizedDescription
        }
        fixedCostToDelete = nil
    }

    private func book(_ item: FixedCostDueItem) {
        bookAll([item])
    }

    private func bookAll(_ items: [FixedCostDueItem]) {
        var booked: [(UUID, FixedCostDueItem)] = []
        do {
            for item in items {
                if let id = try repository.book(item, savingsGoals: savingsGoals) {
                    booked.append((id, item))
                }
            }
        } catch {
            saveErrorMessage = error.localizedDescription
        }
        // After an error, what went through can still be taken back.
        guard !booked.isEmpty else { return }
        bookingUndo?.offer(booked)
        rescheduleNotifications()
    }

    private func rescheduleNotifications() {
        var allFixedCosts = fixedCosts
        var allTransactions = transactions
        do {
            allFixedCosts = try repository.allFixedCosts()
            allTransactions = try repository.allTransactions()
        } catch {
            AppLogger.persistence.error(
                "Daten für Fixkostenbenachrichtigungen konnten nicht geladen werden: \(error)"
            )
        }

        Task {
            await FixedCostNotificationScheduler.reschedule(
                fixedCosts: allFixedCosts,
                transactions: allTransactions
            )
        }
    }
}

/// Context menu and swipe of a fixed cost, the same for cards and rows.
private struct FixedCostActions: ViewModifier {
    let isInstallment: Bool
    let edit: () -> Void
    let hasSavingsGoal: Bool
    let history: () -> Void
    let savingsGoal: () -> Void
    let delete: () -> Void

    func body(content: Content) -> some View {
        content
            .contextMenu {
                // Edit first, the list's own actions, delete last.
                Button(action: edit) {
                    Label("Bearbeiten", systemImage: "pencil")
                }
                Button(action: history) {
                    Label("Verlauf anzeigen", systemImage: "clock.arrow.circlepath")
                }
                if !isInstallment {
                    Button(action: savingsGoal) {
                        Label(hasSavingsGoal ? "Sparziel bearbeiten" : "Sparziel anlegen", systemImage: "banknote")
                    }
                }
                Divider()
                Button(role: .destructive, action: delete) {
                    Label("Löschen", systemImage: "trash")
                }
            }
            .swipeActions {
                Button(role: .destructive, action: delete) {
                    Label("Löschen", systemImage: "trash")
                }
                // The app's accent would otherwise colour it too.
                .tint(.red)
                Button(action: edit) {
                    Label("Bearbeiten", systemImage: "pencil")
                }
            }
    }
}

private struct FixedCostHistoryView: View {
    let fixedCost: FixedCost

    // Its own query: a special payment shows up while the sheet is open.
    @Query(sort: [SortDescriptor<Transaction>(\.date)])
    private var transactions: [Transaction]
    @State private var showingSpecialPayment = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appCurrencyCode) private var currencyCode

    private var occurrences: [FixedCostOccurrence] {
        FixedCostScheduler.history(for: fixedCost, transactions: transactions)
    }

    private var specialPayments: [Transaction] {
        transactions
            .filter { $0.fixedCostID == fixedCost.id && $0.fixedCostOccurrenceDate == nil }
            .sorted { $0.date > $1.date }
    }

    var body: some View {
        NavigationStack {
            Group {
                if occurrences.isEmpty && !fixedCost.isInstallment {
                    ContentUnavailableView(
                        "Noch keine Vorkommen",
                        systemImage: "clock.arrow.circlepath",
                        description: Text("Für diese Fixkosten wurden noch keine Buchungen oder geplanten Termine gefunden.")
                    )
                } else {
                    List {
                        if let plan = InstallmentSchedule(fixedCost, transactions: transactions) {
                            summary(of: plan)
                        }
                        if !specialPayments.isEmpty {
                            Section("Sonderzahlungen") {
                                ForEach(specialPayments) { payment in
                                    LabeledContent {
                                        Text(payment.amount, format: .currency(code: currencyCode))
                                    } label: {
                                        Text(payment.date, format: .dateTime.day().month().year())
                                    }
                                }
                            }
                        }
                        ForEach(occurrences) { occurrence in
                        HStack(spacing: 12) {
                            Image(systemName: iconName(for: occurrence))
                                .foregroundStyle(color(for: occurrence))
                                .frame(width: 24)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(occurrence.dueDate, format: .dateTime.day().month().year())
                                    .font(.headline)
                                Text(statusText(for: occurrence))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            if let transaction = occurrence.transaction {
                                Text(transaction.amount, format: .currency(code: currencyCode))
                                    .font(.headline)
                            } else {
                                Text(occurrence.amount, format: .currency(code: currencyCode))
                                    .font(.headline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .sheet(isPresented: $showingSpecialPayment) {
                SpecialPaymentView(fixedCost: fixedCost)
            }
            .navigationTitle(fixedCost.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
    }

    private func summary(of plan: InstallmentSchedule) -> some View {
        Section {
            ProgressView(value: InstallmentText.progress(plan))
                .accessibilityLabel("Bezahlt")
            LabeledContent("Bezahlte Raten", value: InstallmentText.count(plan))
            if fixedCost.installmentPaidBeforeCount > 0 {
                LabeledContent("Davon vorher bezahlt", value: InstallmentText.rates(fixedCost.installmentPaidBeforeCount))
            }
            LabeledContent("Noch offen") { Text(plan.open, format: .currency(code: currencyCode)) }
            LabeledContent("Gesamtbetrag") { Text(plan.total, format: .currency(code: currencyCode)) }
            if let end = plan.endDate {
                LabeledContent("Letzte Rate") { Text(end, format: .dateTime.day().month().year()) }
            }
            if plan.overpaid > 0 {
                LabeledContent("Zu viel gezahlt") { Text(plan.overpaid, format: .currency(code: currencyCode)) }
            }
            if !plan.isPaidOff {
                Button("Sonderzahlung", systemImage: "plus.circle") { showingSpecialPayment = true }
            }
        }
    }

    private func iconName(for occurrence: FixedCostOccurrence) -> String {
        switch occurrence.status {
        case .booked: "checkmark.circle.fill"
        case .due: "exclamationmark.circle.fill"
        case .scheduled: "calendar"
        }
    }

    private func color(for occurrence: FixedCostOccurrence) -> Color {
        switch occurrence.status {
        case .booked: .green
        case .due: .orange
        case .scheduled: .secondary
        }
    }

    private func statusText(for occurrence: FixedCostOccurrence) -> String {
        switch occurrence.status {
        case .due: String(localized: "Fällig – manuelle Buchung ausstehend")
        case .scheduled: String(localized: "Geplant")
        case .booked:
            switch occurrence.transaction?.fixedCostBookingAutomatic {
            case true: String(localized: "Automatisch gebucht")
            case false: String(localized: "Manuell gebucht")
            case nil: String(localized: "Gebucht")
            }
        }
    }
}

#Preview {
    FixedCostsView()
        .modelContainer(for: [UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self, Budget.self, Transaction.self, FixedCost.self, SharedBudgetAreaTombstoneRecord.self], inMemory: true)
}
