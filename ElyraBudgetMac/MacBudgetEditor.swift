import SwiftData
import SwiftUI

/// Blatt zum Anlegen und Bearbeiten eines Budgets auf dem Mac.
struct MacBudgetEditor: View {
    @Environment(MacModel.self) private var model
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Budget.sortOrder) private var budgets: [Budget]
    @Query(sort: \BudgetGroup.sortOrder) private var groups: [BudgetGroup]

    /// `nil` = neues Budget.
    let budget: Budget?

    @State private var name = ""
    @State private var limitText = ""
    @State private var icon = "cart.fill"
    @State private var colorHex = ColorPreset.orange.hex
    @State private var includesFixedCosts = true
    @State private var saveFailed = false
    @State private var ended: Budget?

    /// Leer = ohne Limit (`0`). `nil` = keine gültige Eingabe.
    private var limit: Decimal? {
        guard !limitText.trimmingCharacters(in: .whitespaces).isEmpty else { return 0 }
        guard let value = MacAmount.value(limitText), value >= 0 else { return nil }
        return value
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && limit != nil
    }

    var body: some View {
        MacSheetFrame(
            title: budget == nil ? "Neues Budget" : "Budget bearbeiten",
            canSave: canSave,
            hint: limit == nil ? String(localized: "Bitte gib einen gültigen Betrag ein.") : nil,
            save: checkEnded
        ) {
            TextField("Name", text: $name, prompt: Text("Erforderlich"))
            MacAmountField(title: "Limit", text: $limitText, prompt: "Ohne Limit")
            MacIconPicker(selection: $icon, colorHex: colorHex)
            MacColorPicker(selection: $colorHex)
            Toggle("Fixkosten anrechnen", isOn: $includesFixedCosts)
        }
        .onAppear(perform: load)
        .confirmationDialog(
            "Beendetes Budget wiederherstellen?",
            isPresented: Binding(get: { ended != nil }, set: { if !$0 { ended = nil } }),
            presenting: ended
        ) { value in
            Button("Wiederherstellen") { restore(value) }
            Button("Neu anlegen") { save() }
        } message: { value in
            Text("Es gibt ein beendetes Budget mit dem Namen „\(value.name)“.")
        }
        .alert("Speichern fehlgeschlagen", isPresented: $saveFailed) {}
    }

    private func load() {
        guard let budget else { return }
        name = budget.name
        limitText = budget.limit == 0 ? "" : MacAmount.text(budget.limit)
        icon = budget.iconName
        colorHex = budget.iconColorHex
        includesFixedCosts = budget.includesFixedCosts
    }

    private var position: Int { (budgets.map(\.sortOrder).max() ?? -1) + 1 }

    /// Wie auf iOS: ein beendetes Budget gleichen Namens zuerst anbieten.
    private func checkEnded() {
        let repository = SwiftDataBudgetRepository(modelContext: context)
        if budget == nil, let value = try? repository.archivedBudget(named: name, in: model.area(in: groups)) {
            ended = value
        } else {
            save()
        }
    }

    private func restore(_ value: Budget) {
        do {
            try SwiftDataBudgetRepository(modelContext: context).restore(value, sortOrder: position)
            model.budgetSelection = value.id
            dismiss()
        } catch {
            saveFailed = true
        }
    }

    private func save() {
        guard let limit else { return }
        let draft = BudgetDraft(
            name: name.trimmingCharacters(in: .whitespaces),
            iconName: icon,
            iconColorHex: colorHex,
            limit: limit,
            includesFixedCosts: includesFixedCosts,
            group: budget?.group ?? model.area(in: groups)
        )
        let repository = SwiftDataBudgetRepository(modelContext: context)
        // Vor dem Speichern merken: die Abfrage enthält das neue Budget sofort.
        let end = position
        let knownIDs = Set(budgets.map(\.id))
        do {
            try repository.save(draft, to: budget)
            if budget == nil {
                // Neue Budgets ans Ende der Liste.
                for added in try context.fetch(FetchDescriptor<Budget>()) where !knownIDs.contains(added.id) {
                    added.sortOrder = end
                    model.budgetSelection = added.id
                }
                try context.save()
            }
            dismiss()
        } catch {
            saveFailed = true
        }
    }
}
