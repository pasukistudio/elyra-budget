import Foundation
import os
import SwiftData

#if canImport(WidgetKit)
import WidgetKit
#endif

struct ElyraWidgetSnapshot: Codable {
    let groupName: String
    let spent: Decimal
    let budget: Decimal
    let savingsProgress: Double
    let currencyCode: String
    let updatedAt: Date
}

@MainActor
enum WidgetSnapshotWriter {
    #if DEBUG
    static let appGroup = "group.de.pasukistudio.elyrabudget.dev"
    #else
    static let appGroup = "group.de.pasukistudio.elyrabudget"
    #endif
    private static let key = "elyraBudget.widget.snapshot"

    private static var sharedDefaults: UserDefaults? {
        guard FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroup
        ) != nil else {
            AppLogger.persistence.debug("Widget-App-Group ist auf diesem Gerät nicht verfügbar.")
            return nil
        }
        return UserDefaults(suiteName: appGroup)
    }

    static func write(
        groups: [BudgetGroup],
        currencyCode: String,
        month: Date = .now
    ) {
        guard let group = groups.first(where: { !$0.isArchived }) else { return }
        let transactions = group.transactions ?? []
        let spent = transactions
            .filter { $0.date.isInSameMonth(as: month) }
            .reduce(Decimal.zero) { result, transaction in
                result + (transaction.budget?.budgetImpact(for: transaction)
                    ?? transaction.budgetImpact)
            }
        let goals = group.savingsGoals ?? []
        let progress = goals.isEmpty
            ? 0
            : goals.reduce(0.0) { $0 + $1.visualProgress } / Double(goals.count)
        let snapshot = ElyraWidgetSnapshot(
            groupName: group.name,
            spent: spent,
            budget: group.monthlyBudget(for: month),
            savingsProgress: progress,
            currencyCode: currencyCode,
            updatedAt: .now
        )
        do {
            let data = try JSONEncoder().encode(snapshot)
            sharedDefaults?.set(data, forKey: key)
        } catch {
            AppLogger.persistence.error("Widget-Daten konnten nicht gespeichert werden: \(error)")
            return
        }
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    static func clear() {
        sharedDefaults?.removeObject(forKey: key)
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}
