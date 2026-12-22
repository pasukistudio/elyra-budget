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
            canSave: canSave, save: save
        ) {
            TextField("Name", text: $name)
            TextField("Limit", text: $limitText, prompt: Text("Ohne Limit"))
            MacIconPicker(selection: $icon, colorHex: colorHex)
            MacColorPicker(selection: $colorHex)
            Toggle("Fixkosten anrechnen", isOn: $includesFixedCosts)
        }
        .onAppear(perform: load)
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
        let before = budgets.filter { !$0.isArchived }
        let knownIDs = Set(budgets.map(\.id))
        do {
            try repository.save(draft, to: budget)
            if budget == nil {
                // Neue Budgets ans Ende der Liste.
                let added = try context.fetch(FetchDescriptor<Budget>()).filter { !knownIDs.contains($0.id) }
                try repository.reorder(before + added)
            }
            dismiss()
        } catch {
            saveFailed = true
        }
    }
}
