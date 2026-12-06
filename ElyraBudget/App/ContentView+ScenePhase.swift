import Foundation
import SwiftData
import SwiftUI

// Scene changes: work that follows when the app becomes active again.
extension ContentView {
    @MainActor
    func handleScenePhaseChange(_ newPhase: ScenePhase) {
        guard newPhase == .active else { return }
        registerAppLaunchIfNeeded()
        Task {
            await proAccess.refreshEntitlement()
            guard hasCompletedInitialStartup else { return }
            await runPostBootstrapStartupWork()
            scheduleMonthlyBudgetPromptIfNeeded()
        }
    }
}
