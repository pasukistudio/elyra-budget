import SwiftData
import SwiftUI
import os

struct FixedCostEditorView: View {
    let fixedCost: FixedCost?
    let budgets: [Budget]
    /// Chosen when adding; an existing fixed cost stays where it is, with its
    /// bookings and savings goal.
    @State private var group: BudgetGroup?
    @Query(sort: \BudgetGroup.sortOrder) private var allGroups: [BudgetGroup]
    @Query(sort: \Budget.sortOrder) private var allBudgets: [Budget]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appCurrencyCode) private var currencyCode

    @Query(sort: [SortDescriptor<Transaction>(\.date)])
    private var transactions: [Transaction]

    @Query(sort: [SortDescriptor<SavingsGoal>(\.createdAt)])
    private var savingsGoals: [SavingsGoal]

    @State private var title: String
    @State private var amount: Decimal?
    @State private var frequency: FixedCostFrequency
    @State private var schedule: FixedCostSchedule
    @State private var anchorDate: Date
    @State private var automaticBooking: Bool
    @State private var reminderEnabled: Bool
    @State private var isPaused: Bool
    @State private var pauseUntil: Date
    @State private var note: String
    @State private var selectedBudget: Budget?
    @State private var showingBudgetMenu = false
    @State private var showingSavingsGoalEditor = false
    @State private var saveErrorMessage: String?
    /// Chosen when adding; it cannot be changed afterwards.
    @State private var isInstallment: Bool
    /// `total` is the amount field above.
    @State private var installment: InstallmentForm

    init(fixedCost: FixedCost?, budgets: [Budget], group: BudgetGroup? = nil) {
        self.fixedCost = fixedCost
        self.budgets = budgets
        _group = State(initialValue: group ?? fixedCost?.group)
        _title = State(initialValue: fixedCost?.title ?? "")
        _amount = State(initialValue: fixedCost?.installmentTotal ?? fixedCost?.amount)
        _isInstallment = State(initialValue: fixedCost?.isInstallment ?? false)
        var form = InstallmentForm()
        if let fixedCost, fixedCost.isInstallment {
            form.rateInput = fixedCost.amount
            form.paidBeforeCount = fixedCost.installmentPaidBeforeCount
            form.storedPaidBefore = (fixedCost.installmentPaidBeforeCount, fixedCost.installmentPaidBeforeAmount)
        }
        _installment = State(initialValue: form)
        _frequency = State(initialValue: fixedCost?.frequency ?? .monthly)
        _schedule = State(initialValue: fixedCost?.schedule ?? .fixedDay)
        _anchorDate = State(initialValue: fixedCost.map { OccurrenceDay.start(of: $0.anchorDate, calendar: .autoupdatingCurrent) } ?? .now)
        _automaticBooking = State(initialValue: fixedCost?.automaticBooking ?? true)
        _reminderEnabled = State(initialValue: fixedCost?.reminderEnabled ?? true)
        _isPaused = State(initialValue: fixedCost?.isPaused ?? false)
        _pauseUntil = State(initialValue: fixedCost?.pauseUntil.map { OccurrenceDay.start(of: $0, calendar: .autoupdatingCurrent) } ?? .now)
        _note = State(initialValue: fixedCost?.note ?? "")
        _selectedBudget = State(initialValue: fixedCost?.budget)
    }

    private var effectiveGroup: BudgetGroup? {
        group ?? selectedBudget?.group
    }

    private var areaChoices: [BudgetGroup] {
        allGroups.filter { !$0.isArchived }
    }

    private var budgetChoices: [Budget] {
        guard fixedCost == nil, let group else { return budgets }
        return allBudgets.filter { $0.group === group && !$0.isArchived }
    }

    private func choose(_ area: BudgetGroup) {
        guard area !== effectiveGroup else { return }
        let budgetName = selectedBudget?.name
        group = area
        // Budgets belong to an area; take the one with the same name, if any.
        selectedBudget = allBudgets.first {
            $0.group === area && !$0.isArchived
                && $0.name.localizedCaseInsensitiveCompare(budgetName ?? "") == .orderedSame
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Form {
                    if fixedCost == nil {
                        Section {
                            Picker("Art", selection: $isInstallment) {
                                Text("Dauerhaft").tag(false)
                                Text("Ratenzahlung").tag(true)
                            }
                            .pickerStyle(.segmented)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                        }
                    }
                    Section {
                        VStack(spacing: 0) {
                            TextField("Bezeichnung", text: $title)
                                .autocorrectionDisabled()
                                .padding(.horizontal, 17)
                                .frame(minHeight: 56)

                            Divider()
                                .padding(.horizontal, 17)

                            if isInstallment {
                                Text("Gesamtbetrag")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 12)
                            }

                            FixedCostEditorAmountSection(
                                amount: $amount
                            )
                        }
                        .background(cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 27, style: .continuous))
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    } header: {
                        Text("Grunddaten")
                    } footer: {
                        if let hint = MissingInput.hint(
                            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                            // Zero is allowed here, an empty field is not.
                            amount: amount == nil ? 0 : 1
                        ) {
                            Text(hint)
                        }
                    }
                    Section {
                        if fixedCost == nil, areaChoices.count > 1 {
                            BudgetGroupPickerRow(group: effectiveGroup, choices: areaChoices, choose: choose)
                        } else {
                            BudgetGroupContextRow(group: effectiveGroup)
                        }
                    } header: {
                        Text("Budgetbereich")
                    } footer: {
                        if fixedCost != nil, areaChoices.count > 1 {
                            Text("Der Bereich lässt sich nur beim Anlegen wählen.")
                        }
                    }

                    if isInstallment {
                        InstallmentEditorSection(
                            form: $installment,
                            total: amount,
                            offersCount: fixedCost == nil,
                            preview: installmentPreview,
                            notice: installmentNotice,
                            state: fixedCost == nil ? nil : enteredPlan
                        )
                    }

                    Section("Intervall") {
                        // Installment plans are monthly.
                        if !isInstallment {
                            Picker("Häufigkeit", selection: $frequency) {
                                ForEach(FixedCostFrequency.allCases) { Text($0.title).tag($0) }
                            }
                        }
                        if isInstallment || frequency.months != nil {
                            Picker("Abbuchung", selection: $schedule) {
                                ForEach(FixedCostSchedule.allCases) { Text($0.title).tag($0) }
                            }
                        }
                        if isInstallment && fixedCost == nil {
                            // Earlier rates are entered as already paid, not booked.
                            DatePicker(
                                "Nächste Rate am",
                                selection: $anchorDate,
                                in: Calendar.autoupdatingCurrent.startOfDay(for: .now)...,
                                displayedComponents: .date
                            )
                        } else {
                            DatePicker("Startdatum", selection: $anchorDate, displayedComponents: .date)
                        }
                    }

                    Section("Zuordnung") {
                        HStack(spacing: 12) {
                            Text("Budget")
                            Spacer(minLength: 8)
                            Button {
                                closeKeyboard()
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    showingBudgetMenu.toggle()
                                }
                            } label: {
                                selectedBudgetValue
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(showingBudgetMenu ? Color.accentColor : Color.secondary.opacity(0.55))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Section("Buchung") {
                        Toggle("Automatisch buchen", isOn: $automaticBooking)
                        if !automaticBooking {
                            Toggle("An Fälligkeit erinnern", isOn: $reminderEnabled)
                            Text("Du erhältst am Fälligkeitstag eine lokale Mitteilung.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        TextField("Notiz (optional)", text: $note, axis: .vertical)
                    }

                    if fixedCost != nil && !isInstallment {
                        Section {
                            Button {
                                showingSavingsGoalEditor = true
                            } label: {
                                Label(
                                    hasLinkedSavingsGoal ? "Sparziel bearbeiten" : "Sparziel anlegen",
                                    systemImage: "banknote"
                                )
                            }
                        } header: {
                            Text("Sparen")
                        } footer: {
                            if !hasLinkedSavingsGoal {
                                Text("Aus dieser Fixkostenposition wird ein vorausgefülltes Sparziel erstellt.")
                            }
                        }
                    }

                    Section("Pause") {
                        Toggle(isInstallment ? "Ratenzahlung pausieren" : "Fixkosten pausieren", isOn: $isPaused)
                        if isPaused {
                            DatePicker("Pausiert bis", selection: $pauseUntil, displayedComponents: .date)
                            Text(isInstallment
                                ? "Nach diesem Datum werden die Raten wieder fällig. Das Ende rückt nach hinten."
                                : "Nach diesem Datum wird die Fixkostenbuchung wieder fällig.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }

                if showingBudgetMenu {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture { closeBudgetMenu() }
                        .accessibilityLabel("Menü schließen")
                        .accessibilityAddTraits(.isButton)
                        .zIndex(1)

                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            TransactionEditorBudgetMenu(
                                budgets: budgetChoices,
                                selectedBudget: $selectedBudget,
                                isPresented: $showingBudgetMenu
                            )
                            .padding(.trailing, 25)
                            .padding(.bottom, 300)
                        }
                    }
                    .zIndex(2)
                }
            }
            .navigationTitle(isInstallment ? String(localized: "Raten") : String(localized: "Fixkosten"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") { save() }
                        .disabled(
                            title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || amount == nil
                                || (isInstallment && !enteredForm.isComplete)
                        )
                }
            }
            .saveErrorAlert(message: $saveErrorMessage)
            .sheet(isPresented: $showingSavingsGoalEditor) {
                SavingsGoalEditorView(
                    goal: linkedSavingsGoal,
                    budgets: budgetChoices,
                    type: .goal,
                    group: effectiveGroup,
                    linkedFixedCost: linkedSavingsGoal == nil ? fixedCost : nil
                )
            }
        }
    }

    private var enteredForm: InstallmentForm {
        var form = installment
        form.total = amount
        return form
    }

    private func draft(amount: Decimal) -> FixedCostDraft {
        let form = enteredForm
        return FixedCostDraft(
            title: title,
            amount: isInstallment ? (form.rate ?? 0) : amount,
            frequency: isInstallment ? .monthly : frequency,
            schedule: schedule,
            anchorDate: anchorDate,
            automaticBooking: automaticBooking,
            reminderEnabled: reminderEnabled,
            isPaused: isPaused,
            pauseUntil: pauseUntil,
            note: note,
            budget: selectedBudget,
            group: effectiveGroup,
            installment: isInstallment
                ? .init(total: amount, paidBeforeAmount: form.paidBeforeAmount, paidBeforeCount: form.paidBeforeCount)
                : nil
        )
    }

    /// The plan as saving would leave it, before anything is booked.
    private var enteredPlan: InstallmentSchedule? {
        let form = enteredForm
        guard isInstallment, form.isComplete, let total = form.total else { return nil }
        let settings = SwiftDataFixedCostRepository(modelContext: modelContext)
            .resolve(draft(amount: total), for: fixedCost)
        let plan = FixedCost(
            amount: settings.amount,
            schedule: schedule,
            anchorDate: settings.anchorDate,
            dayOfMonth: settings.dayOfMonth
        )
        plan.installmentTotal = total
        plan.installmentPaidBeforeAmount = form.paidBeforeAmount
        plan.installmentPaidBeforeCount = form.paidBeforeCount
        plan.configurationEffectiveDate = settings.effectiveDate
        plan.isPaused = isPaused
        plan.pauseUntil = settings.pauseUntil
        // Booked rates of an existing plan count too.
        if let fixedCost {
            plan.id = fixedCost.id
            plan.skippedOccurrences = fixedCost.skippedOccurrences
        }
        return InstallmentSchedule(plan, transactions: transactions)
    }

    /// "9 Raten, die letzte am …" for what is entered.
    private var installmentPreview: String? {
        guard let result = enteredPlan else { return nil }
        if result.overpaid > 0 {
            return String(localized: "Damit ist alles bezahlt, \(result.overpaid.formatted(.currency(code: currencyCode))) zu viel.")
        }
        if result.isPaidOff { return String(localized: "Damit ist alles bezahlt.") }
        guard let end = result.endDate, let last = result.upcoming.last else { return nil }
        let amount = last.amount.formatted(.currency(code: currencyCode))
        let date = end.formatted(.dateTime.day().month().year())
        return result.upcoming.count == 1
            ? String(localized: "Noch eine Rate über \(amount) am \(date).")
            : String(localized: "Noch \(result.upcoming.count) Raten, die letzte über \(amount) am \(date).")
    }

    private var installmentNotice: String? {
        enteredPlan.flatMap {
            InstallmentText.dueNotice($0, automatic: automaticBooking, isNew: fixedCost == nil, currencyCode: currencyCode)
        }
    }

    private var cardBackground: Color {
        Color(uiColor: .secondarySystemGroupedBackground)
    }

    private var linkedSavingsGoal: SavingsGoal? {
        fixedCost?.savingsGoals?.first { !$0.isArchived }
    }

    private var hasLinkedSavingsGoal: Bool {
        linkedSavingsGoal != nil
    }

    private func save() {
        guard let amount else { return }
        guard BudgetGroupRelationshipValidator.isValid(budget: selectedBudget, in: effectiveGroup) else {
            saveErrorMessage = String(localized: "Das ausgewählte Budget gehört zu einem anderen Budgetbereich.")
            return
        }
        let draft = draft(amount: amount)
        let repository: any FixedCostRepository = SwiftDataFixedCostRepository(modelContext: modelContext)
        do {
            let value = try repository.save(draft, to: fixedCost)

            if value.automaticBooking {
                try repository.processAutomaticBookings(
                    for: value,
                    savingsGoals: savingsGoals,
                    transactions: transactions
                )
            }

            Task {
                if !value.automaticBooking && value.reminderEnabled {
                    _ = await FixedCostNotificationScheduler.requestAuthorizationIfNeeded()
                }

                let allFixedCosts: [FixedCost]
                do {
                    allFixedCosts = try repository.allFixedCosts()
                } catch {
                    AppLogger.persistence.error(
                        "Fixkosten für die Benachrichtigungsplanung konnten nicht geladen werden: \(error)"
                    )
                    allFixedCosts = [value]
                }
                await FixedCostNotificationScheduler.reschedule(
                    fixedCosts: allFixedCosts,
                    transactions: transactions
                )
            }

            dismiss()
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    @ViewBuilder
    private var selectedBudgetValue: some View {
        if let selectedBudget {
            HStack(spacing: 7) {
                Image(systemName: selectedBudget.iconName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color(hexString: selectedBudget.iconColorHex))
                Text(selectedBudget.name)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        } else {
            Text("Kein Budget")
                .foregroundStyle(.tint)
                .lineLimit(1)
        }
    }

    private func closeBudgetMenu() {
        withAnimation(.easeInOut(duration: 0.16)) {
            showingBudgetMenu = false
        }
    }

}
