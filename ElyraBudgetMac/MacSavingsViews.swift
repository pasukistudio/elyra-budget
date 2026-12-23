import Charts
import SwiftData
import SwiftUI

struct MacSavingsView: View {
    @Environment(MacModel.self) private var model
    @Environment(\.modelContext) private var context
    @Environment(\.areaCurrency) private var currency
    // Bei gleicher Position bleibt die Reihenfolge stabil.
    @Query(sort: [SortDescriptor(\SavingsGoal.sortOrder), SortDescriptor(\SavingsGoal.createdAt)], animation: .snappy)
    private var allGoals: [SavingsGoal]
    @State private var removing: SavingsGoal?
    @State private var showArchived = false
    @State private var failed = false

    let area: BudgetGroup?

    private var goals: [SavingsGoal] { allGoals.filter { !$0.isArchived && inArea($0.group, area) } }
    private var archived: [SavingsGoal] { allGoals.filter { $0.isArchived && inArea($0.group, area) } }
    private var selected: SavingsGoal? { goals.first { $0.id == model.savingsSelection } }

    private func selectFirst() {
        if selected == nil { model.savingsSelection = goals.first?.id }
    }

    var body: some View {
        list
            .modifier(MacInspector {
                if let selected {
                    detail(selected)
                        .id(selected.id)
                        .transition(.opacity)
                } else {
                    ContentUnavailableView("Kein Sparziel ausgewählt", systemImage: "banknote")
                }
            })
            .onAppear(perform: selectFirst)
            .onChange(of: goals.map(\.id)) { selectFirst() }
        .toolbar {
            if !archived.isEmpty {
                ToolbarItem {
                    Button("Archiv", systemImage: "archivebox") { showArchived.toggle() }
                        .help("Archiv")
                        .popover(isPresented: $showArchived, arrowEdge: .bottom) { archiveList }
                }
            }
        }
        .confirmationDialog(
            removing.map { String(localized: "„\($0.name)“ löschen?") } ?? "",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { goal in
            Button("Löschen", role: .destructive) { perform { try $0.delete(goal) } }
        } message: { _ in
            Text("Das Sparziel und seine Einzahlungen werden endgültig gelöscht. Die Buchungen bleiben erhalten.")
        }
        .alert("Speichern fehlgeschlagen", isPresented: $failed) {}
    }

    private var list: some View {
        @Bindable var model = model
        return List(selection: $model.savingsSelection) {
            if !goals.isEmpty {
                Section {
                    ForEach(goals) { goal in
                        row(goal).tag(goal.id)
                    }
                    .onMove { source, destination in
                        var moved = goals
                        moved.move(fromOffsets: source, toOffset: destination)
                        perform { try $0.reorder(moved) }
                    }
                } header: {
                    HStack {
                        Text("Gespart")
                        Spacer()
                        Text(money(SavingsFigures.saved(goals), currency)).monospacedDigit()
                    }
                }
            }
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if let goal = goals.first(where: { $0.id == ids.first }) {
                Button("Einzahlen …") { model.sheet = .contribution(goal, deposit: true) }
                Button("Auszahlen …") { model.sheet = .contribution(goal, deposit: false) }
                Divider()
                Button("Bearbeiten …") { model.sheet = .savings(goal) }
                Button("Archivieren") { perform { try $0.setArchived(true, for: goal) } }
                Button("Löschen …", role: .destructive) { removing = goal }
            }
        } primaryAction: { ids in
            if let goal = goals.first(where: { $0.id == ids.first }) { model.sheet = .savings(goal) }
        }
        .onDeleteCommand { removing = selected }
        .overlay {
            if goals.isEmpty {
                ContentUnavailableView(
                    "Noch keine Sparziele", systemImage: "banknote",
                    description: Text("Lege ein Ziel an oder eine Rücklage ohne Zielbetrag.")
                )
            }
        }
    }

    private func row(_ goal: SavingsGoal) -> some View {
        HStack(spacing: 10) {
            MacIcon(symbol: goal.iconName, hex: goal.iconColorHex)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(goal.name)
                    Spacer()
                    Text(amountText(goal)).foregroundStyle(.secondary).monospacedDigit()
                }
                if goal.type == .goal {
                    MacBar(value: goal.visualProgress, color: Color(hexString: goal.iconColorHex))
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func amountText(_ goal: SavingsGoal) -> String {
        guard let target = goal.targetAmount, target > 0 else { return money(goal.savedAmount, currency) }
        return String(localized: "\(money(goal.savedAmount, currency)) von \(money(target, currency))")
    }

    private func detail(_ goal: SavingsGoal) -> some View {
        let contributions = (goal.contributions ?? []).sorted { $0.date > $1.date }
        let history = SavingsFigures.history(of: goal, months: 6)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    MacIcon(symbol: goal.iconName, hex: goal.iconColorHex, size: 34)
                    Text(goal.name).font(.title2.bold())
                    Spacer()
                    Button("Bearbeiten …") { model.sheet = .savings(goal) }
                }
                VStack(alignment: .leading, spacing: 2) {
                    MacRollingAmount(value: goal.savedAmount, currency: currency)
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    if let remaining = goal.remainingAmount {
                        Text(goal.isCompleted
                             ? String(localized: "Ziel erreicht")
                             : String(localized: "Noch \(money(remaining, currency)) bis zum Ziel"))
                            .foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Button("Einzahlen …") { model.sheet = .contribution(goal, deposit: true) }
                        .buttonStyle(.borderedProminent)
                    Button("Auszahlen …") { model.sheet = .contribution(goal, deposit: false) }
                        .disabled(goal.savedAmount <= 0)
                }
                if !history.isEmpty {
                    Chart(history) { point in
                        let total = NSDecimalNumber(decimal: point.total).doubleValue
                        AreaMark(x: .value("Monat", point.month, unit: .month), y: .value("Gespart", total))
                            .foregroundStyle(Color(hexString: goal.iconColorHex).opacity(0.18))
                        LineMark(x: .value("Monat", point.month, unit: .month), y: .value("Gespart", total))
                            .foregroundStyle(Color(hexString: goal.iconColorHex))
                    }
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .month)) { _ in
                            AxisValueLabel(format: .dateTime.month(.abbreviated))
                        }
                    }
                    .frame(height: 130)
                    .macMotion(goal.savedAmount)
                }
                Text("Verlauf").font(.headline)
                if contributions.isEmpty {
                    Text("Noch keine Einzahlungen").foregroundStyle(.secondary)
                }
                ForEach(contributions) { contribution in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(contribution.localDate().formatted(date: .abbreviated, time: .omitted))
                            if !contribution.note.isEmpty {
                                Text(contribution.note).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text(money(contribution.amount, currency))
                            .monospacedDigit()
                            .foregroundStyle(contribution.amount < 0 ? DesignColor.warn : Color.primary)
                    }
                }
            }
            .padding(20)
        }
    }

    private var archiveList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Archiv").font(.headline)
            ForEach(archived) { goal in
                HStack {
                    MacIcon(symbol: goal.iconName, hex: goal.iconColorHex, size: 22)
                    Text(goal.name)
                    Spacer()
                    Button("Fortsetzen") { perform { try $0.setArchived(false, for: goal) } }
                    Button("Löschen", systemImage: "trash", role: .destructive) {
                        showArchived = false
                        removing = goal
                    }
                    .labelStyle(.iconOnly)
                }
            }
        }
        .padding(16)
        .frame(width: 340)
    }

    private func perform(_ action: (SwiftDataSavingsRepository) throws -> Void) {
        do {
            try action(SwiftDataSavingsRepository(modelContext: context))
        } catch {
            failed = true
        }
    }
}

