import SwiftData
import SwiftUI

enum SavingsContributionKind: String, CaseIterable, Identifiable {
    case deposit
    case withdrawal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .deposit: String(localized: "Einzahlen")
        case .withdrawal: String(localized: "Auszahlen")
        }
    }
}

struct SavingsContributionEditorView: View {
    let goal: SavingsGoal
    let budgets: [Budget]
    let kind: SavingsContributionKind

    private var effectiveGroup: BudgetGroup? {
        goal.group ?? selectedBudget?.group ?? goal.budget?.group
    }

    private var availableBudgets: [Budget] {
        budgets.filter { budget in
            guard let group = goal.group else { return true }
            return budget.group === group
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appCurrencyCode) private var currencyCode

    @State private var amount: Decimal?
    @State private var date = Date.now
    @State private var note = ""
    @State private var selectedBudget: Budget?
    @State private var saveErrorMessage: String?

    init(
        goal: SavingsGoal,
        budgets: [Budget],
        kind: SavingsContributionKind = .deposit
    ) {
        self.goal = goal
        self.budgets = budgets
        self.kind = kind
        _amount = State(initialValue: nil)
        _selectedBudget = State(initialValue: goal.budget?.ifActive)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    AmountEditorField(amount: $amount, focusOnAppear: true)
                }

                Section("Sparziel") {
                    Text(goal.name)
                        .font(.headline)
                    DatePicker("Datum", selection: $date, displayedComponents: .date)
                    TextField("Notiz (optional)", text: $note, axis: .vertical)
                }

                Section {
                    HStack {
                        Text(kind == .deposit ? "Vom Budget abziehen" : "Dem Budget gutschreiben")
                        Spacer()
                        Menu {
                            Button("Kein Budget") { selectedBudget = nil }
                            ForEach(availableBudgets, id: \.persistentModelID) { budget in
                                Button {
                                    selectedBudget = budget
                                } label: {
                                    Label(budget.name, systemImage: budget.iconName)
                                }
                            }
                        } label: {
                            Text(selectedBudget?.name ?? String(localized: "Kein Budget"))
                                .foregroundStyle(
                                    selectedBudget == nil
                                        ? AnyShapeStyle(.tint)
                                        : AnyShapeStyle(.secondary)
                                )
                        }
                    }
                } footer: {
                    Text(kind == .deposit
                        ? "Die Einzahlung wird als Ausgabe vom ausgewählten Budget erfasst."
                        : "Die Auszahlung wird dem ausgewählten Budget gutgeschrieben.")
                }
            }
            .navigationTitle(kind.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .sheetToolbar(
                canConfirm: (amount ?? 0) > 0,
                values: EditorValues([amount, date, note, selectedBudget?.id]),
                onConfirm: save
            )
            .saveErrorAlert(message: $saveErrorMessage)
        }
    }

    private func save() {
        guard let amount, amount > 0 else { return }
        let signedAmount = kind == .deposit ? amount : -amount
        guard kind == .deposit || goal.savedAmount + signedAmount >= 0 else {
            saveErrorMessage = String(localized: "Die Auszahlung darf den aktuellen Sparstand nicht überschreiten.")
            return
        }
        guard BudgetGroupRelationshipValidator.isValid(budget: selectedBudget, in: effectiveGroup) else {
            saveErrorMessage = String(localized: "Die Zuordnung gehört zu einem anderen Budgetbereich.")
            return
        }

        let draft = SavingsContributionDraft(
            amount: amount,
            isDeposit: kind == .deposit,
            date: date,
            note: note,
            budget: selectedBudget,
            group: effectiveGroup
        )
        do {
            try SwiftDataSavingsRepository(modelContext: modelContext).add(draft, to: goal)
            dismiss()
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }
}
