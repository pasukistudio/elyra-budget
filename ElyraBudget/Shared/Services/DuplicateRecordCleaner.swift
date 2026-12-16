import Foundation
import SwiftData
import os

/// SwiftData does not enforce unique IDs. When the same area is imported or
/// synced on a device while a local copy already exists, two objects with
/// the same UUID exist. Children of the discarded copy are moved to the kept
/// one first, as is a receipt only the discarded copy has; then the copy with
/// the older `updatedAt` is deleted.
@MainActor
enum DuplicateRecordCleaner {
    @discardableResult
    static func run(in modelContext: ModelContext) throws -> Int {
        var removed = 0

        removed += try dedupe(
            try modelContext.fetch(FetchDescriptor<BudgetGroup>()),
            id: \.id, updatedAt: \.updatedAt, in: modelContext
        ) { duplicate, keeper in
            for item in duplicate.budgets ?? [] { item.group = keeper }
            for item in duplicate.fixedCosts ?? [] { item.group = keeper }
            for item in duplicate.savingsGoals ?? [] { item.group = keeper }
            for item in duplicate.transactions ?? [] { item.group = keeper }
            for item in duplicate.monthlyAllocations ?? [] { item.group = keeper }
        }

        removed += try dedupe(
            try modelContext.fetch(FetchDescriptor<Budget>()),
            id: \.id, updatedAt: \.updatedAt, in: modelContext
        ) { duplicate, keeper in
            for item in duplicate.transactions ?? [] { item.budget = keeper }
            for item in duplicate.fixedCosts ?? [] { item.budget = keeper }
            for item in duplicate.savingsGoals ?? [] { item.budget = keeper }
        }

        removed += try dedupe(
            try modelContext.fetch(FetchDescriptor<FixedCost>()),
            id: \.id, updatedAt: \.updatedAt, in: modelContext
        ) { duplicate, keeper in
            for item in duplicate.savingsGoals ?? [] { item.fixedCost = keeper }
        }

        removed += try dedupe(
            try modelContext.fetch(FetchDescriptor<SavingsGoal>()),
            id: \.id, updatedAt: \.updatedAt, in: modelContext
        ) { duplicate, keeper in
            for item in duplicate.contributions ?? [] { item.goal = keeper }
        }

        removed += try dedupe(
            try modelContext.fetch(FetchDescriptor<SavingsContribution>()),
            id: \.id, updatedAt: \.updatedAt, in: modelContext
        ) { _, _ in }

        removed += try dedupe(
            try modelContext.fetch(FetchDescriptor<Transaction>()),
            id: \.id, updatedAt: \.updatedAt, in: modelContext
        ) { duplicate, keeper in
            guard keeper.receiptData == nil, keeper.receiptFilename == nil,
                  keeper.receiptRecordName == nil else { return }
            keeper.receiptData = duplicate.receiptData
            keeper.receiptFilename = duplicate.receiptFilename
            keeper.receiptRecordName = duplicate.receiptRecordName
        }

        let normalized = try normalizeMonthValues(in: modelContext)
        removed += normalized.removed

        if removed > 0 || normalized.moved > 0 {
            do {
                try modelContext.save()
            } catch {
                modelContext.rollback()
                throw error
            }
            AppLogger.persistence.info(
                "Doppelte Datensätze bereinigt: \(removed), Monatswerte vereinheitlicht: \(normalized.moved)"
            )
        }
        return removed
    }

    /// Older versions kept month values from the sync and from a backup at
    /// local midnight on the first. After a change of time zone to the west
    /// that is the month before, and the next sync deleted the server row of
    /// the real month for every member. Each value is put back to noon UTC
    /// on the first of the month it was stored for, which does not depend on
    /// the zone the device has now; values already there stay as they are.
    /// Such a shift could leave two values of one area for the same month;
    /// the more recently written one is kept. Runs before every sync.
    private static func normalizeMonthValues(in modelContext: ModelContext) throws -> (moved: Int, removed: Int) {
        let allocations = try modelContext.fetch(FetchDescriptor<BudgetGroupMonthlyAllocation>())
        var moved = 0
        for allocation in allocations {
            let canonical = AllocationMonthKey.canonicalMonthStart(forStored: allocation.monthStart)
            if allocation.monthStart != canonical {
                allocation.monthStart = canonical
                moved += 1
            }
        }

        var removed = 0
        let byMonth = Dictionary(grouping: allocations.filter { $0.group != nil }) {
            "\($0.group?.id.uuidString ?? "")|\(AllocationMonthKey.storedMonthKey(for: $0.monthStart))"
        }
        for (_, copies) in byMonth where copies.count > 1 {
            let sorted = copies.sorted {
                max($0.updatedAt, $0.createdAt) > max($1.updatedAt, $1.createdAt)
            }
            for duplicate in sorted.dropFirst() {
                modelContext.delete(duplicate)
                removed += 1
            }
        }
        return (moved, removed)
    }

    private static func dedupe<Model: PersistentModel>(
        _ models: [Model],
        id: KeyPath<Model, UUID>,
        updatedAt: KeyPath<Model, Date>,
        in modelContext: ModelContext,
        moveChildren: (_ duplicate: Model, _ keeper: Model) -> Void
    ) throws -> Int {
        var removed = 0
        for (_, copies) in Dictionary(grouping: models, by: { $0[keyPath: id] }) where copies.count > 1 {
            let sorted = copies.sorted { $0[keyPath: updatedAt] > $1[keyPath: updatedAt] }
            let keeper = sorted[0]
            for duplicate in sorted.dropFirst() {
                moveChildren(duplicate, keeper)
                modelContext.delete(duplicate)
                removed += 1
            }
        }
        return removed
    }
}