struct MacContributionEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Budget.sortOrder) private var budgets: [Budget]
    @Query(sort: \BudgetGroup.sortOrder) private var groups: [BudgetGroup]

    let goal: SavingsGoal
    let isDeposit: Bool

    @State private var amountText = ""
    @State private var date = Date()
    @State private var note = ""
    @State private var budgetID: UUID?
    @State private var message: String?

    private var amount: Decimal? {
        guard let value = MacAmount.value(amountText), value > 0 else { return nil }
        return value
    }

    private var group: BudgetGroup? { goal.group ?? groups.first { !$0.isArchived } }

    var body: some View {
        MacSheetFrame(
            title: isDeposit ? "Einzahlen" : "Auszahlen",
            confirm: isDeposit ? "Einzahlen" : "Auszahlen",
            canSave: amount != nil,
            hint: amount == nil ? String(localized: "Zum Speichern fehlt noch: Betrag") : nil,
            save: save
        ) {
            LabeledContent("Sparziel", value: goal.name)
            MacAmountField(title: "Betrag", text: $amountText)
            DatePicker("Datum", selection: $date, displayedComponents: .date)
            Picker(isDeposit ? "Vom Budget abziehen" : "Dem Budget gutschreiben", selection: $budgetID) {
                Text("Kein Budget").tag(UUID?.none)
                ForEach(budgets.filter { !$0.isArchived && inArea($0.group, group) }) {
                    Text($0.name).tag(Optional($0.id))
                }
            }
            TextField("Notiz", text: $note, axis: .vertical).lineLimit(2...4)
        }
        .onAppear { budgetID = goal.budget?.ifActive?.id }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {}
    }

    private func save() {
        guard let amount else { return }
        guard isDeposit || goal.savedAmount - amount >= 0 else {
            message = String(localized: "Die Auszahlung darf den aktuellen Sparstand nicht überschreiten.")
            return
        }
        let draft = SavingsContributionDraft(
            amount: amount, isDeposit: isDeposit, date: date, note: note,
            budget: budgets.first { $0.id == budgetID }, group: group
        )
        do {
            try SwiftDataSavingsRepository(modelContext: context).add(draft, to: goal)
            dismiss()
        } catch {
            context.rollback()
            message = String(localized: "Speichern fehlgeschlagen")
        }
    }
}

