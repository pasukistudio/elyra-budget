import SwiftData
import SwiftUI

struct BudgetGroupEditorView: View {
    let group: BudgetGroup?
    private let onCreate: (BudgetGroup) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appCurrencyCode) private var inheritedCurrencyCode
    @Query private var allGroups: [BudgetGroup]
    @Query private var savingsGoals: [SavingsGoal]
    @State private var name: String
    @State private var selectedIcon: String
    @State private var selectedColorHex: String
    @State private var standardMonthlyBudget: Decimal?
    @State private var greenBudgetThreshold: Int
    @State private var orangeBudgetThreshold: Int
    private let selectedMonth: Date
    @State private var hasMonthlyOverride: Bool
    @State private var monthlyOverride: Decimal?
    @State private var showingIconPicker = false
    @State private var roundUpTransactionsEnabled: Bool
    @State private var currencyCode: String
    /// What the account says about this area, for the question who may choose its currency.
    @State private var accountStatus: AccountAreaStatus = .checking
    @Query private var settings: [UserSettings]
    @State private var showingRoundUpConfirmation = false
    @State private var saveErrorMessage: String?
    /// Carried out once the page is gone, so it never shows a deleted area.
    @State private var removal: AreaRemoval?

    private let iconColumns = Array(
        repeating: GridItem(.flexible(), spacing: 12),
        count: 5
    )

    private let featuredIcons = CategoryIconLibrary.budgetFeatured

    init(
        group: BudgetGroup?,
        selectedDate: Date = .now,
        onCreate: @escaping (BudgetGroup) -> Void = { _ in }
    ) {
        self.onCreate = onCreate
        self.group = group
        _name = State(initialValue: group?.name ?? "")
        _selectedIcon = State(initialValue: group?.iconName ?? "person.2.fill")
        _selectedColorHex = State(initialValue: group?.iconColorHex ?? BrandColor.lightHex)
        _standardMonthlyBudget = State(initialValue: group.flatMap { $0.standardMonthlyBudget > 0 ? $0.standardMonthlyBudget : nil })
        _greenBudgetThreshold = State(initialValue: group?.greenBudgetThreshold ?? 70)
        _orangeBudgetThreshold = State(initialValue: group?.orangeBudgetThreshold ?? 100)
        let month = Calendar.current.dateInterval(of: .month, for: selectedDate)?.start ?? selectedDate
        self.selectedMonth = month
        _hasMonthlyOverride = State(initialValue: group?.monthlyAllocation(for: month) != nil)
        _monthlyOverride = State(initialValue: group?.monthlyAllocation(for: month)?.amount)
        _roundUpTransactionsEnabled = State(initialValue: group?.roundUpTransactionsEnabled ?? false)
        _currencyCode = State(initialValue: group?.currencyRawValue ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Bezeichnung", text: $name)
                        // A name is not prose: no word is swapped for another.
                        .autocorrectionDisabled()
                        .disabled(keepsName)
                        .foregroundStyle(keepsName ? .secondary : .primary)
                } header: {
                    Text("Budgetbereich")
                } footer: {
                    if keepsName {
                        Text("„Persönlich“ behält seinen Namen.")
                    } else if isNameTaken {
                        Text("Es gibt schon einen Bereich „Persönlich“.")
                    }
                }

                if let group {
                    BudgetGroupSharingSection(group: group, remove: close)
                }

                currencySection

                Section {
                    HStack {
                        Text("Jeden Monat automatisch")
                        Spacer()
                        TextField("Kein Kontingent", value: $standardMonthlyBudget, format: .number.precision(.fractionLength(0 ... 2)))
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 130)
                            #if os(iOS)
                            .keyboardType(.decimalPad)
                            #endif
                            .accessibilityLabel("Jeden Monat automatisch")
                            .amountLimit($standardMonthlyBudget)
                        Text(currencySymbol)
                            .foregroundStyle(.secondary)
                    }

                } header: {
                    Text("Standardbudget")
                } footer: {
                    Text("Dieses Budget gilt automatisch für Monate ohne eigene Anpassung.")
                }

                Section {
                    HStack {
                        Text("Individueller Betrag für \(monthTitle)")
                        Spacer()
                        TextField(
                            "Standard",
                            value: monthlyOverrideBinding,
                            format: .number.precision(.fractionLength(0 ... 2))
                        )
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 130)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                        .accessibilityLabel("Individueller Betrag für \(monthTitle)")
                        .amountLimit(monthlyOverrideBinding)
                        Text(currencySymbol)
                            .foregroundStyle(.secondary)
                    }

                    if hasMonthlyOverride {
                        Button("Standardbudget verwenden") {
                            hasMonthlyOverride = false
                            monthlyOverride = nil
                        }
                    } else {
                        Text("Aktuell wird das Standardbudget verwendet.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Budget diesen Monat")
                } footer: {
                    Text("Dieser Betrag gilt nur für \(monthTitle). In allen anderen Monaten wird das Standardbudget verwendet.")
                }

                budgetStatusSection

                Section("Automatisches Sparen") {
                    Toggle("Buchungen aufrunden", isOn: Binding(
                        get: { roundUpTransactionsEnabled },
                        set: { newValue in
                            if newValue {
                                showingRoundUpConfirmation = true
                            } else {
                                roundUpTransactionsEnabled = false
                            }
                        }
                    ))

                    Text("Neue Ausgaben werden auf ganze Beträge aufgerundet, zum Beispiel 4,30 auf 5,00. Die Differenz wird automatisch als freie Rücklage gespeichert. Gilt für Ausgaben, die du selbst einträgst. Fixkosten, Sparen und Import bleiben unverändert, ebenso bestehende Buchungen, auch beim Ausschalten.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Darstellung") {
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
                        Label("Weitere Icons", systemImage: "chevron.right")
                            .labelStyle(.titleAndIcon)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    PresetColorSelectionView(selection: $selectedColorHex)
                }

                if let group {
                    BudgetGroupRemovalSection(group: group, remove: close)
                }
            }
            .onDisappear {
                if let removal, let group {
                    removal.perform(on: group, context: modelContext)
                }
            }
            .navigationTitle(group?.name ?? String(localized: "Neuer Bereich"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .sheet(isPresented: $showingIconPicker) {
                IconPickerView(selectedIcon: $selectedIcon)
            }
            .alert("Buchungen automatisch aufrunden?", isPresented: $showingRoundUpConfirmation) {
                Button("Aufrundung aktivieren") {
                    roundUpTransactionsEnabled = true
                }
                Button("Abbrechen", role: .cancel) { }
            } message: {
                Text("Ab jetzt werden neue Ausgaben, die du selbst einträgst, in diesem Bereich auf ganze Beträge aufgerundet. Die jeweilige Differenz wird automatisch in einer freien Rücklage gesammelt. Fixkosten, Sparen, Import und bestehende Buchungen bleiben unverändert.")
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isNameTaken)
                }
            }
            .saveErrorAlert(message: $saveErrorMessage)
        }
    }

    // MARK: - Währung

    private var ownCurrency: AppCurrency {
        AppCurrency.resolved(settings.first?.currencyRawValue)
    }

    /// The currency shown and used; a new area starts with the person's own.
    private var chosenCurrency: String {
        currencyCode.isEmpty ? ownCurrency.rawValue : currencyCode
    }

    private var currencyChoices: [AppCurrency] {
        CurrencyFeature.choicesForArea(current: AppCurrency.resolved(chosenCurrency), own: ownCurrency)
    }

    /// Why the currency cannot be changed, if it cannot.
    private var currencyLockReason: String? {
        guard let group else { return nil }
        if group.hasCurrencyContent {
            return String(localized: "Die Währung lässt sich nicht mehr ändern, weil der Bereich schon Buchungen, Fixkosten oder Sparziele enthält. Lege für eine andere Währung einen neuen Bereich an.")
        }
        if case .member = accountStatus {
            return String(localized: "Nur die Besitzerin oder der Besitzer des Bereichs kann die Währung ändern.")
        }
        return nil
    }

    private var currencySection: some View {
        Section {
            Picker("Währung", selection: Binding(
                get: { AppCurrency.resolved(chosenCurrency) },
                set: { currencyCode = $0.rawValue }
            )) {
                // A code this version does not know stays as it is.
                if AppCurrency(rawValue: chosenCurrency) == nil {
                    Text(chosenCurrency).tag(AppCurrency.resolved(chosenCurrency))
                }
                ForEach(currencyChoices) { currency in
                    Text(currency.title).tag(currency)
                }
            }
            .disabled(currencyLockReason != nil || AppCurrency(rawValue: chosenCurrency) == nil)
        } header: {
            Text("Währung")
        } footer: {
            if let reason = currencyLockReason {
                Text(reason)
            } else {
                Text("Alle Beträge in diesem Bereich gelten in dieser Währung. Es wird nie umgerechnet.")
            }
        }
        .task(id: group?.id) {
            if let group { accountStatus = await AreaOwnership.status(of: group.id) }
        }
    }

    private var keepsName: Bool {
        BudgetGroup.keepsName(group, among: allGroups)
    }

    private var isNameTaken: Bool {
        BudgetGroup.isNameTaken(name, for: group, among: allGroups)
    }

    private func close(_ value: AreaRemoval) {
        removal = value
        dismiss()
    }

    private var budgetStatusSection: some View {
        Section {
            Stepper {
                LabeledContent("Grün bis") {
                    Text("\(greenBudgetThreshold) %")
                        .foregroundStyle(.green)
                }
            } onIncrement: {
                greenBudgetThreshold = min(greenBudgetThreshold + 1, orangeBudgetThreshold - 1)
            } onDecrement: {
                greenBudgetThreshold = max(greenBudgetThreshold - 1, 1)
            }

            Stepper {
                LabeledContent("Orange bis") {
                    Text("\(orangeBudgetThreshold) %")
                        .foregroundStyle(.orange)
                }
            } onIncrement: {
                orangeBudgetThreshold += 1
            } onDecrement: {
                orangeBudgetThreshold = max(orangeBudgetThreshold - 1, greenBudgetThreshold + 1)
            }

            LabeledContent("Rot ab") {
                Text("\(orangeBudgetThreshold + 1) %")
                    .foregroundStyle(.red)
            }
        } header: {
            Text("Budgetstatus")
        } footer: {
            Text("Die Budgetkarte ist bis \(greenBudgetThreshold) % des Budgets grün, bis \(orangeBudgetThreshold) % orange und darüber rot.")
        }
    }

    private func save() {
        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedName.isEmpty else { return }

        let monthStart = Calendar.current.dateInterval(of: .month, for: selectedMonth)?.start ?? selectedMonth
        let draft = BudgetGroupDraft(
            name: cleanedName,
            iconName: selectedIcon,
            iconColorHex: selectedColorHex,
            standardMonthlyBudget: normalizedStandardMonthlyBudget,
            greenBudgetThreshold: greenBudgetThreshold,
            orangeBudgetThreshold: orangeBudgetThreshold,
            monthStart: monthStart,
            monthlyOverride: hasMonthlyOverride ? normalizedMonthlyOverride : nil,
            roundUpTransactionsEnabled: roundUpTransactionsEnabled,
            currencyRawValue: savedCurrency
        )
        let roundUp = RoundUpActivationContext(savingsGoals: savingsGoals)

        do {
            let saved = try SwiftDataBudgetGroupRepository(modelContext: modelContext)
                .save(draft, to: group, roundUp: roundUp)
            if group == nil {
                onCreate(saved)
            }
            dismiss()
        } catch {
            saveErrorMessage = String(localized: "Der Budgetbereich konnte nicht gespeichert werden.")
        }
    }

    private var selectedColor: Color {
        Color(hexString: selectedColorHex)
    }

    private var monthTitle: String {
        selectedMonth.formatted(.dateTime.month(.wide).year())
    }

    private var monthlyOverrideBinding: Binding<Decimal> {
        Binding(
            get: {
                monthlyOverride ?? standardMonthlyBudget ?? .zero
            },
            set: { newValue in
                monthlyOverride = newValue
                hasMonthlyOverride = true
            }
        )
    }

    private var currencySymbol: String {
        AppCurrency(rawValue: chosenCurrency)?.symbol ?? chosenCurrency
    }

    /// Nil leaves the area's currency as it is. A locked area keeps its own.
    private var savedCurrency: String? {
        guard currencyLockReason == nil else { return nil }
        return group == nil ? chosenCurrency : (currencyCode == group?.currencyRawValue ? nil : currencyCode)
    }

    private var normalizedStandardMonthlyBudget: Decimal {
        guard let standardMonthlyBudget, standardMonthlyBudget > 0 else { return 0 }
        return standardMonthlyBudget
    }

    private var normalizedMonthlyOverride: Decimal {
        guard let monthlyOverride, monthlyOverride >= 0 else { return 0 }
        return monthlyOverride
    }

    private func iconButton(_ iconName: String) -> some View {
        let isSelected = selectedIcon == iconName

        return Button {
            selectedIcon = iconName
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? selectedColor.opacity(0.18) : Color.secondary.opacity(0.08))
                    .frame(width: 48, height: 48)
                Image(systemName: iconName)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(isSelected ? selectedColor : .secondary)
                if isSelected {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(selectedColor, lineWidth: 2)
                        .frame(width: 48, height: 48)
                }
            }
        }
        .buttonStyle(.plain)
    }

}
