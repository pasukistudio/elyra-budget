import XCTest

/// The day view: calendar, week strip and day cards, with example data in
/// memory.
final class ElyraBudgetDayUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(_ arguments: [String] = [], german: Bool = true) -> XCUIApplication {
        let app = german ? XCUIApplication.germanApp() : XCUIApplication()
        app.launchArguments += [
            "-ui-testing-skip-onboarding", "-elyraBudget.demoData", "YES",
            // Puts this month's fixed costs into this month.
            "-elyraBudget.demoData.wholeMonth", "YES"
        ] + arguments
        app.launchEnvironment["ELYRA_BUDGET_USE_CLOUDKIT"] = "NO"
        app.launch()
        let later = app.navigationBars.buttons[german ? "Später" : "Later"]
        if later.waitForExistence(timeout: 3) { later.tap() }
        return app
    }

    @MainActor
    private func tap(_ element: XCUIElement, _ app: XCUIApplication, _ what: String) {
        if !element.waitForExistence(timeout: 10) {
            shot(app, "fehlt-\(what)")
            print(app.debugDescription)
            XCTFail("Nicht gefunden: \(what)")
        }
        element.tap()
    }

    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The fifth of the running month, or the first at its start: both carry
    /// bookings in the example data.
    @MainActor
    private func chooseDay(_ app: XCUIApplication, button: String = "Datum auswählen") {
        tap(app.navigationBars.buttons[button], app, "Kalender")
        let days = app.buttons.matching(identifier: "calendar-day")
        XCTAssertTrue(days.firstMatch.waitForExistence(timeout: 8))
        let index = Calendar.current.component(.day, from: .now) >= 5 ? 4 : 0
        days.element(boundBy: index).tap()
    }

    @MainActor
    func testChosenDayFollowsAcrossTabsAndSearch() throws {
        let app = launch()
        chooseDay(app)

        XCTAssertTrue(app.buttons["Ganzer Monat"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["day-month-card"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "day-cell").count, 7)

        // The strip changes between tabs without a crash, also the month one.
        tap(app.tabBars.buttons["Buchungen"], app, "Buchungen")
        XCTAssertTrue(app.buttons.matching(identifier: "day-cell").firstMatch.waitForExistence(timeout: 8))
        tap(app.tabBars.buttons["Budgets"], app, "Budgets")
        XCTAssertTrue(app.buttons["Monat auswählen"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.navigationBars.buttons["Datum auswählen"].exists)
        tap(app.tabBars.buttons["Buchungen"], app, "Buchungen")

        // A search spans all months: no strip above it.
        tap(app.buttons["Buchungen suchen"], app, "Suche")
        XCTAssertTrue(app.buttons.matching(identifier: "day-cell").firstMatch.waitForNonExistence(timeout: 5))
        // The keyboard would cover the tab bar.
        app.textFields["Buchungen suchen"].typeText("\n")
        tap(app.tabBars.buttons["Übersicht"], app, "Übersicht")
        XCTAssertTrue(app.buttons.matching(identifier: "day-cell").firstMatch.waitForExistence(timeout: 8))
        tap(app.tabBars.buttons["Buchungen"], app, "Buchungen")
        tap(app.buttons["Suche schließen"], app, "Suche schließen")
        XCTAssertTrue(app.buttons.matching(identifier: "day-cell").firstMatch.waitForExistence(timeout: 8))

        tap(app.buttons["Ganzer Monat"], app, "Ganzer Monat")
        XCTAssertTrue(app.buttons["Monat auswählen"].waitForExistence(timeout: 8))
        tap(app.tabBars.buttons["Übersicht"], app, "Übersicht")
        XCTAssertTrue(app.buttons["overview-statistics"].waitForExistence(timeout: 8)
            || app.buttons["Monat auswählen"].exists)
    }

    @MainActor
    func testNewBookingTakesTheChosenDay() throws {
        let app = launch()
        chooseDay(app)
        tap(app.captureTab, app, "Erfassen")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Buchungen am '"))
            .firstMatch.waitForExistence(timeout: 8))
        shot(app, "erfassen-tag")
    }

    /// Pictures for the review, only with `TEST_RUNNER_ELYRA_DAY_SHOTS=1`.
    @MainActor
    func testDayPictures() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ELYRA_DAY_SHOTS"] == "1")
        continueAfterFailure = true
        let large = [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"
        ]
        pictures(launch(), "hell")
        pictures(launch(["-elyraBudget.demoData.dark", "YES"]), "dunkel")
        pictures(launch(large), "ax3")
        pictures(launch(["-AppleLanguages", "(en)", "-AppleLocale", "en_US"], german: false), "englisch",
                 calendar: "Select Date", transactions: "Transactions")
    }

    @MainActor
    private func pictures(
        _ app: XCUIApplication,
        _ name: String,
        calendar: String = "Datum auswählen",
        transactions: String = "Buchungen"
    ) {
        Thread.sleep(forTimeInterval: 1)
        shot(app, "\(name)-1-monat")
        tap(app.navigationBars.buttons[calendar], app, "Kalender")
        Thread.sleep(forTimeInterval: 1)
        shot(app, "\(name)-2-kalender")
        let days = app.buttons.matching(identifier: "calendar-day")
        days.element(boundBy: Calendar.current.component(.day, from: .now) >= 5 ? 4 : 0).tap()
        Thread.sleep(forTimeInterval: 1)
        shot(app, "\(name)-3-tag")
        app.swipeUp()
        Thread.sleep(forTimeInterval: 1)
        shot(app, "\(name)-4-tag-unten")
        app.tabBars.buttons[transactions].tap()
        Thread.sleep(forTimeInterval: 1)
        shot(app, "\(name)-5-buchungen")
        app.terminate()
    }
}
