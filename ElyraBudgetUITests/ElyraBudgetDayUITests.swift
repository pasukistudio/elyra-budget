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
        // Says that budgets stay with the whole month.
        XCTAssertTrue(app.descendants(matching: .any)["whole-month-hint"].waitForExistence(timeout: 5))
        tap(app.tabBars.buttons["Buchungen"], app, "Buchungen")

        // The chosen day is the period, not a filter.
        XCTAssertTrue(app.buttons["Alle"].isSelected)
        XCTAssertTrue(app.buttons["transactions-add-on-day"].waitForExistence(timeout: 5))

        // Pulling the list down opens the search. It spans all months: with a
        // term there is no strip above it.
        let search = app.searchFields.firstMatch
        app.swipeDown()
        tap(search, app, "Suche")
        search.typeText("a")
        XCTAssertTrue(app.buttons.matching(identifier: "day-cell").firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["transactions-add-on-day"].exists)
        // The keyboard would cover the tab bar.
        search.typeText("\n")
        tap(app.tabBars.buttons["Übersicht"], app, "Übersicht")
        XCTAssertTrue(app.buttons.matching(identifier: "day-cell").firstMatch.waitForExistence(timeout: 8))
        tap(app.tabBars.buttons["Buchungen"], app, "Buchungen")
        closeSearch(app)
        XCTAssertTrue(app.buttons.matching(identifier: "day-cell").firstMatch.waitForExistence(timeout: 8))

        tap(app.buttons["Ganzer Monat"], app, "Ganzer Monat")
        XCTAssertTrue(app.buttons["Monat auswählen"].waitForExistence(timeout: 8))
        tap(app.tabBars.buttons["Übersicht"], app, "Übersicht")
        XCTAssertTrue(app.buttons["overview-statistics"].waitForExistence(timeout: 8)
            || app.buttons["Monat auswählen"].exists)
    }

    /// The button beside the search field, if the search is still open.
    @MainActor
    private func closeSearch(_ app: XCUIApplication) {
        let close = app.buttons.matching(
            NSPredicate(format: "label IN {'Abbrechen', 'Schließen', 'Cancel', 'Close', 'close'}")
        ).firstMatch
        if close.waitForExistence(timeout: 3) { close.tap() }
    }

    /// The strips and switches scroll with the content. Changing tabs, choosing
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
            for tab in ["Buchungen", "Budgets", "Übersicht", "Planen", "Buchungen"] {
                tap(tabs[tab], app, "Tag \(tab) \(round)")
                app.swipeUp()
            }
            // The switch has scrolled away with the list: back to the top.
            tap(tabs["Planen"], app, "Planen oben \(round)")
            app.swipeDown()
            app.swipeDown()
            app.openPlan(round.isMultiple(of: 2) ? "Sparen" : "Fixkosten")
            app.swipeUp()
            tap(tabs["Übersicht"], app, "zurück \(round)")
            app.swipeDown()
            app.swipeDown()
            let cells = app.buttons.matching(identifier: "day-cell")
            XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 8))
            cells.element(boundBy: round % 7).tap()
            tap(tabs["Buchungen"], app, "Buchungen nach Wochentag \(round)")
            app.swipeDown()
            closeSearch(app)
            tap(app.buttons["Ganzer Monat"], app, "Ganzer Monat \(round)")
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
