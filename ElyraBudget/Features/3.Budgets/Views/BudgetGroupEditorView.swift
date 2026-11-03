import SwiftData
import SwiftUI
import os

struct BudgetGroupEditorView: View {
    let group: BudgetGroup?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appCurrencyCode) private var currencyCode
    @Query private var transactions: [Transaction]
    @Query private var savingsGoals: [SavingsGoal]
    @Query private var savingsContributions: [SavingsContribution]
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
    @State private var showingRoundUpConfirmation = false
    @State private var saveErrorMessage: String?

    private let iconColumns = Array(
        repeating: GridItem(.flexible(), spacing: 12),
        count: 5
    )

    private let featuredIcons = CategoryIconLibrary.budgetFeatured

    init(group: BudgetGroup?, selectedDate: Date = .now) {
        self.group = group
        _name = State(initialValue: group?.name ?? "")
        _selectedIcon = State(initialValue: group?.iconName ?? "person.2.fill")
        _selectedColorHex = State(initialValue: group?.iconColorHex ?? ColorPreset.blue.hex)
        _standardMonthlyBudget = State(initialValue: group.flatMap { $0.standardMonthlyBudget > 0 ? $0.standardMonthlyBudget : nil })
        _greenBudgetThreshold = State(initialValue: group?.greenBudgetThreshold ?? 70)
        _orangeBudgetThreshold = State(initialValue: group?.orangeBudgetThreshold ?? 100)
        let month = Calendar.current.dateInterval(of: .month, for: selectedDate)?.start ?? selectedDate
        self.selectedMonth = month
        _hasMonthlyOverride = State(initialValue: group?.monthlyAllocation(for: month) != nil)
        _monthlyOverride = State(initialValue: group?.monthlyAllocation(for: month)?.amount)
        _roundUpTransactionsEnabled = State(initialValue: group?.roundUpTransactionsEnabled ?? false)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Budgetbereich") {
                    TextField("Bezeichnung", text: $name)
                }

                Section {
                    HStack {
                        Text("Jeden Monat automatisch")
                        Spacer()
                        TextField("Kein Kontingent", value: $standardMonthlyBudget, format: .number.precision(.fractionLength(0 ... 2)))
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 130)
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

                    Text("Ausgaben werden auf den nächsten vollen Euro aufgerundet. Die Differenz wird automatisch als freie Rücklage gespeichert.")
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
            }
            #if os(macOS)
            .formStyle(.grouped)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            #endif
            .navigationTitle(group == nil ? "Neuer Bereich" : "Bereich bearbeiten")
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
                Text("Wenn du diese Funktion aktivierst, werden die Ausgaben in diesem Bereich auf den nächsten vollen Euro aufgerundet. Die jeweilige Differenz wird automatisch in einer neuen freien Rücklage gesammelt.")
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .saveErrorAlert(message: $saveErrorMessage)
        }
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
            Text("Die Farben der Budgetkarte zeigen, wie viel dieses Bereichs bereits verwendet wurde.")
        }
    }

    private func save() {
        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedName.isEmpty else { return }

        let value = group ?? BudgetGroup()
        value.name = cleanedName
        value.iconName = selectedIcon
        value.iconColorHex = selectedColorHex
        value.updatedAt = .now
        value.standardMonthlyBudget = normalizedStandardMonthlyBudget
        value.greenBudgetThreshold = greenBudgetThreshold
        value.orangeBudgetThreshold = orangeBudgetThreshold
        if group == nil {
            value.sortOrder = 0
            modelContext.insert(value)
        }

        let monthStart = Calendar.current.dateInterval(of: .month, for: selectedMonth)?.start ?? selectedMonth
        var deletedMonthlyAllocationKey: String?
        if hasMonthlyOverride {
            if let existing = value.monthlyAllocation(for: monthStart) {
                existing.amount = normalizedMonthlyOverride
                existing.updatedAt = .now
            } else {
                let allocation = BudgetGroupMonthlyAllocation(
                    monthStart: monthStart,
                    amount: normalizedMonthlyOverride,
                    group: value
                )
                modelContext.insert(allocation)
            }
        } else if let existing = value.monthlyAllocation(for: monthStart) {
            deletedMonthlyAllocationKey = CloudKitSharedAreaService.allocationKey(for: existing.monthStart)
            modelContext.delete(existing)
        }

        if roundUpTransactionsEnabled {
            do {
                try TransactionRoundUpService.enable(
                    for: value,
                    transactions: transactions,
                    savingsGoals: savingsGoals,
                    contributions: savingsContributions,
                    modelContext: modelContext
                )
            } catch {
                saveErrorMessage = "Die Aufrundung konnte nicht aktiviert werden."
                return
            }
        }

        if let deletedMonthlyAllocationKey {
            CloudKitSharedAreaService.prepareDeletion(
                key: deletedMonthlyAllocationKey,
                kind: .allocation,
                groupID: value.id,
                modelContext: modelContext
            )
        }

        do {
            try modelContext.save()
            if let deletedMonthlyAllocationKey {
                CloudKitSharedAreaService.finalizeDeletion(
                    key: deletedMonthlyAllocationKey,
                    kind: .allocation,
                    groupID: value.id
                )
            }
            dismiss()
        } catch {
            modelContext.rollback()
            saveErrorMessage = "Der Budgetbereich konnte nicht gespeichert werden."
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
        AppCurrency(rawValue: currencyCode)?.symbol ?? currencyCode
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
