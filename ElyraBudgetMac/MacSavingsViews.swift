import SwiftData
import SwiftUI

struct MacSavingsView: View {
    @Environment(\.modelContext) private var context
    @Query(
        filter: #Predicate<SavingsGoal> { !$0.isArchived },
        // Bei gleicher Position bleibt die Reihenfolge stabil.
        sort: [SortDescriptor(\SavingsGoal.sortOrder), SortDescriptor(\SavingsGoal.createdAt)]
    )
    private var goals: [SavingsGoal]
    @State private var selection: UUID?
    @State private var editing: SavingsGoal?
    @State private var adding = false
    @State private var removing: SavingsGoal?
    @State private var deleteFailed = false

    var body: some View {
        List(goals, selection: $selection) { goal in
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: goal.iconName)
                        .foregroundStyle(Color(hexString: goal.iconColorHex))
                        .frame(width: 24)
                    Text(goal.name)
                    Spacer()
                    Group {
                        if let target = goal.targetAmount, target > 0 {
                            Text("\(money(goal.savedAmount)) von \(money(target))")
                        } else {
                            Text(money(goal.savedAmount))
                        }
                    }
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                }
                if goal.type == .goal {
                    ProgressView(value: goal.visualProgress)
                        .tint(Color(hexString: goal.iconColorHex))
                }
            }
            .padding(.vertical, 6)
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if let goal = goal(ids.first) {
                Button("Bearbeiten") { editing = goal }
                Button("Löschen", role: .destructive) { removing = goal }
            }
        } primaryAction: { ids in
            editing = goal(ids.first)
        }
        .onDeleteCommand { removing = goal(selection) }
        .navigationTitle("Sparziele")
        .toolbar {
            ToolbarItem {
                Button("Neues Sparziel", systemImage: "plus") { adding = true }
                    .keyboardShortcut("n")
            }
        }
        .sheet(isPresented: $adding) { MacSavingsEditor(goal: nil) }
        .sheet(item: $editing) { MacSavingsEditor(goal: $0) }
        .confirmationDialog(
            "Sparziel löschen?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { goal in
            Button("Löschen", role: .destructive) { delete(goal) }
        } message: { _ in
            Text("Buchungen bleiben erhalten.")
        }
        .alert("Speichern fehlgeschlagen", isPresented: $deleteFailed) {}
    }

    private func goal(_ id: UUID?) -> SavingsGoal? {
        goals.first { $0.id == id }
    }

    private func delete(_ goal: SavingsGoal) {
        do {
            try SwiftDataSavingsRepository(modelContext: context).delete(goal)
        } catch {
            deleteFailed = true
        }
    }
}

