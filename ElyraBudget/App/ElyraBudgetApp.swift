import SwiftData
import OSLog
import SwiftUI
import UserNotifications

@main
struct ElyraBudgetApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(CloudKitShareAppDelegate.self)
    private var cloudKitShareAppDelegate
    #endif

    @State private var proAccess = ProAccessManager()
    @State private var cloudKitSyncMonitor = CloudKitSyncMonitor()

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
        let useCloudKit = AppRuntimeConfiguration.isCloudKitEnabled(
            environment: processInfo.environment,
            arguments: processInfo.arguments
        )

        let configuration: ModelConfiguration
        if useCloudKit {
            configuration = ModelConfiguration(
                "ElyraBudget",
                schema: schema,
                isStoredInMemoryOnly: false,
                // Same file either way. After the switch to the account it
                // is opened without iCloud; what iCloud holds stays there.
                cloudKitDatabase: AppRuntimeConfiguration.accountSwitchedAtLaunch
                    ? .none
                    : .private("iCloud.de.pasukistudio.elyrabudget")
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
                "CloudKit-ModelContainer konnte nicht erstellt werden: \(error.localizedDescription)"
            )
            // Never silently switch to a new local store here. That would
            // make the app appear empty and any subsequent edits would stay
            // outside CloudKit. Failing closed protects the existing store;
            // the app shows a recovery screen instead of crashing at launch.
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
                    .environment(cloudKitSyncMonitor)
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
