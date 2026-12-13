import XCTest

/// Takes the raw pictures for the App Store. Skipped in normal test runs:
/// set `ELYRA_SCREENSHOTS=1` for the test runner.
final class ElyraBudgetScreenshotTests: XCTestCase {
    @MainActor
    func testStoreScreenshots() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ELYRA_SCREENSHOTS"] == "1")
        continueAfterFailure = true

        let app = XCUIApplication.germanApp()
        app.launchArguments += [
            "-ui-testing-skip-onboarding",
            "-elyraBudget.demoData", "YES",
            "-elyraBudget.demoData.wholeMonth", "YES",
            // A fresh install would otherwise wait for iCloud.
            "-elyraBudget.cloudKitBootstrapCompleted", "YES",
            "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"
        ]
        // The temporary store: the demo data never touches stored data.
        app.launchEnvironment["ELYRA_BUDGET_USE_CLOUDKIT"] = "NO"
        app.launch()

        let later = app.navigationBars.buttons["Später"]
        if later.waitForExistence(timeout: 4) { later.tap() }

        func shot(_ name: String) {
            Thread.sleep(forTimeInterval: 1.5)
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        func open(_ tab: String) {
            let button = app.buttons[tab].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 10), tab)
            button.tap()
        }

        shot("1-overview")
        open("Buchungen")
        shot("2-transactions")
        open("Budgets")
        shot("3-budgets")
        app.openPlan("Sparen")
        shot("4-savings")
        app.openPlan("Fixkosten")
        shot("5-fixedcosts")

        open("Übersicht")
        let statistics = app.buttons["overview-statistics"]
        for _ in 0..<6 where !statistics.exists || !statistics.isHittable { app.swipeUp() }
        XCTAssertTrue(statistics.waitForExistence(timeout: 5), "Statistik")
        statistics.tap()
        shot("6-statistics")
    }
}
