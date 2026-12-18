import SwiftData
import SwiftUI

private func recommendedSavingsContribution(
    for fixedCost: FixedCost,
    calendar: Calendar = .autoupdatingCurrent
) -> Decimal {
    guard let dueDate = fixedCost.nextDueDate(after: .now, calendar: calendar) else {
        return fixedCost.amount
    }

    let startMonth = calendar.dateInterval(of: .month, for: .now)?.start ?? .now
    let dueMonth = calendar.dateInterval(of: .month, for: dueDate)?.start ?? dueDate
    let months = max(
        1,
        calendar.dateComponents([.month], from: startMonth, to: dueMonth).month ?? 1
    )
    var rawRecommendation = fixedCost.amount / Decimal(months)
    var roundedRecommendation = rawRecommendation
    NSDecimalRound(&roundedRecommendation, &rawRecommendation, 2, .plain)
    return roundedRecommendation
}

struct SavingsGoalEditorView: View {
    let goal: SavingsGoal?
    let budgets: [Budget]
    let type: SavingsGoalType
    let group: BudgetGroup?

    @Environment(\.captureClose) private var captureClose
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.appCurrencyCode) private var currencyCode
    @Environment(ProAccessManager.self) private var proAccess

    @Query(sort: [SortDescriptor<Transaction>(\.date)])
    private var transactions: [Transaction]

    @Query(sort: [SortDescriptor<FixedCost>(\.createdAt)])
    private var fixedCosts: [FixedCost]

    @Query(filter: #Predicate<SavingsGoal> { !$0.isArchived })
    private var activeSavingsGoals: [SavingsGoal]

    @State private var name: String
    @State private var targetAmount: Decimal?
    @State private var hasTargetDate: Bool
    @State private var targetDate: Date
    @State private var contributionAmount: Decimal?
    @State private var frequency: SavingsFrequency
    @State private var schedule: SavingsSchedule
    @State private var anchorDate: Date
    @State private var automaticBooking: Bool
    @State private var note: String
    @State private var selectedBudget: Budget?
    @State private var selectedFixedCost: FixedCost?
    @State private var fixedCostToApply: FixedCost?
    @State private var selectedIcon: String
    @State private var selectedColorHex: String
    @State private var showingIconPicker = false
    @State private var saveErrorMessage: String?

    private let iconColumns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 5)
    private let featuredIcons = CategoryIconLibrary.budgetFeatured

    init(
        goal: SavingsGoal?,
        budgets: [Budget],
        type: SavingsGoalType? = nil,
        group: BudgetGroup? = nil,
        linkedFixedCost: FixedCost? = nil
    ) {
        self.goal = goal
        self.budgets = budgets
        self.type = goal?.type ?? type ?? .goal
        // An existing goal stays in its area, wherever it is opened from.
        self.group = goal?.group ?? group
        let prefill = linkedFixedCost
        _name = State(initialValue: goal?.name ?? prefill?.title ?? "")
        _targetAmount = State(initialValue: goal?.targetAmount ?? prefill?.amount)
        _hasTargetDate = State(initialValue: goal?.targetDate != nil)
        _targetDate = State(initialValue: goal?.targetDate ?? .now)
        _contributionAmount = State(
            initialValue: goal == nil
                ? prefill.map { recommendedSavingsContribution(for: $0) }
                : (goal?.contributionAmount == 0 ? nil : goal?.contributionAmount)
        )
        _frequency = State(initialValue: goal?.frequency ?? (prefill == nil ? .monthly : .monthly))
        _schedule = State(initialValue: goal?.schedule ?? .fixedDay)
        _anchorDate = State(initialValue: goal.map { OccurrenceDay.start(of: $0.anchorDate, calendar: .autoupdatingCurrent) } ?? .now)
        _automaticBooking = State(initialValue: goal?.automaticBooking ?? (prefill != nil))
        _note = State(initialValue: goal?.note ?? "")
        _selectedBudget = State(initialValue: goal?.budget)
        _selectedFixedCost = State(initialValue: goal?.fixedCost ?? linkedFixedCost)
        _selectedIcon = State(initialValue: goal?.iconName ?? "banknote")
        _selectedColorHex = State(initialValue: goal?.iconColorHex ?? "#34C759")
    }

    private var effectiveGroup: BudgetGroup? {
        group ?? selectedBudget?.group ?? selectedFixedCost?.group
    }

    var body: some View {
        EditorNavigation {
            Form {
                targetSection
                goalSection
                previewSection
                Section("Budgetbereich") {
                    BudgetGroupContextRow(group: effectiveGroup)
                }
                appearanceSection
                intervalSection
                fixedCostSection
                assignmentSection
                noteSection
            }
            .navigationTitle(goal == nil ? type.creationTitle : type.editTitle)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showingIconPicker) {
                IconPickerView(selectedIcon: $selectedIcon)
            }
            #endif
            .sheetToolbar(
                canConfirm: canSave,
                showsCancel: captureClose == nil,
                values: editorValues,
                onConfirm: save
            )
            .saveErrorAlert(message: $saveErrorMessage)
            .alert(
                "Sparziel automatisch ausfüllen?",
                isPresented: fixedCostPrefillConfirmationIsPresented,
                presenting: fixedCostToApply
            ) { fixedCost in
                Button("Daten übernehmen") { applyFixedCostPrefill(fixedCost) }
                Button("Nur verknüpfen", role: .cancel) { fixedCostToApply = nil }
            } message: { fixedCost in
                Text("Zielbetrag, Monatsbetrag und automatische Buchung werden aus „\(fixedCost.title)“ übernommen.")
            }
        }
    }

    private var previewSection: some View {
        Section("Vorschau") {
            AdaptiveStack(spacing: 14) {
                IconBadgeView(
                    iconName: selectedIcon,
                    color: selectedColor,
                    size: 48
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? String(localized: "Sparzielname") : name)
                        .font(.headline)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    Text(type == .goal ? (automaticBooking ? "Automatisches Sparen" : "Manuelle Einzahlung") : (automaticBooking ? "Automatische Rücklage" : "Manuelle Rücklage"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if !typeSize.isAccessibilitySize { Spacer() }

                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 3) {
                    Text(goal?.savedAmount(asOf: .now) ?? .zero, format: .currency(code: currencyCode))
                        .font(.headline)
                    if type == .goal, let targetAmount, targetAmount > 0 {
                        Text("von \(targetAmount, format: .currency(code: currencyCode))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private var targetSection: some View {
        if type == .goal {
            Section("Zielbetrag") {
                AmountEditorField(amount: $targetAmount, label: "Zielbetrag")
            }
        }
    }

    private var goalSection: some View {
        Section {
            TextField("Bezeichnung", text: $name)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.words)
                #endif

            if type == .goal {
                Toggle("Zieldatum festlegen", isOn: $hasTargetDate)
                if hasTargetDate {
                    DatePicker("Zieldatum", selection: $targetDate, displayedComponents: .date)
                }
            }
        } header: {
            Text(type.title)
        } footer: {
            Text(type == .goal ? "Ein Sparziel benötigt einen Zielbetrag." : "Eine freie Rücklage hat keinen festen Zielbetrag.")
        }
    }

    private var appearanceSection: some View {
        Section("Darstellung") {
            VStack(alignment: .leading, spacing: 12) {
                Text("Icon")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                LazyVGrid(columns: iconColumns, spacing: 12) {
                    ForEach(featuredIcons, id: \.self) { iconName in
                        iconButton(iconName)
                    }
                }

                Button {
                    showingIconPicker = true
                } label: {
                    HStack {
                        Text("Weitere Icons")
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                    .padding(.trailing, 22)
                }
                .buttonStyle(.plain)
                .padding(.top, 10)
            }
            .padding(.vertical, 6)

            PresetColorSelectionView(selection: $selectedColorHex)
        }
    }

    private func iconButton(_ iconName: String) -> some View {
        let isSelected = selectedIcon == iconName

        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                selectedIcon = iconName
            }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(isSelected ? selectedColor.opacity(0.18) : Color.secondary.opacity(0.08))
                    .frame(width: 48, height: 48)
                Image(systemName: iconName)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(isSelected ? selectedColor : .secondary)
                if isSelected {
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(selectedColor, lineWidth: 2)
                        .frame(width: 48, height: 48)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Icon auswählen")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var selectedColor: Color {
        Color(hexString: selectedColorHex)
    }

    private var currencySymbol: String {
        AppCurrency(rawValue: currencyCode)?.symbol ?? currencyCode
    }

    private var intervalSection: some View {
        Section {
            Toggle("Automatisch sparen", isOn: $automaticBooking)
            if automaticBooking {
                SavingsAmountRow(title: "Sparbetrag", amount: $contributionAmount, currencySymbol: currencySymbol)
                Picker("Häufigkeit", selection: $frequency) {
                    ForEach(SavingsFrequency.allCases) { Text($0.title).tag($0) }
                }
                if frequency.months != nil {
                    Picker("Abbuchung", selection: $schedule) {
                        ForEach(SavingsSchedule.allCases) { Text($0.title).tag($0) }
                    }
                }
                DatePicker("Startdatum", selection: $anchorDate, displayedComponents: .date)
            }
        } header: {
            Text("Intervall")
        }
    }

    private var assignmentSection: some View {
        Section {
            Menu {
                Button("Kein Budget") { selectedBudget = nil }
                ForEach(budgets, id: \.persistentModelID) { budget in
                    Button {
                        selectedBudget = budget
                    } label: {
                        Label(budget.name, systemImage: budget.iconName)
                    }
                }
            } label: {
                HStack {
                    Text("Budget")
                    Spacer()
                    selectedBudgetValue
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.secondary.opacity(0.55))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } header: {
            Text("Zuordnung")
        } footer: {
            Text("Automatische Sparbuchungen werden als Ausgabe vom ausgewählten Budget erfasst.")
        }
    }

    private var fixedCostSection: some View {
        Group {
            if type == .goal {
                Section {
                    Menu {
                        Button("Keine Fixkosten") { selectedFixedCost = nil }
                        ForEach(availableFixedCosts) { fixedCost in
                            Button {
                                selectFixedCost(fixedCost)
                            } label: {
                                Label(fixedCost.title, systemImage: "calendar.badge.clock")
                            }
                        }
                    } label: {
                        HStack {
                            Text("Fixkosten")
                            Spacer()
                            Text(selectedFixedCost?.title ?? String(localized: "Keine Fixkosten"))
                                .foregroundStyle(selectedFixedCost == nil ? Color.accentColor : Color.secondary)
                                .lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.secondary.opacity(0.55))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } header: {
                    Text("Ziel")
                } footer: {
                    Text("Eine verknüpfte Fixkostenposition bestimmt, wofür das Sparziel aufgebaut wird.")
                }
            }
        }
    }

    private var availableFixedCosts: [FixedCost] {
        let requiredGroup = group ?? selectedBudget?.group
        return fixedCosts.filter { fixedCost in
            // A goal cannot point to an installment plan.
            guard !fixedCost.isInstallment else { return false }
            let belongsToRequiredGroup = fixedCost.group === requiredGroup
                || (requiredGroup == nil && fixedCost.group == nil)
            guard fixedCost === selectedFixedCost || belongsToRequiredGroup else { return false }
            return fixedCost === selectedFixedCost || !(fixedCost.savingsGoals ?? []).contains { $0 !== goal && !$0.isArchived }
        }
    }

    private var noteSection: some View {
        Section("Notiz") {
            TextField("Optional", text: $note, axis: .vertical)
        }
    }

    private var editorValues: EditorValues {
        EditorValues([
            name, targetAmount, hasTargetDate, targetDate, contributionAmount,
            frequency, schedule, anchorDate, automaticBooking, note,
            selectedBudget?.id, selectedFixedCost?.id, selectedIcon, selectedColorHex
        ])
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !selectedIcon.isEmpty &&
        !selectedColorHex.isEmpty &&
        (type == .reserve || (targetAmount ?? 0) > 0) &&
        (!automaticBooking || (contributionAmount ?? 0) > 0)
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
        }
    }

    private var fixedCostPrefillConfirmationIsPresented: Binding<Bool> {
        Binding(
            get: { fixedCostToApply != nil },
            set: { if !$0 { fixedCostToApply = nil } }
        )
    }

    private func selectFixedCost(_ fixedCost: FixedCost) {
        guard selectedFixedCost !== fixedCost else { return }
        selectedFixedCost = fixedCost
        fixedCostToApply = fixedCost
    }

    private func applyFixedCostPrefill(_ fixedCost: FixedCost) {
        name = fixedCost.title
        targetAmount = fixedCost.amount
        contributionAmount = recommendedSavingsContribution(for: fixedCost)
        automaticBooking = true
        frequency = .monthly
        schedule = .fixedDay
        anchorDate = .now
        fixedCostToApply = nil
    }

    /// In the capture sheet the whole sheet closes, not only the pushed page.
    private func close() {
        if let captureClose { captureClose.action() } else { dismiss() }
    }

    private func save() {
        guard canSave else { return }
        guard BudgetGroupRelationshipValidator.isValid(budget: selectedBudget, in: effectiveGroup),
              BudgetGroupRelationshipValidator.isValid(fixedCost: selectedFixedCost, in: effectiveGroup)
        else {
            saveErrorMessage = String(localized: "Die Zuordnung gehört zu einem anderen Budgetbereich.")
            return
        }

        if goal == nil,
           let selectedFixedCost,
           activeSavingsGoals.contains(where: { $0.fixedCost === selectedFixedCost }) {
            saveErrorMessage = String(localized: "Für diese Fixkostenposition existiert bereits ein aktives Sparziel.")
            return
        }

        let draft = SavingsGoalDraft(
            name: name,
            type: type,
            iconName: selectedIcon,
            iconColorHex: selectedColorHex,
            targetAmount: targetAmount,
            targetDate: hasTargetDate ? targetDate : nil,
            contributionAmount: contributionAmount,
            frequency: frequency,
            schedule: schedule,
            anchorDate: anchorDate,
            automaticBooking: automaticBooking,
            note: note,
            budget: selectedBudget,
            fixedCost: selectedFixedCost,
            group: effectiveGroup
        )
        let repository: any SavingsRepository = SwiftDataSavingsRepository(modelContext: modelContext)
        do {
            let value = try repository.save(draft, to: goal)
            if value.automaticBooking {
                try repository.processAutomaticBookings(for: value, transactions: transactions)
            }
            close()
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }
}

private struct SavingsAmountRow: View {
    let title: LocalizedStringKey
    @Binding var amount: Decimal?
    let currencySymbol: String

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            TextField(
                Decimal.zero.formatted(.number.precision(.fractionLength(2))),
                value: $amount,
                format: .number.precision(.fractionLength(0 ... 2))
            )
            .multilineTextAlignment(.trailing)
            .frame(minWidth: 100)
            #if os(iOS)
            .keyboardType(.decimalPad)
            #endif
            .accessibilityLabel(title)
            .amountLimit($amount)

            Text(currencySymbol)
                .foregroundStyle(.secondary)
                .frame(minWidth: 22, alignment: .leading)
                .accessibilityHidden(true)
        }
    }
}
