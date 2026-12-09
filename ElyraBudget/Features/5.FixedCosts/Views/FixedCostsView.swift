import SwiftData
import SwiftUI
import os

private struct FixedCostEditorRequest: Identifiable {
    let id = UUID()
    let fixedCost: FixedCost?
}

struct FixedCostsView: View {
    @Binding private var addRequested: Bool
    @Binding private var selectedGroup: BudgetGroup?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.appCurrencyCode) private var currencyCode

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
    @State private var saveErrorMessage: String?

    init(
        addRequested: Binding<Bool> = .constant(false),
        selectedGroup: Binding<BudgetGroup?> = .constant(nil)
    ) {
        _addRequested = addRequested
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

    private var paidOffPlans: [FixedCost] {
        visibleFixedCosts.filter { InstallmentSchedule($0, transactions: transactions)?.isPaidOff == true }
    }
    private var openCosts: [FixedCost] {
        let paidOff = Set(paidOffPlans.map(\.id))
        return visibleFixedCosts.filter { !paidOff.contains($0.id) }
    }
    private var activeCosts: [FixedCost] { openCosts.filter { !$0.isCurrentlyPaused() } }
    private var pausedCosts: [FixedCost] { openCosts.filter { $0.isCurrentlyPaused() } }

    private var monthlyAverage: Decimal {
        visibleFixedCosts.filter { !$0.isCurrentlyPaused() }.reduce(.zero) { $0 + $1.monthlyAmount(transactions: transactions) }
    }

    private var yearlyAverage: Decimal {
        visibleFixedCosts.filter { !$0.isCurrentlyPaused() }.reduce(.zero) { $0 + $1.yearlyAmount(transactions: transactions) }
    }

    private var pendingItems: [FixedCostDueItem] {
        FixedCostScheduler.pendingManualBookings(
            fixedCosts: visibleFixedCosts,
            transactions: transactions
        )
    }

    var body: some View {
        Group {
            if visibleFixedCosts.isEmpty {
                emptyState
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else {
                content
                    .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.3), value: visibleFixedCosts.isEmpty)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    fixedCostEditorRequest = FixedCostEditorRequest(fixedCost: nil)
                } label: {
                    Label("Fixkosten hinzufügen", systemImage: "plus")
                }
            }
        }
        .sheet(item: $fixedCostEditorRequest) { request in
            FixedCostEditorView(fixedCost: request.fixedCost, budgets: visibleBudgets, group: selectedGroup)
        }
        .sheet(isPresented: $showingSavingsGoalEditor) {
            SavingsGoalEditorView(
                goal: nil,
                budgets: visibleBudgets,
                type: .goal,
                group: selectedGroup,
                linkedFixedCost: savingsGoalFromFixedCost
            )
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
        .onChange(of: addRequested, initial: true) { _, requested in
            guard requested else { return }
            fixedCostEditorRequest = FixedCostEditorRequest(fixedCost: nil)
            addRequested = false
        }
    }

    private var content: some View {
        List {
            Section { summary }

            if !pendingItems.isEmpty {
                Section("Fällig") {
                    if pendingItems.count > 1 {
                        Button("Alle fälligen buchen") { bookAll(pendingItems) }
                    }
                    ForEach(pendingItems) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.fixedCost.title).font(.headline)
                                Text(item.dueDate, format: .dateTime.day().month().year())
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Jetzt buchen") { book(item) }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                }
            }

            if !activeCosts.isEmpty {
                Section("Aktiv") {
                    ForEach(activeCosts) { row($0) }
                }
            }

            if !pausedCosts.isEmpty {
                Section("Pausiert") {
                    ForEach(pausedCosts) { row($0) }
                }
            }

            if !paidOffPlans.isEmpty {
                Section("Abbezahlt") {
                    ForEach(paidOffPlans) { row($0) }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func row(_ fixedCost: FixedCost) -> some View {
        FixedCostRowView(fixedCost: fixedCost, transactions: transactions, currencyCode: currencyCode)
            .contentShape(Rectangle())
            .onTapGesture {
                fixedCostEditorRequest = FixedCostEditorRequest(fixedCost: fixedCost)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(fixedCost.isInstallment ? String(localized: "Ratenzahlung bearbeiten") : String(localized: "Fixkosten bearbeiten"))
            .contextMenu {
                Button {
                    historyFixedCost = fixedCost
                } label: {
                    Label("Verlauf anzeigen", systemImage: "clock.arrow.circlepath")
                }
                if !fixedCost.isInstallment {
                    Button {
                        savingsGoalFromFixedCost = fixedCost
                        showingSavingsGoalEditor = true
                    } label: {
                        Label("Sparziel anlegen", systemImage: "banknote")
                    }
                }
            }
            .swipeActions {
                Button(role: .destructive) { fixedCostToDelete = fixedCost } label: {
                    Label("Löschen", systemImage: "trash")
                }
            }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Übersicht").font(.headline)
            HStack {
                summaryValue("Monatlich", monthlyAverage)
                Spacer()
                summaryValue("Jährlich", yearlyAverage)
            }
        }
        .padding(.vertical, 4)
    }

    private func summaryValue(_ title: LocalizedStringKey, _ value: Decimal) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text(value, format: .currency(code: currencyCode)).font(.title3.bold())
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Noch keine Fixkosten", systemImage: "calendar.badge.clock")
        } description: {
            Text("Lege regelmäßige Ausgaben an und behalte deine monatliche Belastung im Blick.")
        } actions: {
            Button("Fixkosten hinzufügen") {
                fixedCostEditorRequest = FixedCostEditorRequest(fixedCost: nil)
            }
            .buttonStyle(.borderedProminent)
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
        do {
            try repository.book(item, savingsGoals: savingsGoals)
            rescheduleNotifications()
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    private func bookAll(_ items: [FixedCostDueItem]) {
        do {
            for item in items {
                try repository.book(item, savingsGoals: savingsGoals)
            }
            rescheduleNotifications()
        } catch {
            saveErrorMessage = error.localizedDescription
        }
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

private struct FixedCostRowView: View {
    let fixedCost: FixedCost
    let transactions: [Transaction]
    let currencyCode: String

    private var plan: InstallmentSchedule? {
        InstallmentSchedule(fixedCost, transactions: transactions)
    }

    var body: some View {
        let plan = plan
        return HStack(spacing: 12) {
            Image(systemName: fixedCost.budget?.iconName ?? "calendar.badge.clock")
                .font(.title3)
                .foregroundStyle(
                    fixedCost.budget.map {
                        Color(hexString: $0.iconColorHex)
                    } ?? .accentColor
                )
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 3) {
                Text(fixedCost.title).font(.headline)
                if let plan {
                    Text(InstallmentText.status(plan, currencyCode: currencyCode))
                        .font(.subheadline)
                        .foregroundStyle(plan.overpaid > 0 ? Color.red : Color.secondary)
                    ProgressView(value: InstallmentText.progress(plan))
                        .accessibilityLabel("Bezahlt")
                } else {
                    Text(fixedCost.frequency.title)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(fixedCost.schedule.title)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 3) {
                // A paid off plan shows its total, the last rate its rest.
                Text(
                    plan.map { $0.upcoming.first?.amount ?? ($0.isPaidOff ? $0.total : fixedCost.amount) }
                        ?? fixedCost.amount,
                    format: .currency(code: currencyCode)
                )
                    .font(.headline)
                if let nextDate = fixedCost.nextOpenDueDate(transactions: transactions) {
                    let isOverdue = nextDate < Calendar.current.startOfDay(for: .now)
                    let dateText = Self.dueDateText(nextDate)
                    Text(isOverdue ? String(localized: "\(dateText) · überfällig") : dateText)
                        .font(.caption)
                        .foregroundStyle(isOverdue ? Color.red : Color.secondary)
                }
            }
        }
        .padding(.vertical, 4)
        .opacity(fixedCost.isCurrentlyPaused() ? 0.6 : 1)
    }

    /// Day and month; the year only when the date is not in the current year.
    static func dueDateText(
        _ date: Date,
        now: Date = .now,
        calendar: Calendar = .autoupdatingCurrent
    ) -> String {
        if calendar.isDate(date, equalTo: now, toGranularity: .year) {
            return date.formatted(.dateTime.day().month())
        }
        return date.formatted(.dateTime.day().month().year())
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
