import SwiftData
import SwiftUI

/// Blatt für einen Bereich mit Währung, Monatsbudget und Ampelgrenzen.
struct MacAreaEditor: View {
    @Environment(MacModel.self) private var model
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \BudgetGroup.sortOrder) private var groups: [BudgetGroup]

    /// `nil` = neuer Bereich.
    let area: BudgetGroup?

    @State private var name = ""
    @State private var icon = "person.2.fill"
    @State private var colorHex = ColorPreset.blue.hex
    @State private var currency = AppCurrency.regionDefault().rawValue
    @State private var standardText = ""
    @State private var monthText = ""
    @State private var green = 70
    @State private var orange = 100
    @State private var roundUp = false
    @State private var message: String?
    @State private var confirmsDelete = false
    @State private var confirmsLeave = false
    /// Was mit dem Bereich im Konto geschehen darf.
    @State private var status = AccountAreaStatus.checking
    @State private var isRemoving = false
    /// Der Monat beim Öffnen: ein Monatswechsel im Fenster ändert nicht,
    /// wohin gespeichert wird.
    @State private var month = Date()

    /// Leer = `nil`. Ungültig = `-1`.
    private func amount(_ text: String) -> Decimal? {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        guard let value = MacAmount.value(text), value >= 0 else { return -1 }
        return value
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && amount(standardText) != -1 && amount(monthText) != -1
            && !BudgetGroup.isNameTaken(name, for: area, among: groups)
    }

    private var keepsName: Bool { BudgetGroup.keepsName(area, among: groups) }
    private var isPermanent: Bool {
        area.map { BudgetGroup.isPermanent($0, among: groups) } ?? true
    }

    var body: some View {
        MacSheetFrame(
            title: area == nil ? "Neuer Bereich" : "Bereich bearbeiten",
            height: 620, canSave: canSave,
            hint: name.trimmingCharacters(in: .whitespaces).isEmpty
                ? String(localized: "Zum Speichern fehlt noch: Name")
                : (BudgetGroup.isNameTaken(name, for: area, among: groups)
                    ? String(localized: "Diesen Namen gibt es schon.") : nil),
            save: save
        ) {
            Section {
                TextField("Name", text: $name, prompt: Text("Erforderlich"))
                    .disabled(keepsName)
                MacIconPicker(selection: $icon, colorHex: colorHex)
                MacColorPicker(selection: $colorHex)
                Picker("Währung", selection: $currency) {
                    ForEach(AppCurrency.allCases) { Text($0.title).tag($0.rawValue) }
                    // Eine hier unbekannte Währung bleibt erhalten.
                    if AppCurrency(rawValue: currency) == nil {
                        Text(currency).tag(currency)
                    }
                }
                .disabled(area?.hasCurrencyContent == true)
            } footer: {
                if area?.hasCurrencyContent == true {
                    Text("Die Währung lässt sich nicht mehr ändern, weil der Bereich schon Inhalte hat.")
                }
            }
            Section("Monatsbudget") {
                MacAmountField(title: "Jeden Monat", text: $standardText, prompt: "Summe der Budgets")
                MacAmountField(
                    title: "Nur im \(month.formatted(.dateTime.month(.wide)))",
                    text: $monthText, prompt: "Wie jeden Monat"
                )
            }
            Section("Budgetstatus") {
                Stepper("Grün bis \(green) %", value: $green, in: min(1, green)...max(green, orange - 1))
                Stepper("Orange bis \(orange) %", value: $orange, in: min(orange, green + 1)...max(orange, 1_000))
                Toggle("Ausgaben aufrunden und sparen", isOn: $roundUp)
            }
            if let area, !isPermanent {
                Section {
                    Button("Bereich archivieren") {
                        perform { try $0.archive(area) }
                    }
                    removalRow(area)
                }
            }
        }
        .onAppear(perform: load)
        .task { await checkAccount() }
        .interactiveDismissDisabled(isRemoving)
        .confirmationDialog("\(removalText?.button ?? "")?", isPresented: $confirmsDelete) {
            Button(removalText?.confirm ?? "", role: .destructive) {
                if let area { delete(area) }
            }
        } message: {
            Text(removalText?.message ?? "")
        }
        .confirmationDialog("Bereich verlassen?", isPresented: $confirmsLeave) {
            Button("Verlassen", role: .destructive) {
                if let area { leave(area) }
            }
        } message: {
            Text("„\(area?.name ?? "")“ verschwindet von diesem Mac. Die anderen behalten alles.")
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {}
    }

    private func load() {
        month = model.month
        guard let area else { return }
        name = area.name
        icon = area.iconName
        colorHex = area.iconColorHex
        currency = area.currencyRawValue
        standardText = area.standardMonthlyBudget == 0 ? "" : MacAmount.text(area.standardMonthlyBudget)
        monthText = area.monthlyAllocation(for: month).map { MacAmount.text($0.amount) } ?? ""
        green = area.greenBudgetThreshold
        orange = area.orangeBudgetThreshold
        roundUp = area.roundUpTransactionsEnabled
    }

    private func save() {
        let draft = BudgetGroupDraft(
            name: name.trimmingCharacters(in: .whitespaces),
            iconName: icon,
            iconColorHex: colorHex,
            standardMonthlyBudget: amount(standardText) ?? 0,
            greenBudgetThreshold: green,
            orangeBudgetThreshold: orange,
            monthStart: month,
            monthlyOverride: amount(monthText),
            roundUpTransactionsEnabled: roundUp,
            currencyRawValue: currency
        )
        let position = (groups.map(\.sortOrder).max() ?? -1) + 1
        perform { repository in
            let goals = try context.fetch(FetchDescriptor<SavingsGoal>())
            let saved = try repository.save(draft, to: area, roundUp: .init(savingsGoals: goals))
            if area == nil {
                saved.sortOrder = position
                try context.save()
                model.areaID = saved.id
            }
        }
    }

    private var removalText: AccountRemovalText? {
        area.flatMap { AccountRemovalText(status: status, name: $0.name, contents: $0.contentsSummary) }
    }

    @ViewBuilder
    private func removalRow(_ area: BudgetGroup) -> some View {
        if status == .checking {
            LabeledContent("Konto wird geprüft") { ProgressView().controlSize(.small) }
        } else if status == .member {
            Button("Bereich verlassen", role: .destructive) { confirmsLeave = true }
                .disabled(isRemoving)
        } else if let removalText {
            Button(removalText.button, role: .destructive) { confirmsDelete = true }
                .disabled(isRemoving)
        }
    }

    private func checkAccount() async {
        guard let area, !isPermanent else { return }
        // Der Demo-Stand fragt kein Konto.
        status = MacModel.isDemo ? .signedOut : await AreaOwnership.status(of: area.id)
    }

    /// Wer den Bereich verwaltet, löscht ihn auch im Konto. Sonst geht nur
    /// die Kopie auf diesem Mac.
    private func delete(_ area: BudgetGroup) {
        guard case .owner = status else {
            perform { try $0.delete(area) }
            return
        }
        remove(area) { try await AreaOwnership.deleteInAccount(area, context: context) }
    }

    private func leave(_ area: BudgetGroup) {
        remove(area) {
            guard let me = try await AreaMembers.list(of: area.id).first(where: \.isMe) else {
                throw AreaMemberError.notRemoved
            }
            // Erst Ungesendetes schicken, danach gibt es keinen Zugriff mehr.
            try await AreaMembers.leave(
                me.id, area: area.id,
                sync: { await SyncCoordinator.shared.syncAndWait(context, sending: area.id) },
                remove: { try await AreaMembers.remove($0, from: $1) }
            )
        }
    }

    /// Erst das Konto; nur wenn das klappt, verschwindet die Kopie hier.
    private func remove(_ area: BudgetGroup, inAccount: @escaping () async throws -> Void) {
        isRemoving = true
        Task {
            defer { isRemoving = false }
            do {
                try await inAccount()
                let store = SyncStateStore(user: try await BackendClient.shared.auth.session.user.id)
                // Das Blatt schließt zuerst, dann geht die Kopie.
                dismiss()
                try await SyncCoordinator.shared.exclusively {
                    try AreaMembers.forget(area, context: context, loadState: store.load, saveState: store.save)
                }
            } catch {
                message = ServerMessage.german(error)
            }
        }
    }

    private func perform(_ action: (SwiftDataBudgetGroupRepository) throws -> Void) {
        do {
            try action(SwiftDataBudgetGroupRepository(modelContext: context))
            dismiss()
        } catch {
            context.rollback()
            message = String(localized: "Speichern fehlgeschlagen")
        }
    }
}
