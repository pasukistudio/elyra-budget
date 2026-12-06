import Foundation

enum AppRuntimeConfiguration {
    static func isRunningUnderXCTest(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> Bool {
        arguments.contains("-XCTest")
            || environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestSessionIdentifier"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    /// Whether the app keeps its data in the persistent store on disk. A test
    /// run uses a temporary store in memory instead.
    static func usesPersistentStore(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> Bool {
        // The variable keeps its old name: the UI tests and the scheme set it.
        if let override = environment["ELYRA_BUDGET_USE_CLOUDKIT"] {
            return override != "NO"
        }

        return !isRunningUnderXCTest(environment: environment, arguments: arguments)
    }
}
