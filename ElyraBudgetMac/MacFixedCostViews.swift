import SwiftData
import SwiftUI

struct MacFixedCostsView: View {
    @Environment(\.modelContext) private var context
    @Query private var fixedCosts: [FixedCost]
    @State private var selection: UUID?
    @State private var editing: FixedCost?
    @State private var adding = false
    @State private var removing: FixedCost?
    @State private var deleteFailed = false

    var body: some View {
        List(FixedCost.inDisplayOrder(fixedCosts), selection: $selection) { cost in
            HStack {
                VStack(alignment: .leading) {
                    Text(cost.title)
                    Text(subtitle(cost))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(money(cost.amount))
                    .monospacedDigit()
            }
            .padding(.vertical, 4)
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if let cost = cost(ids.first) {
                Button("Bearbeiten") { editing = cost }
                Button("Löschen", role: .destructive) { removing = cost }
            }
        } primaryAction: { ids in
            editing = cost(ids.first)
        }
        .onDeleteCommand { removing = cost(selection) }
        .navigationTitle("Fixkosten")
        .toolbar {
            ToolbarItem {
                Button("Neue Fixkosten", systemImage: "plus") { adding = true }
                    .keyboardShortcut("n")
            }
        }
        .sheet(isPresented: $adding) { MacFixedCostEditor(fixedCost: nil) }
        .sheet(item: $editing) { MacFixedCostEditor(fixedCost: $0) }
        .confirmationDialog(
            "Fixkosten löschen?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { cost in
            Button("Löschen", role: .destructive) { delete(cost) }
        } message: { _ in
            Text("Buchungen bleiben erhalten.")
        }
        .alert("Speichern fehlgeschlagen", isPresented: $deleteFailed) {}
    }

    private func subtitle(_ cost: FixedCost) -> String {
        if cost.isCurrentlyPaused() { return String(localized: "Pausiert") }
        guard let next = cost.nextDueDate() else { return cost.frequency.title }
        return "\(cost.frequency.title) · \(next.formatted(date: .abbreviated, time: .omitted))"
    }

    private func cost(_ id: UUID?) -> FixedCost? {
        fixedCosts.first { $0.id == id }
    }

    private func delete(_ cost: FixedCost) {
        do {
            try SwiftDataFixedCostRepository(modelContext: context).delete(cost)
        } catch {
            deleteFailed = true
        }
    }
}

/// Blatt zum Anlegen und Bearbeiten von Fixkosten. Ratenzahlungen lassen sich
/// bearbeiten, aber noch nicht neu anlegen.
struct MacFixedCostEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Budget.sortOrder) private var budgets: [Budget]
    @Query(sort: \BudgetGroup.sortOrder) private var groups: [BudgetGroup]

    /// `nil` = neue Fixkosten.
    let fixedCost: FixedCost?

    @State private var title = ""
    @State private var amountText = ""
    @State private var frequency: FixedCostFrequency = .monthly
    @State private var schedule: FixedCostSchedule = .fixedDay
    @State private var anchorDate = Date()
    @State private var automaticBooking = true
    @State private var isPaused = false
    @State private var pauseUntil = Date()
    @State private var budgetID: UUID?
    @State private var note = ""
    @State private var saveFailed = false

    private var amount: Decimal? {
        guard let value = MacAmount.value(amountText), value > 0 else { return nil }
        return value
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty && amount != nil
    }

    /// Vorhandene Fixkosten bleiben in ihrem Bereich.
    private var selectableBudgets: [Budget] {
        budgets.filter { budget in
            budget.id == fixedCost?.budget?.id
                || (!budget.isArchived && (fixedCost?.group == nil || budget.group?.id == fixedCost?.group?.id))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Titel", text: $title)
                TextField("Betrag", text: $amountText)
                Picker("Rhythmus", selection: $frequency) {
                    ForEach(FixedCostFrequency.allCases) { Text($0.title).tag($0) }
                }
                if frequency.months != nil {
                    Picker("Zeitpunkt", selection: $schedule) {
                        ForEach(FixedCostSchedule.allCases) { Text($0.title).tag($0) }
                    }
                }
                DatePicker("Start", selection: $anchorDate, displayedComponents: .date)
                Toggle("Automatisch buchen", isOn: $automaticBooking)
                Toggle("Fixkosten pausieren", isOn: $isPaused)
                if isPaused {
                    DatePicker("Pausiert bis", selection: $pauseUntil, displayedComponents: .date)
                }
                Picker("Budget", selection: $budgetID) {
                    Text("Kein Budget").tag(UUID?.none)
                    ForEach(selectableBudgets) { Text($0.name).tag(Optional($0.id)) }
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
        .frame(width: 460, height: 540)
        .onAppear(perform: load)
        .alert("Speichern fehlgeschlagen", isPresented: $saveFailed) {}
    }

    private func load() {
        guard let fixedCost else { return }
        title = fixedCost.title
        amountText = MacAmount.text(fixedCost.amount)
        frequency = fixedCost.frequency
        schedule = fixedCost.schedule
        anchorDate = OccurrenceDay.start(of: fixedCost.anchorDate, calendar: .autoupdatingCurrent)
        automaticBooking = fixedCost.automaticBooking
        isPaused = fixedCost.isPaused
        pauseUntil = fixedCost.pauseUntil.map { OccurrenceDay.start(of: $0, calendar: .autoupdatingCurrent) } ?? .now
        budgetID = fixedCost.budget?.id
        note = fixedCost.note
    }

    private func save() {
        guard let amount else { return }
        let budget = budgets.first { $0.id == budgetID }
        let draft = FixedCostDraft(
            title: title,
            amount: amount,
            frequency: frequency,
            schedule: schedule,
            anchorDate: anchorDate,
            automaticBooking: automaticBooking,
            // Erinnerungen gibt es auf dem Mac noch nicht; der Wert bleibt.
            reminderEnabled: fixedCost?.reminderEnabled ?? true,
            isPaused: isPaused,
            pauseUntil: pauseUntil,
            note: note,
            budget: budget,
            group: fixedCost?.group ?? budget?.group ?? groups.first { !$0.isArchived }
        )
        let repository = SwiftDataFixedCostRepository(modelContext: context)
        let value: FixedCost
        do {
            value = try repository.save(draft, to: fixedCost)
        } catch {
            context.rollback()
            saveFailed = true
            return
        }
        // Gespeichert ist gespeichert; eine gescheiterte Buchung holt der
        // nächste Start nach.
        if value.automaticBooking {
            do {
                try repository.processAutomaticBookings(
                    for: value,
                    savingsGoals: context.fetch(FetchDescriptor<SavingsGoal>()),
                    transactions: context.fetch(FetchDescriptor<Transaction>())
                )
            } catch {
                AppLogger.persistence.error("Automatische Fixkostenbuchung fehlgeschlagen: \(error)")
            }
        }
        dismiss()
    }
}
