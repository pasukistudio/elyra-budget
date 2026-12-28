import Foundation
import SwiftData

/// Lokaler Speicher der Mac-App. Er liegt im eigenen Container der App,
/// ohne Konto, iCloud oder Abgleich.
@MainActor
enum MacStore {
    static func makeContainer(inMemory: Bool) -> ModelContainer {
        let schema = Schema([
            UserSettings.self,
            BudgetGroup.self,
            BudgetGroupMonthlyAllocation.self,
            Budget.self,
            Transaction.self,
            FixedCost.self,
            SavingsGoal.self,
            SavingsContribution.self,
            SharedBudgetAreaTombstoneRecord.self
        ])
        // Scheitert das Öffnen, bricht die App ab. Ein vorhandener Speicher
        // wird dabei nie gelöscht oder ersetzt.
        do {
            let configuration: ModelConfiguration
            var isNew = true
            if inMemory {
                configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            } else {
                let folder = URL.applicationSupportDirectory.appending(path: "ElyraBudgetMac", directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = folder.appending(path: "ElyraBudget.store")
                isNew = !FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
                configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            }
            // Ein neuer Speicher hat keine Bereiche aus einer früheren Fassung:
            // wie auf iOS darf die eigene Währung später nicht die aus dem
            // Konto überschreiben.
            if !inMemory, isNew {
                UserDefaults.standard.set(true, forKey: BudgetGroupMigration.areaCurrencyKey)
            }
            let container = try ModelContainer(for: schema, configurations: [configuration])
            #if DEBUG
            // Beispieldaten nur im Entwicklungsbau und nur in einen neuen Speicher,
            // damit Gelöschtes beim nächsten Start nicht wiederkommt.
            if isNew { MacDemoData.seed(container.mainContext) }
            #endif
            return container
        } catch {
            fatalError("Lokaler Speicher lässt sich nicht öffnen: \(error)")
        }
    }
}
