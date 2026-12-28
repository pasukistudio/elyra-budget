import SwiftData
import SwiftUI

struct MacFixedCostsView: View {
    @Environment(MacModel.self) private var model
    @Environment(\.modelContext) private var context
    @Environment(\.areaCurrency) private var currency
    @Environment(\.undoManager) private var undoManager
    @Query private var allFixedCosts: [FixedCost]
    @Query(animation: .snappy) private var transactions: [Transaction]
    @Query private var savingsGoals: [SavingsGoal]
    @State private var removing: FixedCost?
    @State private var failed = false

    let area: BudgetGroup?

    private var costs: [FixedCost] {
        FixedCost.inDisplayOrder(allFixedCosts.filter { inArea($0.group, area) })
    }

    var body: some View {
        let costs = costs
        let figures = FixedCostFigures(costs: costs, transactions: transactions)
        let selected = costs.first { $0.id == model.fixedCostSelection }
        list(figures, isEmpty: costs.isEmpty)
            .modifier(MacInspector {
                if let selected {
                    detail(selected, figures: figures)
                        .id(selected.id)
                        .transition(.opacity)
                } else {
                    summary(figures)
                }
            })
        .confirmationDialog(
            removing.map { String(localized: "„\($0.title)“ löschen?") } ?? "",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { cost in
            Button("Löschen", role: .destructive) { perform { try $0.delete(cost) } }
        } message: { cost in
            Text(DeletionMessage.fixedCost(title: cost.title))
        }
        .alert("Speichern fehlgeschlagen", isPresented: $failed) {}
    }

    private func list(_ figures: FixedCostFigures, isEmpty: Bool) -> some View {
        @Bindable var model = model
        return List(selection: $model.fixedCostSelection) {
            if !figures.due.isEmpty {
                Section {
                    ForEach(figures.due) { item in
                        HStack(spacing: 10) {
                            MacIcon(
                                symbol: item.fixedCost.budget?.iconName ?? "calendar",
                                hex: item.fixedCost.budget?.iconColorHex ?? "#8E8E93"
                            )
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.fixedCost.title)
                                Text(FixedCostFigures.dateText(item.dueDate))
                                    .font(.caption)
                                    .foregroundStyle(FixedCostFigures.isOverdue(item.dueDate) ? DesignColor.over : .secondary)
                            }
                            Spacer()
                            Text(money(item.amount, currency)).monospacedDigit()
                            Button("Buchen") { book([item]) }
                        }
                        .padding(.vertical, 3)
                        .selectionDisabled()
                    }
                } header: {
                    HStack {
                        Text("Fällig")
                        Spacer()
                        if figures.due.count > 1 {
                            Button("Alle buchen") { book(figures.due) }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.tint)
                        }
                    }
                }
            }
            section("Ratenzahlungen", figures.plans, figures: figures)
            section("Aktiv", figures.active, figures: figures)
            section("Pausiert", figures.paused, figures: figures)
            section("Abbezahlt", figures.paidOff, figures: figures)
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if let cost = cost(ids.first) {
                Button("Bearbeiten …") { model.sheet = .fixedCost(cost) }
                if cost.isInstallment, figures.schedule(of: cost)?.isPaidOff == false {
                    Button("Sonderzahlung …") { model.sheet = .specialPayment(cost) }
                }
                Divider()
                Button("Löschen …", role: .destructive) { removing = cost }
            }
        } primaryAction: { ids in
            if let cost = cost(ids.first) { model.sheet = .fixedCost(cost) }
        }
        .onDeleteCommand { removing = cost(model.fixedCostSelection) }
        .overlay {
            if isEmpty {
                ContentUnavailableView(
                    "Noch keine Fixkosten", systemImage: "calendar.badge.clock",
                    description: Text("Miete, Abos und Raten werden hier geplant und gebucht.")
                )
            }
        }
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ items: [FixedCost], figures: FixedCostFigures) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { cost in
                    row(cost, figures: figures).tag(cost.id)
                }
            }
        }
    }

    private func row(_ cost: FixedCost, figures: FixedCostFigures) -> some View {
        HStack(spacing: 10) {
            MacIcon(
                symbol: cost.budget?.iconName ?? "calendar",
                hex: cost.budget?.iconColorHex ?? "#8E8E93"
            )
            VStack(alignment: .leading, spacing: 1) {
                Text(cost.title)
                Text(subtitle(cost, figures: figures))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(money(figures.amount(of: cost), currency)).monospacedDigit()
        }
        .padding(.vertical, 3)
    }

    private func subtitle(_ cost: FixedCost, figures: FixedCostFigures) -> String {
        var parts = [cost.frequency.title]
        if figures.due.contains(where: { $0.fixedCost.id == cost.id }) {
            // Der Termin steht schon oben unter „Fällig“.
            parts.append(String(localized: "Fällig"))
        } else if let next = figures.nextDate(of: cost) {
            parts.append(FixedCostFigures.dateText(next))
        }
        if cost.automaticBooking { parts.append(String(localized: "Automatisch")) }
        return parts.joined(separator: " · ")
    }

    private func summary(_ figures: FixedCostFigures) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            fact("Im Monat", figures.monthly)
            fact("In den nächsten 12 Monaten", figures.yearly)
            if !figures.plans.isEmpty {
                fact("Noch offen aus Raten", figures.openInPlans)
            }
            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fact(_ title: LocalizedStringKey, _ value: Decimal) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            MacRollingAmount(value: value, currency: currency)
                .font(.system(.title, design: .rounded, weight: .semibold))
        }
    }

    private func detail(_ cost: FixedCost, figures: FixedCostFigures) -> some View {
        let bookings = transactions.filter { $0.fixedCostID == cost.id }.sorted { $0.date > $1.date }
        let plan = figures.schedule(of: cost)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    MacIcon(
                        symbol: cost.budget?.iconName ?? "calendar",
                        hex: cost.budget?.iconColorHex ?? "#8E8E93", size: 34
                    )
                    Text(cost.title).font(.title2.bold())
                    Spacer()
                    Button("Bearbeiten …") { model.sheet = .fixedCost(cost) }
                }
                fact(plan == nil ? "Betrag" : "Nächste Rate", figures.amount(of: cost))
                if let plan {
                    VStack(alignment: .leading, spacing: 4) {
                        MacBar(
                            value: min(max(NSDecimalNumber(decimal: plan.paid / plan.total).doubleValue, 0), 1),
                            color: .accentColor
                        )
                        Text("\(money(plan.paid, currency)) von \(money(plan.total, currency)) bezahlt")
                            .foregroundStyle(.secondary)
                        if let end = plan.endDate {
                            Text("Letzte Rate am \(end.formatted(date: .abbreviated, time: .omitted))")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if let plan, !plan.isPaidOff {
                    Button("Sonderzahlung …") { model.sheet = .specialPayment(cost) }
                }
                if !cost.note.isEmpty {
                    Text(cost.note).foregroundStyle(.secondary)
                }
                Text("Verlauf").font(.headline)
                if bookings.isEmpty {
                    Text("Noch keine Buchungen").foregroundStyle(.secondary)
                }
                ForEach(bookings) { transaction in
                    Button { model.sheet = .transaction(transaction) } label: {
                        HStack {
                            Text(transaction.localDate().formatted(date: .abbreviated, time: .omitted))
                            Spacer()
                            MacAmountText(transaction: transaction)
                        }
                    }
                    .buttonStyle(MacRowButtonStyle())
                }
            }
            .padding(20)
        }
    }

    private func cost(_ id: UUID?) -> FixedCost? {
        allFixedCosts.first { $0.id == id }
    }

    /// Von Hand buchen; „Widerrufen“ (⌘Z) nimmt es zurück.
    private func book(_ items: [FixedCostDueItem]) {
        do {
            try MacUndo.book(items, savingsGoals: savingsGoals, context: context, undo: undoManager)
        } catch {
            failed = true
        }
    }

    private func perform(_ action: (SwiftDataFixedCostRepository) throws -> Void) {
        do {
            try action(SwiftDataFixedCostRepository(modelContext: context))
        } catch {
            failed = true
        }
    }
}

