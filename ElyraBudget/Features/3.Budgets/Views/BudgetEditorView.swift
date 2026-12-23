import SwiftData
import OSLog
import SwiftUI
import UserNotifications

struct BudgetEditorView: View {
    let budget: Budget?
    let group: BudgetGroup?
    @Environment(\.appCurrencyCode) private var currencyCode

    @Environment(\.captureClose) private var captureClose
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var typeSize

    @Query private var userSettings: [UserSettings]

    @State private var name: String
    @State private var limit: Decimal?

    @State private var selectedIcon: String
    @State private var selectedColorHex: String

    @State private var includesFixedCosts: Bool
    @State private var saveErrorMessage: String?
    /// An ended budget with the same name, offered instead of a copy.
    @State private var restorableBudget: Budget?

    // MARK: - Initialisierung

    init(
        budget: Budget? = nil,
        group: BudgetGroup? = nil
    ) {
        self.budget = budget
        self.group = group ?? budget?.group

        let initialLimit: Decimal?

        if let budget, budget.limit > 0 {
            initialLimit = budget.limit
        } else {
            initialLimit = nil
        }

        _name = State(
            initialValue: budget?.name ?? ""
        )

        _limit = State(
            initialValue: initialLimit
        )

        _selectedIcon = State(
            initialValue: budget?.iconName ?? "cart.fill"
        )

        _selectedColorHex = State(
            initialValue: budget?.iconColorHex ?? "#FF9500"
        )

        _includesFixedCosts = State(
            initialValue: budget?.includesFixedCosts ?? true
        )
    }

    // MARK: - Verfügbare Farben

    var body: some View {
        EditorNavigation {
            Form {
                limitSection
                nameSection
                previewSection
                Section("Bereich") {
                    BudgetGroupContextRow(group: group)
                }
                appearanceSection
                calculationSection
            }
            .navigationTitle(
                budget == nil
                    ? String(localized: "Neues Budget")
                    : String(localized: "Budget")
            )

            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif

                .sheetToolbar(
                    canConfirm: canSave,
                    showsCancel: captureClose == nil,
                    values: EditorValues([name, limit, selectedIcon, selectedColorHex, includesFixedCosts]),
                    onConfirm: saveBudget
                )
                .saveErrorAlert(message: $saveErrorMessage)
                .alert(
                    "Budget wiederherstellen?",
                    isPresented: Binding(
                        get: { restorableBudget != nil },
                        set: { if !$0 { restorableBudget = nil } }
                    ),
                    presenting: restorableBudget
                ) { archived in
                    Button("Wiederherstellen") { restore(archived) }
                    Button("Neu anlegen") { createNew() }
                    Button("Abbrechen", role: .cancel) { restorableBudget = nil }
                } message: { archived in
                    Text("Du hattest „\(archived.name)“ in diesem Bereich schon einmal. Wiederherstellen bringt es mit seinen bisherigen Einstellungen ab diesem Monat zurück; die Monate dazwischen bleiben unverändert. „Neu anlegen“ erstellt ein neues, leeres Budget.")
                }
        }
    }

    // MARK: - Vorschau

