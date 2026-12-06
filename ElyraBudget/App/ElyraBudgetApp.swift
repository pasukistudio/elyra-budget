import SwiftData
import OSLog
import SwiftUI
import UserNotifications

@main
struct ElyraBudgetApp: App {
    @State private var proAccess = ProAccessManager()

    private let containerResult: Result<ModelContainer, Error> = {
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

        let processInfo = ProcessInfo.processInfo
        let usesPersistentStore = AppRuntimeConfiguration.usesPersistentStore(
            environment: processInfo.environment,
            arguments: processInfo.arguments
        )

        let configuration: ModelConfiguration
        if usesPersistentStore {
            #if ACCOUNT
            // Before the store is opened: copies it once and sets up the
            // account state of this install.
            SwitchMemory.prepareForLaunch()
            #endif
            // The same file as in earlier versions, so the data stays.
            configuration = ModelConfiguration(
                "ElyraBudget",
                schema: schema,
                isStoredInMemoryOnly: false,
                cloudKitDatabase: .none
            )
        } else {
            configuration = ModelConfiguration(
                "ElyraBudgetTests",
                schema: schema,
                isStoredInMemoryOnly: true
            )
        }

        do {
            return .success(try ModelContainer(
                for: schema,
                configurations: [configuration]
            ))
        } catch {
            AppLogger.persistence.error(
                "ModelContainer konnte nicht erstellt werden: \(error.localizedDescription)"
            )
            // Never silently switch to a new local store here. That would
            // make the app appear empty. Failing closed protects the existing
            // store; the app shows a recovery screen instead of crashing at
            // launch.
            return .failure(error)
        }
    }()

    init() {
        UNUserNotificationCenter.current().delegate = AppNotificationPresenter.shared
        let openAction = UNNotificationAction(
            identifier: "open",
            title: "Öffnen",
            options: [.foreground]
        )
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(
                identifier: "fixed-costs",
                actions: [openAction],
                intentIdentifiers: [],
                options: []
            ),
            UNNotificationCategory(
                identifier: "budget",
                actions: [openAction],
                intentIdentifiers: [],
                options: []
            ),
            UNNotificationCategory(
                identifier: "savings",
                actions: [openAction],
                intentIdentifiers: [],
                options: []
            ),
            UNNotificationCategory(
                identifier: "summary",
                actions: [openAction],
                intentIdentifiers: [],
                options: []
            ),
            UNNotificationCategory(
                identifier: "transactions",
                actions: [openAction],
                intentIdentifiers: [],
                options: []
            ),
            UNNotificationCategory(
                identifier: "bookings",
                actions: [openAction],
                intentIdentifiers: [],
                options: []
            ),
            UNNotificationCategory(
                identifier: "sync",
                actions: [openAction],
                intentIdentifiers: [],
                options: []
            ),
        ])
    }

    @ViewBuilder
    private var rootView: some View {
        #if ACCOUNT
        AccountRestoreGate { ContentView() }
        #else
        ContentView()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            switch containerResult {
            case .success(let container):
                rootView
                    .dismissKeyboardOnTap()
                    .environment(proAccess)
                    .modelContainer(container)
            case .failure(let error):
                StoreFailureView(error: error)
            }
        }
        #if os(macOS)
        .defaultSize(width: 1_260, height: 820)
        .windowToolbarStyle(.unified)
        #endif
    }
}
