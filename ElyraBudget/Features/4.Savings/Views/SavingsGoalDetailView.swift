import Charts
import SwiftData
import SwiftUI

struct SavingsGoalDetailView: View {
    let goal: SavingsGoal
    let currencyCode: String
    let budgets: [Budget]
    let group: BudgetGroup?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(ProAccessManager.self) private var proAccess
    @ScaledMetric(relativeTo: .title) private var ringSize = 200.0

    @State private var contributionRequest: SavingsContributionRequest?
    @State private var editorRequest: SavingsEditorRequest?
    @State private var confirmsArchive = false
    @State private var confirmsDelete = false
    /// Set before the goal is deleted: the page is still on screen while it
    /// leaves, and a deleted model must not be read any more.
    @State private var isRemoved = false
    @State private var saveErrorMessage: String?

    private var contributions: [SavingsContribution] {
        (goal.contributions ?? []).sorted { $0.date > $1.date }
    }

    private var target: Decimal? {
        goal.targetAmount.flatMap { $0 > 0 ? $0 : nil }
    }

    var body: some View {
        ScrollView {
            if !isRemoved {
                VStack(spacing: 14) {
                    balanceCard
                    actionButtons
                    forecastCard
                    historyCard
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
                .designContentWidth()
            }
        }
        .background(DesignColor.page.ignoresSafeArea())
        .navigationTitle(isRemoved ? "" : goal.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { actionsMenu }
        }
        .sheet(item: $contributionRequest) { request in
            SavingsContributionEditorView(goal: request.goal, budgets: budgets, kind: request.kind)
        }
        .sheet(item: $editorRequest) { request in
            if request.type == .goal {
                SavingsGoalEditorView(goal: request.goal, budgets: budgets, type: .goal, group: request.group)
            } else {
                FreeReserveEditorView(reserve: request.goal, budgets: budgets, group: request.group)
            }
        }
        .alert("Ins Archiv verschieben?", isPresented: $confirmsArchive) {
            Button("Archivieren") { archive() }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            if !isRemoved {
                Text("„\(goal.name)“ bleibt erhalten und kann später im Archiv wiederhergestellt werden.")
            }
        }
        .alert(
            !isRemoved && goal.type == .reserve ? "Rücklage löschen?" : "Sparziel löschen?",
            isPresented: $confirmsDelete
        ) {
            Button("Löschen", role: .destructive) { delete() }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            if !isRemoved {
                Text(
                    goal.type == .reserve
                        ? "„\(goal.name)“ und ihre Einzahlungen werden dauerhaft gelöscht."
                        : "„\(goal.name)“ und seine Einzahlungen werden dauerhaft gelöscht."
                )
            }
        }
        .saveErrorAlert(message: $saveErrorMessage)
    }

    // MARK: - Balance

    private var balanceCard: some View {
        let saved = goal.savedAmount
        let side = min(ringSize, 260)
        return DesignCard {
            VStack(spacing: 14) {
                ProgressRing(
                    progress: target.map { saved.progress(of: $0) } ?? 1,
                    color: DesignColor.saving,
                    lineWidth: 16
                ) {
                    VStack(spacing: 2) {
                        Text(saved, format: .currency(code: currencyCode))
                            .font(.title2.weight(.bold).monospacedDigit())
                        Group {
                            if let target {
                                Text("von \(target.formatted(.currency(code: currencyCode)))")
                            } else {
                                Text("gespart")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                }
                .frame(width: side, height: side)
                .accessibilityElement(children: .combine)

                VStack(spacing: 4) {
                    if let target {
                        if saved >= target {
                            Text("Dieses Sparziel ist erreicht.")
                        } else {
                            Text("Noch \((target - saved).formatted(.currency(code: currencyCode))) bis zum Ziel")
                        }
                        if let date = goal.targetDate {
                            Text("Ziel bis \(date, format: .dateTime.day().month().year())")
                        }
                    } else {
                        Text("Freie Rücklage ohne festen Zielbetrag")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var actionButtons: some View {
        AdaptiveStack {
            Button { contribute(.deposit) } label: {
                Label("Einzahlen", systemImage: "plus").frame(maxWidth: .infinity)
            }
            .designButtonStyle(prominent: true)
            Button { contribute(.withdrawal) } label: {
                Label("Auszahlen", systemImage: "arrow.up.right").frame(maxWidth: .infinity)
            }
            .designButtonStyle()
        }
        .controlSize(.large)
    }

    // MARK: - Forecast

    private var forecastCard: some View {
        DesignCard {
            VStack(alignment: .leading, spacing: 10) {
                CardHeader(
                    title: Text("Prognose"),
                    symbol: "sparkles",
                    color: .accentColor,
                    detail: proAccess.hasPro ? nil : Text(verbatim: "PRO")
                )
                if proAccess.hasPro {
                    forecast
                } else {
                    ProTeaser(
                        title: "Wann erreichst du dein Ziel?",
                        message: "Pro rechnet es aus deinen Einzahlungen aus.",
                        feature: String(localized: "Detaillierte Sparprognosen")
                    ) {
                        VStack(spacing: 12) {
                            line("Monatlicher Sparbetrag", Decimal(0).formatted(.currency(code: currencyCode)))
                            line("Benötigt bis zum Zieldatum", Decimal(0).formatted(.currency(code: currencyCode)))
                            line("Voraussichtlich erreicht", String(localized: "Monat 0000"))
                            line("Einschätzung", String(localized: "auf Kurs"))
                        }
                        .frame(maxWidth: .infinity, minHeight: 180)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var forecast: some View {
        let forecast = SavingsGoalForecast.calculate(for: goal)

        if let monthlyRate = forecast.monthlyRate {
            line("Monatlicher Sparbetrag", monthlyRate.formatted(.currency(code: currencyCode)))
        }

        if let requiredMonthlyAmount = forecast.requiredMonthlyAmount, requiredMonthlyAmount > 0 {
            line("Benötigt bis zum Zieldatum", requiredMonthlyAmount.formatted(.currency(code: currencyCode)))
        }

        if let completionDate = forecast.estimatedCompletionDate {
            line("Voraussichtlich erreicht", completionDate.formatted(.dateTime.month(.wide).year()))
        }

        if let explanation = forecast.explanation {
            Label(explanation, systemImage: forecast.isOnTrack == false ? "exclamationmark.triangle" : "info.circle")
                .font(.footnote)
                .foregroundStyle(forecast.isOnTrack == false ? DesignColor.warn.readable : .secondary)
        }
    }

    private func line(_ title: LocalizedStringKey, _ value: String) -> some View {
        AdaptiveStack(spacing: 2) {
            Text(title)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(value).monospacedDigit()
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    // MARK: - History

    private var historyCard: some View {
        let entries = contributions
        let points = SavingsFigures.history(of: goal)
        return DesignCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Verlauf").font(.headline)
                    .accessibilityAddTraits(.isHeader)
                if entries.isEmpty {
                    ContentUnavailableView(
                        "Noch keine Einzahlungen",
                        systemImage: "tray",
                        description: Text(
                            goal.type == .goal
                                ? "Füge die erste Einzahlung für dieses Sparziel hinzu."
                                : "Füge die erste Einzahlung für diese Rücklage hinzu."
                        )
                    )
                } else {
                    if points.count > 1 {
                        chart(points)
                    }
                    LazyVStack(spacing: 12) {
                        ForEach(entries, id: \.persistentModelID) { contribution in
                            entryRow(contribution)
                        }
                    }
                }
            }
        }
    }

    private func chart(_ points: [SavingsFigures.Point]) -> some View {
        Chart(points) { point in
            let month = PlottableValue.value("Monat", point.month, unit: .month)
            let total = PlottableValue.value("Gespart", NSDecimalNumber(decimal: point.total).doubleValue)
            AreaMark(x: month, y: total)
                .foregroundStyle(
                    LinearGradient(
                        colors: [DesignColor.saving.opacity(0.35), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .accessibilityHidden(true)
            LineMark(x: month, y: total)
                .foregroundStyle(DesignColor.saving)
                .accessibilityLabel(Text(point.month, format: .dateTime.month(.wide).year()))
                .accessibilityValue(Text(point.total, format: .currency(code: currencyCode)))
        }
        .chartXAxis {
            AxisMarks(values: points.map(\.month)) {
                AxisValueLabel(format: .dateTime.month(.abbreviated), centered: true)
            }
        }
        .amountYAxis()
        .frame(height: 140)
        // Axis labels stay readable without pushing the chart off the card.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func entryRow(_ contribution: SavingsContribution) -> some View {
        AdaptiveStack(spacing: 2) {
            VStack(alignment: .leading, spacing: 2) {
                Text(contribution.localDate(), format: .dateTime.day().month(.wide).year())
                    .foregroundStyle(.secondary)
                // The sign tells deposits and withdrawals apart; that a
                // deposit ran by itself it does not.
                if contribution.automatic, contribution.amount >= 0 {
                    Text("Automatische Einzahlung")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !contribution.note.isEmpty {
                    Text(contribution.note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(TransactionAmountText.signed(contribution.amount, currencyCode: currencyCode))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .layoutPriority(1)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Actions

    private var actionsMenu: some View {
        Menu {
            Button("Einzahlen", systemImage: "plus") { contribute(.deposit) }
            Button("Auszahlung buchen", systemImage: "arrow.up.right") { contribute(.withdrawal) }
            Button("Bearbeiten", systemImage: "pencil") {
                editorRequest = SavingsEditorRequest(goal: goal, type: goal.type, group: group)
            }
            Button("Archivieren", systemImage: "archivebox") { confirmsArchive = true }
            Divider()
            Button("Löschen", systemImage: "trash", role: .destructive) { confirmsDelete = true }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("Aktionen")
    }

    private var repository: any SavingsRepository {
        SwiftDataSavingsRepository(modelContext: modelContext)
    }

    private func contribute(_ kind: SavingsContributionKind) {
        contributionRequest = SavingsContributionRequest(goal: goal, kind: kind)
    }

    private func archive() {
        do {
            try repository.setArchived(true, for: goal)
            dismiss()
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    private func delete() {
        isRemoved = true
        Task {
            do {
                try repository.delete(goal)
                dismiss()
            } catch {
                isRemoved = false
                saveErrorMessage = error.localizedDescription
            }
        }
    }
}
