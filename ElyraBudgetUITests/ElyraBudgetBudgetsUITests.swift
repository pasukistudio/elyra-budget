import XCTest

/// The budgets tab with example data in memory.
final class ElyraBudgetBudgetsUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testListOffersMonthlyBudgetOrderAndNewBudget() throws {
        let app = XCUIApplication.germanApp()
        app.launchArguments += ["-ui-testing-skip-onboarding", "-elyraBudget.demoData", "YES"]
        app.launchEnvironment["ELYRA_BUDGET_USE_CLOUDKIT"] = "NO"
        app.launch()
        let later = app.navigationBars.buttons["Später"]
        if later.waitForExistence(timeout: 3) { later.tap() }

        let tab = app.tabBars.buttons["Budgets"]
        XCTAssertTrue(tab.waitForExistence(timeout: 8))
        tab.tap()

        let monthly = app.buttons["budgets-monthly-budget"]
        XCTAssertTrue(monthly.waitForExistence(timeout: 8))
        monthly.tap()
        XCTAssertTrue(app.navigationBars["Monatsbudget"].waitForExistence(timeout: 5))
        // One editor for the budget of every month and for the one shown.
        XCTAssertTrue(app.staticTexts["Jeden Monat"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Nur '")).firstMatch.exists)
        app.navigationBars["Monatsbudget"].buttons["Später"].tap()

        let order = app.buttons["Reihenfolge ändern"]
        for _ in 0..<4 where !order.isHittable { app.swipeUp() }
        XCTAssertTrue(app.buttons["Budget erstellen"].exists)
        order.tap()
        XCTAssertTrue(app.navigationBars["Budgets verwalten"].waitForExistence(timeout: 5))
    }
}
