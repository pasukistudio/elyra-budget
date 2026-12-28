import Foundation
import SwiftData

/// Löschen und Buchen, die sich mit ⌘Z zurücknehmen lassen.
@MainActor
enum MacUndo {
    /// Löscht alle oder keine.
    static func delete(_ transactions: [Transaction], context: ModelContext, undo: UndoManager?) throws {
        let repository = SwiftDataTransactionRepository(modelContext: context)
        let ids = transactions.map(\.id)
        var deleted: [DeletedTransaction] = []
        do {
            for transaction in transactions { deleted.append(try repository.delete(transaction)) }
        } catch {
            for value in deleted.reversed() { try? repository.restore(value) }
            throw error
        }
        undo?.registerUndo(withTarget: context) { context in
            MainActor.assumeIsolated {
                let repository = SwiftDataTransactionRepository(modelContext: context)
                for value in deleted.reversed() { try? repository.restore(value) }
                // Damit „Wiederholen“ wieder löscht.
                undo?.registerUndo(withTarget: context) { context in
                    MainActor.assumeIsolated {
                        let again = (try? context.fetch(FetchDescriptor<Transaction>()))?
                            .filter { ids.contains($0.id) } ?? []
                        try? delete(again, context: context, undo: undo)
                    }
                }
            }
        }
        undo?.setActionName(String(localized: "Löschen"))
    }

    static func book(
        _ items: [FixedCostDueItem], savingsGoals: [SavingsGoal],
        context: ModelContext, undo: UndoManager?
    ) throws {
        let repository = SwiftDataFixedCostRepository(modelContext: context)
        var ids: [UUID] = []
        defer {
            if !ids.isEmpty {
                let booked = ids
                undo?.registerUndo(withTarget: context) { context in
                    MainActor.assumeIsolated {
                        try? SwiftDataFixedCostRepository(modelContext: context).undoBookings(booked)
                    }
                }
                undo?.setActionName(String(localized: "Buchen"))
            }
        }
        for item in items {
            if let id = try repository.book(item, savingsGoals: savingsGoals) { ids.append(id) }
        }
    }
}