/// Blatt zum Anlegen und Bearbeiten von Fixkosten und Ratenzahlungen.
struct MacFixedCostEditor: View {
    @Environment(MacModel.self) private var model
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.areaCurrency) private var currency
    @Query(sort: \Budget.sortOrder) private var budgets: [Budget]
    @Query(sort: \BudgetGroup.sortOrder) private var groups: [BudgetGroup]

    /// `nil` = neue Fixkosten.
    let fixedCost: FixedCost?

    @State private var title = ""
    /// Bei einer Ratenzahlung der Gesamtbetrag.
    @State private var amountText = ""
    @State private var isInstallment = false
    @State private var form = InstallmentForm()
    @State private var rateText = ""
    @State private var countText = ""
    @State private var frequency: FixedCostFrequency = .monthly
    @State private var schedule: FixedCostSchedule = .fixedDay
    @State private var anchorDate = Date()
    @State private var automaticBooking = true
    @State private var isPaused = false
    @State private var pauseUntil = Date()
    @State private var budgetID: UUID?
    @State private var note = ""
    @State private var saveFailed = false

    private var amount: Decimal? {
        guard let value = MacAmount.value(amountText), value > 0 else { return nil }
        return value
    }

    private var entered: InstallmentForm {
        var value = form
        value.total = amount
        value.rateInput = MacAmount.value(rateText)
        value.countInput = Int(countText)
        return value
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty && amount != nil
            && (!isInstallment || entered.isComplete)
    }

    private var group: BudgetGroup? { fixedCost?.group ?? model.area(in: groups) }

    private var selectableBudgets: [Budget] {
        budgets.filter { $0.id == fixedCost?.budget?.id || (!$0.isArchived && inArea($0.group, group)) }
    }

    var body: some View {
        MacSheetFrame(
            title: fixedCost == nil ? "Neue Fixkosten" : "Fixkosten bearbeiten",
            height: 620, canSave: canSave,
            hint: MissingInput.hint(
                title: title.trimmingCharacters(in: .whitespaces), amount: amount ?? 0, field: .label
            ) ?? (isInstallment && entered.rate == nil
                  ? (form.mode == .rate
                     ? String(localized: "Zum Speichern fehlt noch: Rate")
                     : String(localized: "Zum Speichern fehlt noch: Anzahl"))
                  : nil),
            save: save
        ) {
            Section {
                if fixedCost == nil {
                    Toggle("Ratenzahlung", isOn: $isInstallment)
                }
                TextField("Titel", text: $title, prompt: Text("Erforderlich"))
                MacAmountField(title: isInstallment ? "Gesamtbetrag" : "Betrag", text: $amountText)
            }
            if isInstallment {
                let plan = enteredPlan
                Section {
                    // Die Anzahl lässt sich wie auf iOS nur beim Anlegen vorgeben.
                    if fixedCost == nil {
                        Picker("Vorgabe", selection: $form.mode) {
                            ForEach(InstallmentForm.Mode.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    if form.mode == .rate {
                        MacAmountField(title: "Rate", text: $rateText)
                    } else {
                        TextField("Anzahl", text: $countText)
                        if let rate = entered.rate {
                            LabeledContent("Rate", value: money(rate, currency))
                        }
                    }
                    if fixedCost == nil {
                        Stepper("Schon bezahlte Raten: \(form.paidBeforeCount)",
                                value: $form.paidBeforeCount, in: 0...InstallmentForm.maximumRates)
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if let problem = entered.problem {
                            Text(problem).foregroundStyle(DesignColor.over)
                        } else {
                            if let preview = preview(of: plan) { Text(preview) }
                            if let plan, let notice = InstallmentText.dueNotice(
                                plan, automatic: automaticBooking, isNew: fixedCost == nil, currencyCode: currency
                            ) {
                                Text(notice)
                            }
                        }
                    }
                }
            }
            Section {
                if !isInstallment {
                    Picker("Rhythmus", selection: $frequency) {
                        ForEach(FixedCostFrequency.allCases) { Text($0.title).tag($0) }
                    }
                }
                if isInstallment || frequency.months != nil {
                    Picker("Zeitpunkt", selection: $schedule) {
                        ForEach(FixedCostSchedule.allCases) { Text($0.title).tag($0) }
                    }
                }
                DatePicker(isInstallment ? "Erste Rate" : "Start", selection: $anchorDate, displayedComponents: .date)
                Toggle("Automatisch buchen", isOn: $automaticBooking)
                Toggle("Pausieren", isOn: $isPaused)
                if isPaused {
                    DatePicker("Pausiert bis", selection: $pauseUntil, displayedComponents: .date)
                }
            } footer: {
                if isPaused {
                    Text("Nicht gebuchte Termine aus der Pause und davor werden nicht nachgeholt.")
                }
            }
            Section {
                Picker("Budget", selection: $budgetID) {
                    Text("Kein Budget").tag(UUID?.none)
                    ForEach(selectableBudgets) { Text($0.name).tag(Optional($0.id)) }
                }
                TextField("Notiz", text: $note, axis: .vertical).lineLimit(2...4)
            }
        }
        .onAppear(perform: load)
        .alert("Speichern fehlgeschlagen", isPresented: $saveFailed) {}
    }

    private var draft: FixedCostDraft? {
        guard let amount else { return nil }
        let installment = entered
        return FixedCostDraft(
            title: title,
            amount: isInstallment ? (installment.rate ?? 0) : amount,
            frequency: isInstallment ? .monthly : frequency,
            schedule: schedule,
            anchorDate: anchorDate,
            automaticBooking: automaticBooking,
            // Erinnerungen gibt es auf dem Mac noch nicht; der Wert bleibt.
            reminderEnabled: fixedCost?.reminderEnabled ?? true,
            isPaused: isPaused,
            pauseUntil: pauseUntil,
            note: note,
            budget: budgets.first { $0.id == budgetID },
            group: group,
            installment: isInstallment
                ? .init(total: amount, paidBeforeAmount: installment.paidBeforeAmount,
                        paidBeforeCount: installment.paidBeforeCount)
                : nil
        )
    }

    /// Wie die Ratenzahlung nach dem Sichern aussähe (wie auf iOS).
    private var enteredPlan: InstallmentSchedule? {
        let form = entered
        guard isInstallment, form.isComplete, let total = form.total, let draft else { return nil }
        let settings = SwiftDataFixedCostRepository(modelContext: context).resolve(draft, for: fixedCost)
        let plan = FixedCost(
            amount: settings.amount, schedule: schedule,
            anchorDate: settings.anchorDate, dayOfMonth: settings.dayOfMonth
        )
        plan.installmentTotal = total
        plan.installmentPaidBeforeAmount = form.paidBeforeAmount
        plan.installmentPaidBeforeCount = form.paidBeforeCount
        plan.configurationEffectiveDate = settings.effectiveDate
        plan.isPaused = isPaused
        plan.pauseUntil = settings.pauseUntil
        if let fixedCost {
            plan.id = fixedCost.id
            plan.skippedOccurrences = fixedCost.skippedOccurrences
        }
        return InstallmentSchedule(plan, transactions: (try? context.fetch(FetchDescriptor<Transaction>())) ?? [])
    }

    private func preview(of plan: InstallmentSchedule?) -> String? {
        guard let plan else { return nil }
        if plan.overpaid > 0 {
            return String(localized: "Damit ist alles bezahlt, \(money(plan.overpaid, currency)) zu viel.")
        }
        if plan.isPaidOff { return String(localized: "Damit ist alles bezahlt.") }
        guard let end = plan.endDate, let last = plan.upcoming.last else { return nil }
        let amount = money(last.amount, currency)
        let date = end.formatted(.dateTime.day().month().year())
        return plan.upcoming.count == 1
            ? String(localized: "Noch eine Rate über \(amount) am \(date).")
            : String(localized: "Noch \(plan.upcoming.count) Raten, die letzte über \(amount) am \(date).")
    }

    private func load() {
        guard let fixedCost else { return }
        title = fixedCost.title
        frequency = fixedCost.frequency
        schedule = fixedCost.schedule
        anchorDate = OccurrenceDay.start(of: fixedCost.anchorDate, calendar: .autoupdatingCurrent)
        automaticBooking = fixedCost.automaticBooking
        isPaused = fixedCost.isPaused
        pauseUntil = fixedCost.pauseUntil.map { OccurrenceDay.start(of: $0, calendar: .autoupdatingCurrent) } ?? .now
        budgetID = fixedCost.budget?.id
        note = fixedCost.note
        if let total = fixedCost.installmentTotal {
            isInstallment = true
            amountText = MacAmount.text(total)
            rateText = MacAmount.text(fixedCost.amount)
            form.paidBeforeCount = fixedCost.installmentPaidBeforeCount
            form.storedPaidBefore = (fixedCost.installmentPaidBeforeCount, fixedCost.installmentPaidBeforeAmount)
        } else {
            amountText = MacAmount.text(fixedCost.amount)
        }
    }

    private func save() {
        guard let draft else { return }
        let repository = SwiftDataFixedCostRepository(modelContext: context)
        let value: FixedCost
        do {
            value = try repository.save(draft, to: fixedCost)
        } catch {
            context.rollback()
            saveFailed = true
            return
        }
        // Gespeichert ist gespeichert; eine gescheiterte Buchung holt der
        // nächste Start nach.
        if value.automaticBooking {
            do {
                try repository.processAutomaticBookings(
                    for: value,
                    savingsGoals: context.fetch(FetchDescriptor<SavingsGoal>()),
                    transactions: context.fetch(FetchDescriptor<Transaction>())
                )
            } catch {
                AppLogger.persistence.error("Automatische Fixkostenbuchung fehlgeschlagen: \(error)")
            }
        }
        dismiss()
    }
}

struct MacSpecialPaymentEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    let fixedCost: FixedCost

    @State private var amountText = ""
    @State private var date = Date()
    @State private var message: String?

    private var amount: Decimal? {
        guard let value = MacAmount.value(amountText), value > 0 else { return nil }
        return value
    }

    var body: some View {
        MacSheetFrame(
            title: "Sonderzahlung", confirm: "Zahlen", canSave: amount != nil,
            hint: amount == nil ? String(localized: "Zum Speichern fehlt noch: Betrag") : nil,
            save: save
        ) {
            LabeledContent("Ratenzahlung", value: fixedCost.title)
            MacAmountField(title: "Betrag", text: $amountText)
            DatePicker("Datum", selection: $date, displayedComponents: .date)
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {}
    }

    private func save() {
        guard let amount else { return }
        do {
            try SwiftDataFixedCostRepository(modelContext: context)
                .addSpecialPayment(amount, on: date, to: fixedCost)
            dismiss()
        } catch {
            context.rollback()
            message = error.localizedDescription
        }
    }
}
