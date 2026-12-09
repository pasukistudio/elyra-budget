import SwiftData
import SwiftUI

struct SavingsGoalDetailView: View {
    let goal: SavingsGoal
    let currencyCode: String
    let onEdit: () -> Void
    let onContribute: (SavingsContributionKind) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(ProAccessManager.self) private var proAccess
    @State private var showingProUpgrade = false

    private var savedAmount: Decimal {
        goal.savedAmount
    }

    private var contributions: [SavingsContribution] {
        (goal.contributions ?? []).sorted { $0.date > $1.date }
    }

    private var progress: Double {
        guard let target = goal.targetAmount else { return 0 }
        return savedAmount.progress(of: target)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Übersicht") {
                    LabeledContent("Gespart") {
                        Text(savedAmount, format: .currency(code: currencyCode))
                            .font(.headline)
                    }

                    if let target = goal.targetAmount, target > 0 {
                        LabeledContent("Zielbetrag") {
                            Text(target, format: .currency(code: currencyCode))
                        }
                        if let targetDate = goal.targetDate {
                            LabeledContent("Zieldatum") {
                                Text(targetDate, format: .dateTime.day().month().year())
                            }
                        }
                        LabeledContent("Verbleibend") {
                            Text(max(target - savedAmount, .zero), format: .currency(code: currencyCode))
                        }
                        ProgressView(value: progress)
                            .tint(progress >= 1 ? .green : .accentColor)
                    } else {
                        Text("Freie Rücklage ohne festen Zielbetrag")
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Prognose") {
                    if proAccess.hasPro {
                        let forecast = SavingsGoalForecast.calculate(for: goal)

                        if let monthlyRate = forecast.monthlyRate {
                            LabeledContent("Monatlicher Sparbetrag") {
                                Text(monthlyRate, format: .currency(code: currencyCode))
                            }
                        }

                        if let requiredMonthlyAmount = forecast.requiredMonthlyAmount,
                           requiredMonthlyAmount > 0 {
                            LabeledContent("Benötigt bis zum Zieldatum") {
                                Text(requiredMonthlyAmount, format: .currency(code: currencyCode))
                            }
                        }

                        if let completionDate = forecast.estimatedCompletionDate {
                            LabeledContent("Voraussichtlich erreicht") {
                                Text(completionDate, format: .dateTime.month(.wide).year())
                            }
                        }

                        if let explanation = forecast.explanation {
                            Label(explanation, systemImage: forecast.isOnTrack == false ? "exclamationmark.triangle" : "info.circle")
                                .font(.footnote)
                                .foregroundStyle(forecast.isOnTrack == false ? .orange : .secondary)
                        }
                    } else {
                        ProTeaser(
                            title: "Wann erreichst du dein Ziel?",
                            message: "Pro rechnet es aus deinen Einzahlungen aus.",
                            feature: String(localized: "Detaillierte Sparprognosen")
                        ) {
                            VStack(spacing: 12) {
                                LabeledContent("Monatlicher Sparbetrag", value: Decimal(0).formatted(.currency(code: currencyCode)))
                                LabeledContent("Benötigt bis zum Zieldatum", value: Decimal(0).formatted(.currency(code: currencyCode)))
                                LabeledContent("Voraussichtlich erreicht", value: String(localized: "Monat 0000"))
                                LabeledContent("Einschätzung", value: String(localized: "auf Kurs"))
                            }
                            .frame(maxWidth: .infinity, minHeight: 180)
                        }
                    }
                }

                Section("Verlauf") {
                    if contributions.isEmpty {
                        ContentUnavailableView(
                            "Noch keine Einzahlungen",
                            systemImage: "tray",
                            description: Text(
                                goal.type == .goal
                                    ? "Füge die erste Einzahlung für dieses Sparziel hinzu."
                                    : "Füge die erste Einzahlung für diese Rücklage hinzu."
                            )
                        )
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(contributions, id: \.persistentModelID) { contribution in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(contribution.date, format: .dateTime.day().month().year())
                                        .font(.headline)
                                    Text(contribution.amount >= 0
                                        ? (contribution.automatic ? "Automatische Einzahlung" : "Manuelle Einzahlung")
                                        : "Auszahlung")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    if !contribution.note.isEmpty {
                                        Text(contribution.note)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Text(contribution.amount, format: .currency(code: currencyCode))
                                    .font(.headline)
                            }
                        }
                    }
                }
            }
            .sheet(isPresented: $showingProUpgrade) {
                ProUpgradeView(feature: String(localized: "Detaillierte Sparprognosen"))
            }
            .navigationTitle(goal.name)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Einzahlen") { onContribute(.deposit) }
                        Button("Auszahlung buchen") { onContribute(.withdrawal) }
                        Button("Bearbeiten", action: onEdit)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("Aktionen")
                }
            }
        }
    }
}
