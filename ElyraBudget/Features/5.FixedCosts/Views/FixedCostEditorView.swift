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

    init(fixedCost: FixedCost?, budgets: [Budget], group: BudgetGroup? = nil) {
        self.fixedCost = fixedCost
        self.budgets = budgets
        _group = State(initialValue: group ?? fixedCost?.group)
        _title = State(initialValue: fixedCost?.title ?? "")
        _amount = State(initialValue: fixedCost?.amount)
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
                    Section {
                        VStack(spacing: 0) {
                            TextField("Bezeichnung", text: $title)
                                .padding(.horizontal, 17)
                                .frame(minHeight: 56)

                            Divider()
                                .padding(.horizontal, 17)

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

                    Section("Intervall") {
                        Picker("Häufigkeit", selection: $frequency) {
                            ForEach(FixedCostFrequency.allCases) { Text($0.title).tag($0) }
                        }
                        if frequency.months != nil {
                            Picker("Abbuchung", selection: $schedule) {
                                ForEach(FixedCostSchedule.allCases) { Text($0.title).tag($0) }
                            }
                        }
                        DatePicker("Startdatum", selection: $anchorDate, displayedComponents: .date)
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

                    if fixedCost != nil {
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
                        Toggle("Fixkosten pausieren", isOn: $isPaused)
                        if isPaused {
                            DatePicker("Pausiert bis", selection: $pauseUntil, displayedComponents: .date)
                            Text("Nach diesem Datum wird die Fixkostenbuchung wieder fällig.")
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
            #if os(macOS)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            #endif
            .navigationTitle("Fixkosten")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") { save() }
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || amount == nil)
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

    private var cardBackground: Color {
        #if os(iOS)
        Color(uiColor: .secondarySystemGroupedBackground)
        #else
        Color.secondary.opacity(0.08)
        #endif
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
            saveErrorMessage = "Das ausgewählte Budget gehört zu einem anderen Budgetbereich."
            return
        }
        let draft = FixedCostDraft(
            title: title,
            amount: amount,
            frequency: frequency,
            schedule: schedule,
            anchorDate: anchorDate,
            automaticBooking: automaticBooking,
            reminderEnabled: reminderEnabled,
            isPaused: isPaused,
            pauseUntil: pauseUntil,
            note: note,
            budget: selectedBudget,
            group: effectiveGroup
        )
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
