import SwiftData
import SwiftUI

struct RecurringTransactionsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appCurrencyCode) private var currencyCode
    @Environment(ProAccessManager.self) private var proAccess

    @Query(sort: [SortDescriptor<Transaction>(\.date, order: .reverse)])
    private var transactions: [Transaction]
    @Query private var fixedCosts: [FixedCost]

    let selectedGroup: BudgetGroup?
    @State private var showingUpgrade = false
    @State private var addedTitles: Set<String> = []
    @State private var saveErrorMessage: String?

    private var candidates: [RecurringTransactionCandidate] {
        RecurringTransactionDetector.detect(
            in: transactions.filter {
                AreaScope.contains($0.effectiveGroup, selected: selectedGroup, currencyCode: currencyCode)
            },
            existingFixedCosts: fixedCosts
                .filter { AreaScope.contains($0.group, selected: selectedGroup, currencyCode: currencyCode) }
        )
    }

    var body: some View {
        NavigationStack {
            Group {
                if !proAccess.hasPro {
                    ProUpgradeView(feature: String(localized: "Wiederkehrende Buchungen"))
                } else if candidates.isEmpty {
                    ContentUnavailableView(
                        "Keine Muster gefunden",
                        systemImage: "arrow.triangle.2.circlepath",
                        description: Text("Sobald eine Ausgabe regelmäßig wiederkehrt, wird sie hier vorgeschlagen.")
                    )
                } else {
                    List(candidates) { candidate in
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(candidate.title).font(.headline)
                                Text("\(candidate.occurrenceCount) Buchungen · ungefähr monatlich")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 6) {
                                Text(candidate.amount, format: .currency(code: currencyCode))
                                    .font(.headline)
                                Button(addedTitles.contains(candidate.title) ? "Hinzugefügt" : "Als Fixkosten übernehmen") {
                                    addFixedCost(candidate)
                                }
                                .font(.caption)
                                .disabled(addedTitles.contains(candidate.title))
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
            }
            .navigationTitle("Wiederkehrende Buchungen")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen") { dismiss() }
                }
            }
            .saveErrorAlert(message: $saveErrorMessage)
            .sheet(isPresented: $showingUpgrade) {
                ProUpgradeView(feature: String(localized: "Wiederkehrende Buchungen"))
            }
        }
    }

    private func addFixedCost(_ candidate: RecurringTransactionCandidate) {
        guard proAccess.hasPro else { showingUpgrade = true; return }
        let fixedCost = RecurringTransactionDetector.makeFixedCost(for: candidate)
        do {
            try SwiftDataFixedCostRepository(modelContext: modelContext).insert(fixedCost)
            addedTitles.insert(candidate.title)
            rescheduleNotifications()
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    private func rescheduleNotifications() {
        let repository = SwiftDataFixedCostRepository(modelContext: modelContext)
        // The fixed cost is saved either way. If reading fails, the next start
        // of the app plans the reminders again.
        guard let (allFixedCosts, allTransactions) = ReminderData.read({
            (try repository.allFixedCosts(), try repository.allTransactions())
        }) else { return }
        Task {
            _ = await FixedCostNotificationScheduler.requestAuthorizationIfNeeded()
            await FixedCostNotificationScheduler.reschedule(
                fixedCosts: allFixedCosts,
                transactions: allTransactions
            )
        }
    }
}
