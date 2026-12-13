import XCTest

/// Takes the raw pictures for the App Store. Skipped in normal test runs:
/// set `ELYRA_SCREENSHOTS=1` for the test runner, and
/// `ELYRA_SCREENSHOTS_LANGUAGE=en` for the English ones.
final class ElyraBudgetScreenshotTests: XCTestCase {
    @MainActor
    func testStoreScreenshots() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ELYRA_SCREENSHOTS"] == "1")
        continueAfterFailure = true

        let english = ProcessInfo.processInfo.environment["ELYRA_SCREENSHOTS_LANGUAGE"] == "en"
        func t(_ de: String, _ en: String) -> String { english ? en : de }

        let app = XCUIApplication()
        app.launchArguments += [
            "-ui-testing-skip-onboarding",
            "-elyraBudget.demoData", "YES",
            "-elyraBudget.demoData.wholeMonth", "YES",
            "-elyraBudget.demoData.store", "YES",
            "-elyraBudget.debug.proEnabled", "YES",
            // A fresh install would otherwise wait for iCloud.
            "-elyraBudget.cloudKitBootstrapCompleted", "YES",
            "-AppleLanguages", english ? "(en)" : "(de)",
            "-AppleLocale", english ? "en_US" : "de_DE"
        ]
        // The temporary store: the demo data never touches stored data.
        app.launchEnvironment["ELYRA_BUDGET_USE_CLOUDKIT"] = "NO"
        app.launch()

        let later = app.navigationBars.buttons[t("Später", "Later")]
        if later.waitForExistence(timeout: 4) { later.tap() }

        // A fresh simulator asks for notifications; the dialog must not end up in a picture.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = springboard.alerts.firstMatch
        if alert.waitForExistence(timeout: 8) { alert.buttons.element(boundBy: 0).tap() }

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
        open(t("Buchungen", "Transactions"))
        shot("2-transactions")
        open("Budgets")
        shot("3-budgets")
        func plan(_ de: String, _ en: String) {
            open(t("Planen", "Plan"))
            let segment = app.segmentedControls.buttons[t(de, en)].firstMatch
            XCTAssertTrue(segment.waitForExistence(timeout: 8), de)
            segment.tap()
        }
        plan("Sparen", "Savings")
        shot("4-savings")
        plan("Fixkosten", "Fixed Costs")
        shot("5-fixedcosts")

        open(t("Übersicht", "Overview"))
        let statistics = app.buttons["overview-statistics"]
        for _ in 0..<6 where !statistics.exists || !statistics.isHittable { app.swipeUp() }
        XCTAssertTrue(statistics.waitForExistence(timeout: 5), "Statistik")
        statistics.tap()
        shot("6-statistics")

        // The day view, on a day with a booking within the daily budget.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons[t("Datum auswählen", "Select Date")].tap()
        let days = app.buttons.matching(identifier: "calendar-day")
        XCTAssertTrue(days.firstMatch.waitForExistence(timeout: 8))
        days.element(boundBy: 7).tap()
        for _ in 0..<3 { app.swipeDown() }
        shot("7-day")
    }
}
