import SwiftData
import SwiftUI

/// Blatt zum Anlegen und Bearbeiten eines Budgets auf dem Mac.
struct MacBudgetEditor: View {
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

    private static let icons = [
        "cart.fill", "house.fill", "car.fill", "fork.knife", "gamecontroller.fill",
        "tshirt.fill", "heart.fill", "pawprint.fill", "airplane", "gift.fill"
    ]

    /// Leer = ohne Limit (`0`). `nil` = keine gültige Eingabe.
    private var limit: Decimal? {
        guard !limitText.trimmingCharacters(in: .whitespaces).isEmpty else { return 0 }
        let value = AmountParser.parse(limitText, typedDecimal: Locale.current.decimalSeparator?.first)
        guard let value, value >= 0 else { return nil }
        return value
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && limit != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Name", text: $name)
                TextField("Limit", text: $limitText, prompt: Text("Ohne Limit"))
                Picker("Symbol", selection: $icon) {
                    // Ein auf iOS gewähltes Symbol bleibt wählbar.
                    ForEach(Self.icons.contains(icon) ? Self.icons : [icon] + Self.icons, id: \.self) {
                        Image(systemName: $0).tag($0)
                    }
                }
                Picker("Farbe", selection: $colorHex) {
                    ForEach(ColorPreset.allCases) { Text($0.title).tag($0.hex) }
                    if !ColorPreset.allCases.contains(where: { $0.hex == colorHex }) {
                        Text("Eigene").tag(colorHex)
                    }
                }
                Toggle("Fixkosten anrechnen", isOn: $includesFixedCosts)
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Sichern", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
            .padding()
        }
        .frame(width: 440)
        .onAppear(perform: load)
        .alert("Speichern fehlgeschlagen", isPresented: $saveFailed) {}
    }

    private func load() {
        guard let budget else { return }
        name = budget.name
        limitText = budget.limit == 0 ? "" : budget.limit.formatted(.number.grouping(.never).precision(.fractionLength(2)))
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
            group: budget?.group ?? groups.first { !$0.isArchived }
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
