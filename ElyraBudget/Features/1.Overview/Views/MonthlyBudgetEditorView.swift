import SwiftData
import SwiftUI

struct MonthlyBudgetEditorView: View {
    let selectedGroup: BudgetGroup?
    let selectedDate: Date
    let isMonthlyStartPrompt: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Query(
        filter: #Predicate<BudgetGroup> { !$0.isArchived },
        sort: [SortDescriptor<BudgetGroup>(\.sortOrder)]
    )
    private var budgetGroups: [BudgetGroup]

    @State private var drafts: [UUID: MonthlyBudgetDraft] = [:]
    @State private var saveErrorMessage: String?

    init(
        selectedGroup: BudgetGroup?,
        selectedDate: Date,
        isMonthlyStartPrompt: Bool = false
    ) {
        self.selectedGroup = selectedGroup
        self.selectedDate = selectedDate
        self.isMonthlyStartPrompt = isMonthlyStartPrompt
    }

    private var editableGroups: [BudgetGroup] {
        if let selectedGroup {
            return [selectedGroup]
        }
        return budgetGroups
    }

    private var monthTitle: String {
        selectedDate.formatted(.dateTime.month(.wide).year())
    }

    /// The month's name, with the year only for another year.
    private var monthName: String {
        Calendar.current.isDate(selectedDate, equalTo: .now, toGranularity: .year)
            ? selectedDate.formatted(.dateTime.month(.wide))
            : monthTitle
    }

    var body: some View {
        NavigationStack {
            Form {
                if editableGroups.isEmpty {
                    Section {
                        ContentUnavailableView(
                            "Keine Bereiche vorhanden",
                            systemImage: "square.grid.2x2",
                            description: Text("Lege zuerst einen Budgetbereich an.")
                        )
                    }
                } else if let selectedGroup {
                    Section {
                        groupLabel(selectedGroup)
                    }

                    Section {
                        standardRow(for: selectedGroup)
                    } header: {
                        Text("Monatsbudget")
                    } footer: {
                        Text("Gilt für alle Monate ohne eigenen Betrag, auch für vergangene.")
                    }

                    Section {
                        monthRow(for: selectedGroup)
                        useStandardButton(for: selectedGroup)
                    } header: {
                        Text("Eigener Betrag je Monat")
                    } footer: {
                        Text("Leer lassen, um im \(monthName) das Monatsbudget zu verwenden.")
                    }
                } else {
                    ForEach(editableGroups) { group in
                        Section {
                            standardRow(for: group)
                            monthRow(for: group)
                            useStandardButton(for: group)
                        } header: {
                            groupLabel(group)
                        } footer: {
                            if group.id == editableGroups.last?.id {
                                Text("„Jeden Monat“ gilt für alle Monate ohne eigenen Betrag, auch für vergangene.")
                            }
                        }
                    }
                }
            }
            .safeAreaInset(edge: .top) {
                if isMonthlyStartPrompt {
                    Label(
                        "Ein neuer Monat hat begonnen. Lege jetzt dein Monatsbudget für \(monthTitle) fest.",
                        systemImage: "calendar.badge.clock"
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.vertical, 10)
                    .background(.thinMaterial)
                }
            }
            .navigationTitle(isMonthlyStartPrompt ? "Monatsbudget festlegen" : "Monatsbudget")
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .sheetToolbar(
                canConfirm: !editableGroups.isEmpty,
                cancelTitle: "Später",
                values: EditorValues(editableGroups.flatMap { draft(for: $0).editorFields }),
                onConfirm: save
            )
            .task {
                loadDrafts()
            }
            .saveErrorAlert(message: $saveErrorMessage)
        }
    }

    private func groupLabel(_ group: BudgetGroup) -> some View {
        Label {
            Text(group.name)
        } icon: {
            Image(systemName: group.iconName)
                .foregroundStyle(Color(hexString: group.iconColorHex))
        }
    }

    private func standardRow(for group: BudgetGroup) -> some View {
        HStack {
            Text("Jeden Monat")
            AmountEditorField(
                amount: binding(for: group, \.standard),
                label: "Jeden Monat",
                style: .row,
                placeholder: String(localized: "Kein Limit")
            )
            .environment(\.appCurrencyCode, group.currencyRawValue)
        }
    }

    private func monthRow(for group: BudgetGroup) -> some View {
        HStack {
            Text("Nur \(monthName)")
            // Empty means: the month takes the standard budget.
            AmountEditorField(
                amount: binding(for: group, \.monthValue),
                label: LocalizedStringResource("Nur \(monthName)"),
                style: .row,
                placeholder: String(localized: "Standard")
            )
            .environment(\.appCurrencyCode, group.currencyRawValue)
        }
    }

    @ViewBuilder
    private func useStandardButton(for group: BudgetGroup) -> some View {
        if draft(for: group).monthValue != nil {
            Button("Monatsbudget verwenden") {
                drafts[group.id]?.monthValue = nil
            }
        }
    }

    private func draft(for group: BudgetGroup) -> MonthlyBudgetDraft {
        drafts[group.id] ?? MonthlyBudgetDraft(group: group, month: selectedDate)
    }

    private func binding(
        for group: BudgetGroup,
        _ field: WritableKeyPath<MonthlyBudgetDraft, Decimal?>
    ) -> Binding<Decimal?> {
        Binding(
            get: { draft(for: group)[keyPath: field] },
            set: {
                var value = draft(for: group)
                value[keyPath: field] = $0
                drafts[group.id] = value
            }
        )
    }

    private func loadDrafts() {
        drafts = Dictionary(
            uniqueKeysWithValues: editableGroups.map { ($0.id, MonthlyBudgetDraft(group: $0, month: selectedDate)) }
        )
    }

    private func save() {
        let changes = editableGroups.map { (group: $0, change: draft(for: $0).change) }
        do {
            try SwiftDataBudgetGroupRepository(modelContext: modelContext)
                .saveMonthlyBudgets(changes, month: selectedDate)
            dismiss()
        } catch {
            saveErrorMessage = String(localized: "Das Monatsbudget konnte nicht gespeichert werden.")
        }
    }
}
