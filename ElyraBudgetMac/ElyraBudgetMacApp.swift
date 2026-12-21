import SwiftData
import SwiftUI

@main
struct ElyraBudgetMacApp: App {
    /// Gerüst: nur ein flüchtiger Speicher mit Beispieldaten. Echte Daten,
    /// Konto und Sync kommen erst später.
    private let container: ModelContainer = {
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
        let configuration = ModelConfiguration(
            "ElyraBudgetMac",
            schema: schema,
            isStoredInMemoryOnly: true
        )
        // Ein Fehler hier ist ein Programmierfehler des Gerüsts.
        let container = try! ModelContainer(for: schema, configurations: [configuration])
        MacDemoData.seed(container.mainContext)
        return container
    }()

    init() {
        #if DEBUG
        MacSnapshot.scheduleIfRequested(container: container)
        #endif
    }

    var body: some Scene {
        WindowGroup("Elyra Budget") {
            MacRootView()
                .frame(minWidth: 820, minHeight: 520)
        }
        .modelContainer(container)
        .defaultSize(width: 1100, height: 720)
        .commands {
            SidebarCommands()
        }
    }
}
