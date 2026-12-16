import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// Monatsbudgets bleiben in ihrem Monat, auch nach einem Wechsel der Zeitzone.
@MainActor
extension ElyraBudgetTests {
    private func monatswertContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    private static let monatswertZonen = [
        "Pacific/Honolulu", "America/New_York", "Europe/London",
        "Europe/Berlin", "Asia/Tokyo", "Pacific/Kiritimati"
    ]

    private func monatswertKalender(_ identifier: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: identifier)!
        return calendar
    }

    /// Mitternacht am Ersten in einer Zone, so wie ältere Versionen speicherten.
    private func monatswertMitternacht(_ year: Int, _ month: Int, in identifier: String) -> Date {
        monatswertKalender(identifier).date(from: DateComponents(year: year, month: month, day: 1))!
    }

    /// Der Monat und die Kennung, die der Abgleich in jeder Zone sieht.
    private func expectDecember(_ group: BudgetGroup, amount: Decimal, comment: String = "") throws {
        let allocations = group.monthlyAllocations ?? []
        #expect(allocations.count == 1, "\(comment)")
        let stored = try #require(allocations.first).monthStart
        let decemberID = SyncMapping.allocationID(
            household: group.id,
            month: monatswertMitternacht(2026, 12, in: "Europe/Berlin"),
            calendar: monatswertKalender("Europe/Berlin")
        )
        for identifier in Self.monatswertZonen {
            let calendar = monatswertKalender(identifier)
            let mid = calendar.date(from: DateComponents(year: 2026, month: 12, day: 15))!
            let november = calendar.date(from: DateComponents(year: 2026, month: 11, day: 15))!
            #expect(group.monthlyAllocation(for: mid, calendar: calendar)?.amount == amount, "\(comment) \(identifier)")
            #expect(group.monthlyAllocation(for: november, calendar: calendar) == nil, "\(comment) \(identifier)")
            #expect(
                SyncMapping.allocationID(household: group.id, month: stored, calendar: calendar) == decemberID,
                "\(comment) \(identifier)"
            )
            #expect(SyncFormat.monthStart(stored, calendar: calendar) == .string("2026-12-01"), "\(comment) \(identifier)")
        }
    }

    @Test func syncedMonthValueKeepsItsMonthAfterATrip() throws {
        let container = try monatswertContainer()
        let context = container.mainContext
        let group = BudgetGroup(name: "Haushalt")
        context.insert(group)

        try SyncMapping(context: context).apply([
            "id": .string(SyncFormat.key(UUID())),
            "household_id": .string(SyncFormat.key(group.id)),
            "month": .string("2026-12-01"),
            "amount": .number(1_400)
        ], table: .allocations)

        try expectDecember(group, amount: 1_400)
    }

    @Test func restoredMonthValueKeepsItsMonthAfterATrip() throws {
        let container = try monatswertContainer()
        let context = container.mainContext
        let group = BudgetGroup(name: "Haushalt")
        context.insert(group)
        let allocation = BudgetGroupMonthlyAllocation(monthStart: .now, amount: 1_400, group: group)
        context.insert(allocation)
        // Eine Sicherung einer älteren Version aus Berlin.
        allocation.monthStart = monatswertMitternacht(2026, 12, in: "Europe/Berlin")
        try context.save()

        let data = try ElyraBudgetBackupService.exportData(from: context)
        try ElyraBudgetBackupService.importData(data, into: context)

        let restored = try #require(try context.fetch(FetchDescriptor<BudgetGroup>()).first)
        try expectDecember(restored, amount: 1_400)
    }

    @Test func storedMonthValuesAreRepairedWhereverTheDeviceIsNow() throws {
        let container = try monatswertContainer()
        let context = container.mainContext
        var groups: [String: BudgetGroup] = [:]
        // Je Zone ein Bereich mit einem Dezemberwert, gespeichert um Mitternacht dort.
        for identifier in Self.monatswertZonen {
            let group = BudgetGroup(name: identifier)
            context.insert(group)
            let allocation = BudgetGroupMonthlyAllocation(monthStart: .now, amount: 1_400, group: group)
            context.insert(allocation)
            allocation.monthStart = monatswertMitternacht(2026, 12, in: identifier)
            groups[identifier] = group
        }
        // Ein Wert, der schon richtig liegt, bleibt unverändert.
        let canonical = try #require(AllocationMonthKey.canonicalMonthStart(for: "2026-12"))
        let kept = BudgetGroup(name: "Richtig")
        context.insert(kept)
        context.insert(BudgetGroupMonthlyAllocation(monthStart: .now, amount: 1_400, group: kept))
        kept.monthlyAllocations?.first?.monthStart = canonical
        try context.save()

        try DuplicateRecordCleaner.run(in: context)
        for (identifier, group) in groups {
            try expectDecember(group, amount: 1_400, comment: identifier)
            #expect(group.monthlyAllocations?.first?.monthStart == canonical, "\(identifier)")
        }
        try expectDecember(kept, amount: 1_400)

        // Ein zweiter Lauf ändert nichts mehr.
        let before = try context.fetch(FetchDescriptor<BudgetGroupMonthlyAllocation>()).map(\.monthStart)
        #expect(try DuplicateRecordCleaner.run(in: context) == 0)
        #expect(!context.hasChanges)
        #expect(try context.fetch(FetchDescriptor<BudgetGroupMonthlyAllocation>()).map(\.monthStart) == before)
    }

    @Test func monthValueShiftedByATripIsMergedWithItsCopy() throws {
        let container = try monatswertContainer()
        let context = container.mainContext
        let group = BudgetGroup(name: "Haushalt")
        context.insert(group)
        // In Berlin gespeichert; in New York kam der Dezember noch einmal vom Server.
        let old = BudgetGroupMonthlyAllocation(monthStart: .now, amount: 1_200, group: group)
        context.insert(old)
        old.monthStart = monatswertMitternacht(2026, 12, in: "Europe/Berlin")
        old.createdAt = .now.addingTimeInterval(-86_400)
        old.updatedAt = old.createdAt
        let copy = BudgetGroupMonthlyAllocation(monthStart: .now, amount: 1_400, group: group)
        context.insert(copy)
        copy.monthStart = monatswertMitternacht(2026, 12, in: "America/New_York")
        // Ein echter Novemberwert bleibt.
        let november = BudgetGroupMonthlyAllocation(monthStart: .now, amount: 900, group: group)
        context.insert(november)
        november.monthStart = monatswertMitternacht(2026, 11, in: "Europe/Berlin")
        try context.save()

        #expect(try DuplicateRecordCleaner.run(in: context) == 1)

        let utc = monatswertKalender("UTC")
        let decemberValue = utc.date(from: DateComponents(year: 2026, month: 12, day: 15))!
        let novemberValue = utc.date(from: DateComponents(year: 2026, month: 11, day: 15))!
        #expect(group.monthlyAllocations?.count == 2)
        #expect(group.monthlyAllocation(for: decemberValue, calendar: utc)?.amount == 1_400)
        #expect(group.monthlyAllocation(for: novemberValue, calendar: utc)?.amount == 900)
    }
}
