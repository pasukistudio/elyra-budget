import XCTest

/// The month button of the tabs and the single day of the bookings, with example
/// data in memory.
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
    /// bookings in the example data. A day is only chosen among the bookings.
    @MainActor
    private func chooseDay(_ app: XCUIApplication, transactions: String = "Buchungen") {
        tap(app.tabBars.buttons[transactions], app, transactions)
        tap(app.buttons["transactions-day-filter"], app, "Tage")
        let days = app.buttons.matching(identifier: "calendar-day")
        XCTAssertTrue(days.firstMatch.waitForExistence(timeout: 8))
        let index = Calendar.current.component(.day, from: .now) >= 5 ? 4 : 0
        days.element(boundBy: index).tap()
    }

    @MainActor
    private func wholeMonth(_ app: XCUIApplication) {
        tap(app.buttons["transactions-day-filter"], app, "Tag ändern")
        tap(app.buttons["Ganzer Monat"], app, "Ganzer Monat")
    }

    @MainActor
    func testMonthButtonChangesTheMonthOfAllTabs() throws {
        let app = launch()
        let button = app.navigationBars.buttons["month-button"]
        for tab in ["Übersicht", "Buchungen", "Budgets"] {
            tap(app.tabBars.buttons[tab], app, tab)
            XCTAssertTrue(button.waitForExistence(timeout: 8), tab)
        }
        tap(app.tabBars.buttons["Planen"], app, "Planen")
        XCTAssertFalse(button.waitForExistence(timeout: 2))

        tap(app.tabBars.buttons["Übersicht"], app, "Übersicht")
        let current = try XCTUnwrap(button.value as? String)
        tap(button, app, "Monatsknopf")
        tap(app.buttons["Vorheriges Jahr"], app, "Vorheriges Jahr")
        let cells = app.buttons.matching(identifier: "month-grid-cell")
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(cells.count, 12)
        cells.element(boundBy: 2).tap()
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        let chosen = try XCTUnwrap(button.value as? String)
        XCTAssertNotEqual(chosen, current)
        shot(app, "anderer-monat")

        // The other tabs show the same month.
        tap(app.tabBars.buttons["Budgets"], app, "Budgets")
        XCTAssertEqual(button.value as? String, chosen)

        tap(button, app, "Monatsknopf")
        shot(app, "raster")
        tap(app.buttons["month-grid-current"], app, "Aktueller Monat")
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        XCTAssertEqual(button.value as? String, current)
    }

    @MainActor
    func testChosenDayStaysWithTheBookings() throws {
        let app = launch()
        chooseDay(app)

        // The chosen day is the period, not a filter.
        XCTAssertTrue(app.buttons["Alle"].isSelected)
        XCTAssertTrue(app.buttons["transactions-add-on-day"].waitForExistence(timeout: 5))

        // Pulling the list down opens the search, which spans all months.
        let search = app.searchFields.firstMatch
        app.swipeDown()
        tap(search, app, "Suche")
        search.typeText("a")
        XCTAssertFalse(app.buttons["transactions-add-on-day"].exists)
        // The keyboard would cover the tab bar.
        search.typeText("\n")
        closeSearch(app)

        // The overview knows no single day.
        tap(app.tabBars.buttons["Übersicht"], app, "Übersicht")
        XCTAssertTrue(app.buttons["overview-customize-cards"].waitForExistence(timeout: 8))
        tap(app.tabBars.buttons["Buchungen"], app, "Buchungen")

        wholeMonth(app)
        XCTAssertTrue(app.buttons["transactions-add-on-day"].waitForNonExistence(timeout: 5))
    }

    /// The button beside the search field, if the search is still open.
    @MainActor
    private func closeSearch(_ app: XCUIApplication) {
        let close = app.buttons.matching(
            NSPredicate(format: "label IN {'Abbrechen', 'Schließen', 'Cancel', 'Close', 'close'}")
        ).firstMatch
        if close.waitForExistence(timeout: 3) { close.tap() }
    }

    /// The heads and switches scroll with the content. Changing tabs, choosing
    /// days and scrolling over and over must not bring the app down.
    @MainActor
    func testScrollingHeadsSurviveTabsAndDays() throws {
        let app = launch()
        let tabs = app.tabBars.buttons
        for round in 1...3 {
            for tab in ["Übersicht", "Buchungen", "Budgets", "Planen", "Übersicht"] {
                tap(tabs[tab], app, "\(tab) \(round)")
                app.swipeUp()
                app.swipeDown()
            }
            chooseDay(app)
            app.swipeUp()
            for tab in ["Budgets", "Übersicht", "Planen", "Buchungen"] {
                tap(tabs[tab], app, "Tag \(tab) \(round)")
                app.swipeUp()
            }
            // The switch has scrolled away with the list: back to the top.
            tap(tabs["Planen"], app, "Planen oben \(round)")
            app.swipeDown()
            app.swipeDown()
            app.openPlan(round.isMultiple(of: 2) ? "Sparen" : "Fixkosten")
            app.swipeUp()
            tap(tabs["Buchungen"], app, "zurück \(round)")
            app.swipeDown()
            app.swipeDown()
            closeSearch(app)
            wholeMonth(app)
            XCTAssertEqual(app.state, .runningForeground)
        }
        shot(app, "nach-den-runden")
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
                 transactions: "Transactions")
    }

    @MainActor
    private func pictures(_ app: XCUIApplication, _ name: String, transactions: String = "Buchungen") {
        Thread.sleep(forTimeInterval: 1)
        shot(app, "\(name)-1-monat")
        tap(app.navigationBars.buttons["month-button"], app, "Monatsknopf")
        Thread.sleep(forTimeInterval: 1)
        shot(app, "\(name)-2-raster")
        tap(app.buttons["month-grid-current"], app, "Aktueller Monat")
        chooseDay(app, transactions: transactions)
        Thread.sleep(forTimeInterval: 1)
        shot(app, "\(name)-3-buchungen-tag")
        app.terminate()
    }
}