    private var previewSection: some View {
        Section("Vorschau") {
            AdaptiveStack(spacing: 14) {
                IconBadgeView(
                    iconName: selectedIcon,
                    color: Color(hexString: selectedColorHex),
                    size: 48
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(
                        cleanedName.isEmpty
                            ? String(localized: "Budgetname")
                            : cleanedName
                    )
                    .font(.headline)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)

                    Text("Ausgaben: \((budget?.spentAmount(in: .now) ?? .zero).formatted(.currency(code: currencyCode)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if !typeSize.isAccessibilitySize { Spacer() }

                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 3) {
                    Text("Limit")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let limit, limit > 0 {
                        Text(
                            limit,
                            format: .currency(
                                code: currencyCode
                            )
                        )
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    } else {
                        Text("Kein Limit")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                    }
                }
                .layoutPriority(1)
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: - Budget

    private var limitSection: some View {
        Section {
            AmountEditorField(amount: $limit, focusOnAppear: budget == nil, label: "Limit je Monat")
        } header: {
            Text("Limit je Monat")
        } footer: {
            Text(
                "Das Limit ist optional. Ohne Limit dient das Budget nur als Kategorie für deine Buchungen. Ein neues Limit gilt ab diesem Monat, frühere Monate bleiben unverändert."
            )
        }
    }

    private var nameSection: some View {
        Section("Name") {
            TextField(
                "Name",
                text: $name
            )
            .autocorrectionDisabled()

            #if os(iOS)
            .textInputAutocapitalization(.words)
            #endif
        }
    }

    // MARK: - Darstellung

    private var appearanceSection: some View {
        Section("Darstellung") {
            IconGridSection(selection: $selectedIcon, color: selectedColor)

            PresetColorSelectionView(selection: $selectedColorHex)
        }
    }

    // MARK: - Berechnung

    private var calculationSection: some View {
        Section {
            Toggle(
                "Fixkosten anrechnen",
                isOn: $includesFixedCosts
            )
        } footer: {
            Text(
                "Ist diese Option aktiviert, werden später auch Fixkosten berücksichtigt, die diesem Budget zugeordnet sind."
            )
        }
    }

    // MARK: - Werte

    private var cleanedName: String {
        name.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
    }

    private var selectedColor: Color {
        Color(hexString: selectedColorHex)
    }

    private var normalizedLimit: Decimal {
        guard let limit, limit > 0 else {
            return 0
        }

        return limit
    }

    private var canSave: Bool {
        !cleanedName.isEmpty &&
            !selectedIcon.isEmpty &&
            !selectedColorHex.isEmpty
    }

    // MARK: - Speichern

    /// In the capture sheet the whole sheet closes, not only the pushed page.
    private func close() {
        if let captureClose { captureClose.action() } else { dismiss() }
    }

    private func askForWarnings(limit: Decimal) {
        let preferences = NotificationPreferences(settings: userSettings.first)
        Task {
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            guard preferences.asksAfterSavingBudget(limit: limit, status: status) else { return }
            _ = await FixedCostNotificationScheduler.requestAuthorizationIfNeeded()
        }
    }

    private var repository: SwiftDataBudgetRepository {
        SwiftDataBudgetRepository(modelContext: modelContext)
    }

    private func saveBudget() {
        guard canSave else {
            return
        }
        if budget == nil, let match = try? repository.archivedBudget(named: cleanedName, in: group) {
            restorableBudget = match
            return
        }
        createNew()
    }

    private func restore(_ archived: Budget) {
        restorableBudget = nil
        let order = ((try? modelContext.fetch(FetchDescriptor<Budget>())) ?? [])
            .filter { !$0.isArchived && $0.group?.id == group?.id }
            .map(\.sortOrder).max().map { $0 + 1 } ?? 0
        do {
            try repository.restore(archived, sortOrder: order)
            askForWarnings(limit: archived.limit)
            close()
        } catch {
            AppLogger.persistence.error("Budget konnte nicht wiederhergestellt werden: \(error)")
            saveErrorMessage = String(localized: "Das Budget konnte nicht wiederhergestellt werden.")
        }
    }

    private func createNew() {
        restorableBudget = nil

        let draft = BudgetDraft(
            name: cleanedName,
            iconName: selectedIcon,
            iconColorHex: selectedColorHex,
            limit: normalizedLimit,
            includesFixedCosts: includesFixedCosts,
            group: group
        )
        do {
            try SwiftDataBudgetRepository(modelContext: modelContext).save(draft, to: budget)
            askForWarnings(limit: draft.limit)
            close()
        } catch {
            AppLogger.persistence.error(
                "Budget konnte nicht gespeichert werden: \(error)"
            )
            saveErrorMessage = String(localized: "Das Budget konnte nicht gespeichert werden.")
        }
    }

}