/// Blatt zum Anlegen und Bearbeiten eines Sparziels oder einer Rücklage.
struct MacSavingsEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Budget.sortOrder) private var budgets: [Budget]
    @Query(sort: \BudgetGroup.sortOrder) private var groups: [BudgetGroup]
    @Query private var goals: [SavingsGoal]

    /// `nil` = neues Sparziel.
    let goal: SavingsGoal?

    @State private var name = ""
    @State private var type: SavingsGoalType = .goal
    @State private var targetText = ""
    @State private var hasTargetDate = false
    @State private var targetDate = Date()
    @State private var contributionText = ""
    @State private var frequency: SavingsFrequency = .monthly
    @State private var schedule: SavingsSchedule = .fixedDay
    @State private var anchorDate = Date()
    @State private var automaticBooking = false
    @State private var budgetID: UUID?
    @State private var colorHex = ColorPreset.green.hex
    @State private var note = ""
    @State private var saveFailed = false

    private var target: Decimal? {
        guard let value = MacAmount.value(targetText), value > 0 else { return nil }
        return value
    }

    /// Leer = keine Rate (`0`). `nil` = keine gültige Eingabe.
    private var contribution: Decimal? {
        guard !contributionText.trimmingCharacters(in: .whitespaces).isEmpty else { return 0 }
        guard let value = MacAmount.value(contributionText), value >= 0 else { return nil }
        return value
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && contribution != nil
            && (type == .reserve || target != nil)
    }

    /// Ein vorhandenes Sparziel bleibt in seinem Bereich.
    private var selectableBudgets: [Budget] {
        budgets.filter { budget in
            budget.id == goal?.budget?.id
                || (!budget.isArchived && (goal?.group == nil || budget.group?.id == goal?.group?.id))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Picker("Art", selection: $type) {
                    ForEach(SavingsGoalType.allCases) { Text($0.creationTitle).tag($0) }
                }
                .pickerStyle(.segmented)

                TextField("Name", text: $name)
                if type == .goal {
                    TextField("Zielbetrag", text: $targetText)
                    Toggle("Zieldatum", isOn: $hasTargetDate)
                    if hasTargetDate {
                        DatePicker("Erreichen bis", selection: $targetDate, displayedComponents: .date)
                    }
                }

                TextField("Sparrate", text: $contributionText, prompt: Text("Ohne Rate"))
                Picker("Rhythmus", selection: $frequency) {
                    ForEach(SavingsFrequency.allCases) { Text($0.title).tag($0) }
                }
                if frequency.months != nil {
                    Picker("Zeitpunkt", selection: $schedule) {
                        ForEach(SavingsSchedule.allCases) { Text($0.title).tag($0) }
                    }
                }
                DatePicker("Start", selection: $anchorDate, displayedComponents: .date)
                Toggle("Automatisch buchen", isOn: $automaticBooking)

                Picker("Budget", selection: $budgetID) {
                    Text("Kein Budget").tag(UUID?.none)
                    ForEach(selectableBudgets) { Text($0.name).tag(Optional($0.id)) }
                }
                Picker("Farbe", selection: $colorHex) {
                    ForEach(ColorPreset.allCases) { Text($0.title).tag($0.hex) }
                    if !ColorPreset.allCases.contains(where: { $0.hex == colorHex }) {
                        Text("Eigene").tag(colorHex)
                    }
                }
                TextField("Notiz", text: $note, axis: .vertical)
                    .lineLimit(2...4)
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
        .frame(width: 460, height: 620)
        .onAppear(perform: load)
        .alert("Speichern fehlgeschlagen", isPresented: $saveFailed) {}
    }

    private func load() {
        guard let goal else { return }
        name = goal.name
        type = goal.type
        targetText = goal.targetAmount.map(MacAmount.text) ?? ""
        hasTargetDate = goal.targetDate != nil
        targetDate = goal.targetDate ?? .now
        contributionText = goal.contributionAmount == 0 ? "" : MacAmount.text(goal.contributionAmount)
        frequency = goal.frequency
        schedule = goal.schedule
        anchorDate = OccurrenceDay.start(of: goal.anchorDate, calendar: .autoupdatingCurrent)
        automaticBooking = goal.automaticBooking
        budgetID = goal.budget?.id
        colorHex = goal.iconColorHex
        note = goal.note
    }

    private func save() {
        guard let contribution else { return }
        let budget = budgets.first { $0.id == budgetID }
        let draft = SavingsGoalDraft(
            name: name,
            type: type,
            iconName: goal?.iconName ?? "banknote",
            iconColorHex: colorHex,
            targetAmount: target,
            targetDate: hasTargetDate ? targetDate : nil,
            contributionAmount: contribution,
            frequency: frequency,
            schedule: schedule,
            anchorDate: anchorDate,
            automaticBooking: automaticBooking,
            note: note,
            budget: budget,
            fixedCost: goal?.fixedCost,
            group: goal?.group ?? budget?.group ?? groups.first { !$0.isArchived }
        )
        let repository = SwiftDataSavingsRepository(modelContext: context)
        // Vor dem Speichern merken: die Abfrage enthält das neue Ziel sofort.
        let position = (goals.map(\.sortOrder).max() ?? -1) + 1
        let value: SavingsGoal
        do {
            value = try repository.save(draft, to: goal)
            if goal == nil {
                value.sortOrder = position
                try context.save()
            }
        } catch {
            context.rollback()
            saveFailed = true
            return
        }
        // Das Ziel ist gespeichert; eine gescheiterte Buchung holt der
        // nächste Start nach.
        if value.automaticBooking {
            do {
                try repository.processAutomaticBookings(
                    for: value, transactions: context.fetch(FetchDescriptor<Transaction>())
                )
            } catch {
                AppLogger.persistence.error("Automatische Sparbuchung fehlgeschlagen: \(error)")
            }
        }
        dismiss()
    }
}