/// Blatt zum Anlegen und Bearbeiten eines Sparziels oder einer Rücklage.
struct MacSavingsEditor: View {
    @Environment(MacModel.self) private var model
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
    @State private var icon = "banknote"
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
            // Ohne Rate würde nie etwas gebucht.
            && (!automaticBooking || (contribution ?? 0) > 0)
    }

    private var hint: String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return String(localized: "Zum Speichern fehlt noch: Name") }
        if type == .goal, target == nil { return String(localized: "Zum Speichern fehlt noch: Zielbetrag") }
        if contribution == nil { return String(localized: "Bitte gib einen gültigen Betrag ein.") }
        if automaticBooking, contribution == 0 { return String(localized: "Zum Speichern fehlt noch: Sparrate") }
        return nil
    }

    /// Ein vorhandenes Sparziel bleibt in seinem Bereich.
    private var group: BudgetGroup? { goal?.group ?? model.area(in: groups) }

    private var selectableBudgets: [Budget] {
        budgets.filter { $0.id == goal?.budget?.id || (!$0.isArchived && inArea($0.group, group)) }
    }

    var body: some View {
        MacSheetFrame(
            title: goal == nil ? "Neues Sparziel" : "Sparziel bearbeiten",
            height: 640, canSave: canSave, hint: hint, save: save
        ) {
            Section {
                Picker("Art", selection: $type) {
                    ForEach(SavingsGoalType.allCases) { Text($0.creationTitle).tag($0) }
                }
                .pickerStyle(.segmented)

                TextField("Name", text: $name, prompt: Text("Erforderlich"))
                if type == .goal {
                    MacAmountField(title: "Zielbetrag", text: $targetText)
                    Toggle("Zieldatum", isOn: $hasTargetDate)
                    if hasTargetDate {
                        DatePicker("Erreichen bis", selection: $targetDate, displayedComponents: .date)
                    }
                }
            }
            Section("Sparrate") {
                MacAmountField(title: "Sparrate", text: $contributionText, prompt: "Ohne Rate")
                Toggle("Automatisch buchen", isOn: $automaticBooking)
                if automaticBooking {
                    Picker("Rhythmus", selection: $frequency) {
                        ForEach(SavingsFrequency.allCases) { Text($0.title).tag($0) }
                    }
                    if frequency.months != nil {
                        Picker("Zeitpunkt", selection: $schedule) {
                            ForEach(SavingsSchedule.allCases) { Text($0.title).tag($0) }
                        }
                    }
                    DatePicker("Start", selection: $anchorDate, displayedComponents: .date)
                }
            }
            Section {
                Picker("Budget", selection: $budgetID) {
                    Text("Kein Budget").tag(UUID?.none)
                    ForEach(selectableBudgets) { Text($0.name).tag(Optional($0.id)) }
                }
                MacIconPicker(selection: $icon, colorHex: colorHex)
                MacColorPicker(selection: $colorHex)
                TextField("Notiz", text: $note, axis: .vertical).lineLimit(2...4)
            }
        }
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
        icon = goal.iconName
        colorHex = goal.iconColorHex
        note = goal.note
    }

    private func save() {
        guard let contribution else { return }
        let draft = SavingsGoalDraft(
            name: name,
            type: type,
            iconName: icon,
            iconColorHex: colorHex,
            targetAmount: target,
            targetDate: hasTargetDate ? targetDate : nil,
            contributionAmount: contribution,
            frequency: frequency,
            schedule: schedule,
            anchorDate: anchorDate,
            automaticBooking: automaticBooking,
            note: note,
            budget: budgets.first { $0.id == budgetID },
            fixedCost: goal?.fixedCost,
            group: group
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
