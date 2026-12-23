import Foundation
import OSLog
import SwiftData

/// Nimmt eine Ausgabe von der Uhr an und bucht sie wie eine eigene Buchung
/// (gleiches Repository, gleiche Aufrundung). Die UUID von der Uhr wird zur
/// ID der Buchung: kommt dieselbe Ausgabe zweimal, wird nichts doppelt angelegt,
/// auch nicht, wenn die Buchung inzwischen gelöscht oder verschoben wurde.
@MainActor
enum WatchExpenseIntake {
    static func book(
        _ request: WatchExpenseRequest, in context: ModelContext,
        alreadyBooked: Set<UUID> = [],
        renamed: RenamedIDs = .standard,
        repository: TransactionRepository? = nil
    ) -> WatchExpenseReply {
        func reply(_ outcome: WatchExpenseReply.Outcome) -> WatchExpenseReply {
            WatchExpenseReply(id: request.id, outcome: outcome)
        }
        guard request.isValid else { return reply(.rejected) }
        // Verschieben vergibt eine neue ID, die Buchung allein reicht nicht.
        if alreadyBooked.contains(request.id) { return reply(.duplicate) }

        let requestID = request.id
        let existing = (try? context.fetchCount(
            FetchDescriptor<Transaction>(predicate: #Predicate { $0.id == requestID })
        )) ?? 0
        if existing > 0 { return reply(.duplicate) }

        guard let areas = try? context.fetch(FetchDescriptor<BudgetGroup>(
            predicate: #Predicate { !$0.isArchived }
        )), let budgets = try? context.fetch(FetchDescriptor<Budget>()) else {
            return reply(.later)
        }

        // An area or budget may have got a new ID since the watch saw it.
        func named<T>(_ id: UUID, in list: [T], _ key: (T) -> UUID) -> T? {
            list.first { key($0) == id } ?? list.first { key($0) == renamed.current(id) }
        }
        let area = request.areaID.flatMap { id in named(id, in: areas, \.id) }
        if request.areaID != nil, area == nil { return reply(.rejected) }

        var chosen: Budget?
        if let budgetID = request.budgetID {
            chosen = named(budgetID, in: budgets, \.id)
            guard let found = chosen, area == nil || found.group === area else {
                return reply(.rejected)
            }
        }
        // Ein inzwischen beendetes Budget bekommt nichts mehr, die Ausgabe
        // soll aber nicht verloren gehen: sie zählt ohne Budget im Bereich.
        let budget = chosen?.ifActive

        let title = request.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let draft = TransactionDraft(
            title: title.isEmpty ? (chosen?.name ?? String(localized: "Ausgabe")) : title,
            amount: request.amount,
            date: request.createdAt,
            note: "",
            type: .expense,
            budget: budget,
            group: chosen?.group ?? area,
            id: request.id
        )
        let goals = (try? context.fetch(FetchDescriptor<SavingsGoal>())) ?? []
        let contributions = (try? context.fetch(FetchDescriptor<SavingsContribution>())) ?? []
        let repository = repository ?? SwiftDataTransactionRepository(modelContext: context)
        do {
            try repository.create(
                draft, roundUp: RoundUpContext(savingsGoals: goals, contributions: contributions)
            )
            return reply(.booked)
        } catch {
            AppLogger.persistence.error("Ausgabe von der Uhr nicht gebucht: \(error.localizedDescription)")
            return reply(.later)
        }
    }
}
