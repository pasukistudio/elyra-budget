import XCTest

/// Plays through quick actions, areas and moving bookings, with example data
/// in memory.
final class ElyraBudgetAreaUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication.germanApp()
        app.launchArguments += ["-ui-testing-skip-onboarding", "-elyraBudget.demoData", "YES"]
        app.launchEnvironment["ELYRA_BUDGET_USE_CLOUDKIT"] = "NO"
        app.launch()
        let later = app.navigationBars.buttons["Später"]
        if later.waitForExistence(timeout: 3) { later.tap() }
        return app
    }

    @MainActor
    func testSignedOutAfterTheSwitchLeadsToSignIn() {
        let app = XCUIApplication.germanApp()
        app.launchArguments += [
            "-ui-testing-skip-onboarding", "-elyraBudget.demoData", "YES",
            "-elyraBudget.migration.completed", "YES", "-elyraBudget.migration.iCloudEnded", "YES"
        ]
        app.launchEnvironment["ELYRA_BUDGET_USE_CLOUDKIT"] = "NO"
        app.launch()
        let later = app.navigationBars.buttons["Später"]
        if later.waitForExistence(timeout: 3) { later.tap() }

        // Signed out again: the settings say so, and the account page explains.
        tap(app.settingsButton, app, "Einstellungen")
        let account = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Abgemeldet – kein Abgleich'")).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 8))
        shot(app, "abgemeldet-einstellungen")
        account.tap()
        XCTAssertTrue(text(app, "Du bist abgemeldet").waitForExistence(timeout: 8))
        shot(app, "abgemeldet-konto")
    }

    @MainActor
    private func tap(_ element: XCUIElement, _ app: XCUIApplication, _ what: String) {
        if !element.waitForExistence(timeout: 8) {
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

    @MainActor
    private func text(_ app: XCUIApplication, _ value: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", value))
            .firstMatch
    }

    /// Its wording depends on what the account knows about the area.
    @MainActor
    private func deleteAreaButton(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label IN {'Bereich löschen', 'Von diesem Gerät löschen'}")).firstMatch
    }

    /// The area menu is labelled with the selected area.
    @MainActor
    private func openAreaMenu(_ app: XCUIApplication, selected: String) {
        tap(app.areaButton(selected), app, "Bereichsmenü \(selected)")
    }

    @MainActor
    private func addArea(_ app: XCUIApplication, name: String, selected: String) {
        openAreaMenu(app, selected: selected)
        tap(app.buttons["Neuen Bereich hinzufügen"], app, "Neuer Bereich")
        let field = app.textFields["Name"]
        tap(field, app, "Name")
        field.typeText(name)
        tap(app.navigationBars.buttons["Speichern"], app, "Speichern")
    }

    @MainActor
    func testQuickActionsWorkRightAfterStart() throws {
        for (action, title) in [("fixedCost", "Fixkosten"), ("savingsGoal", "Sparziel"), ("reserve", "Rücklage"), ("budget", "Neues Budget")] {
            let app = launch()
            tap(app.captureTab, app, "Erfassen")
            tap(app.captureTile(action), app, action)
            if !app.navigationBars[title].waitForExistence(timeout: 8) {
                shot(app, action)
                XCTFail("\(action) öffnet nichts")
            }
            app.terminate()
        }
    }

    @MainActor
    func testNewBookingStartsWithTheAmountAndSaysWhatIsMissing() throws {
        let app = launch()
        tap(app.captureTab, app, "Erfassen")
        tap(app.captureTile("expense"), app, "Ausgabe")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "Zahlenfeld ist nicht offen")
        XCTAssertTrue(text(app, "Betrag und Beschreibung").exists)
        app.typeText("7")
        XCTAssertTrue(text(app, "fehlt noch: Beschreibung").waitForExistence(timeout: 3))
        shot(app, "neue-buchung")
    }

    @MainActor
    func testMoveABookingWithAReceiptToANewArea() throws {
        let app = launch()
        addArea(app, name: "Ferien", selected: "Haushalt")
        openAreaMenu(app, selected: "Ferien")
        tap(app.areaItem("Haushalt"), app, "Haushalt wählen")

        tap(app.tabBars.buttons["Buchungen"], app, "Buchungen")
        tap(app.staticTexts["Kino"].firstMatch, app, "Kino")
        app.swipeUp()
        tap(app.buttons["Foto oder PDF hinzufügen"], app, "Beleg hinzufügen")
        tap(app.buttons["Galerie"], app, "Galerie")
        // The photo picker runs in another process: tap by position. It can
        // take a while to load on a fresh simulator.
        sleep(15)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.16, dy: 0.46)).tap()
        XCTAssertTrue(text(app, "Beleg-").waitForExistence(timeout: 15), "Beleg nicht angehängt")

        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Beleg-'")).firstMatch, app, "Beleg ansehen")
        tap(app.navigationBars["Beleg"].buttons["Fertig"], app, "Beleg schließen")

        app.swipeDown()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Bereich ' AND NOT label CONTAINS 'Währung'")).firstMatch, app, "Bereich")
        tap(app.buttons["Ferien"], app, "Ferien")
        tap(app.navigationBars.buttons["Speichern"], app, "Speichern")
        let confirm = app.alerts.buttons["Verschieben"]
        if confirm.waitForExistence(timeout: 2) { confirm.tap() }

        XCTAssertTrue(app.navigationBars["Buchung"].waitForNonExistence(timeout: 8))
        openAreaMenu(app, selected: "Haushalt")
        tap(app.areaItem("Ferien"), app, "Ferien wählen")
        tap(app.staticTexts["Kino"].firstMatch, app, "Kino in Ferien")
        app.swipeUp()
        XCTAssertTrue(text(app, "Beleg-").waitForExistence(timeout: 5), "Beleg nach dem Verschieben weg")
        shot(app, "verschoben")
    }

    @MainActor
    func testAreaPageArchivesRestoresReordersAndDeletes() throws {
        let app = launch()
        addArea(app, name: "Ferien", selected: "Haushalt")
        openAreaMenu(app, selected: "Ferien")
        tap(app.buttons["Bereiche verwalten"], app, "Verwalten")

        // Reorder mode and back.
        tap(app.navigationBars.buttons["Reihenfolge"], app, "Reihenfolge")
        shot(app, "reihenfolge")
        XCTAssertFalse(app.navigationBars.buttons["Reihenfolge"].exists)
        tap(app.navigationBars.buttons["Fertig"], app, "Sortieren beenden")
        XCTAssertTrue(app.navigationBars.buttons["Reihenfolge"].waitForExistence(timeout: 5))

        // Archive the selected area from its page.
        tap(app.buttons["area-Ferien"], app, "Zeile Ferien")
        for _ in 0..<4 { app.swipeUp() }
        tap(app.buttons["Archivieren"], app, "Archivieren")
        tap(app.buttons["Archivierte Bereiche"], app, "Archivierte Bereiche")
        tap(app.buttons["Wiederherstellen"], app, "Wiederherstellen")
        XCTAssertTrue(app.buttons["Wiederherstellen"].waitForNonExistence(timeout: 8), "Wiederherstellen wirkt nicht")

        // Delete it from its page.
        tap(app.navigationBars["Archivierte Bereiche"].buttons.element(boundBy: 0), app, "Zurück zu den Bereichen")
        tap(app.buttons["area-Ferien"], app, "Zeile Ferien erneut")
        for _ in 0..<4 { app.swipeUp() }
        tap(deleteAreaButton(app), app, "Bereich löschen")
        tap(app.alerts.buttons["Löschen"], app, "Löschen bestätigen")
        XCTAssertTrue(app.cells.buttons["Ferien"].firstMatch.waitForNonExistence(timeout: 8))
        tap(app.navigationBars.buttons["Fertig"], app, "Fertig")
        XCTAssertTrue(app.areaButton("Haushalt").waitForExistence(timeout: 5))
        shot(app, "nach-loeschen")
    }

    @MainActor
    func testDeletingTheShownAreaFromTheOverview() throws {
        let app = launch()
        addArea(app, name: "Ferien", selected: "Haushalt")
        openAreaMenu(app, selected: "Ferien")
        tap(app.buttons["„Ferien“ bearbeiten"], app, "Bearbeiten")
        for _ in 0..<4 { app.swipeUp() }
        tap(deleteAreaButton(app), app, "Bereich löschen")
        tap(app.alerts.buttons["Löschen"], app, "Löschen bestätigen")
        XCTAssertTrue(app.areaButton("Haushalt").waitForExistence(timeout: 8), "Kein Bereich ausgewählt")
        shot(app, "zurueck-auf-haushalt")
    }

    @MainActor
    func testOnboardingLeadsToTheOverview() throws {
        let app = XCUIApplication.germanApp()
        app.launchEnvironment["ELYRA_BUDGET_USE_CLOUDKIT"] = "NO"
        app.launch()
        let next = app.buttons["Weiter"]
        XCTAssertTrue(next.waitForExistence(timeout: 20))
        // The name is optional.
        XCTAssertTrue(next.isEnabled)
        var page = 1
        while next.exists, page <= 12 {
            shot(app, "einfuehrung-\(page)")
            next.tap()
            page += 1
            sleep(1)
        }
        shot(app, "einfuehrung-ende")
        XCTAssertTrue(text(app, "Ohne Konto bleibt alles auf diesem Gerät").exists, "Hinweis zum Konto fehlt")
        tap(app.buttons["Los geht's"], app, "Los geht's")
        XCTAssertTrue(app.tabBars.buttons["Übersicht"].waitForExistence(timeout: 10))
        sleep(2)
        shot(app, "nach-einfuehrung")
        XCTAssertTrue(app.areaButton("Persönlich").exists, "Kein Bereich ausgewählt")
        XCTAssertFalse(app.buttons["Bereich wählen"].exists)
        // The example booking is only added on request.
        XCTAssertFalse(app.staticTexts["Supermarkt"].exists)
        XCTAssertEqual(page, 4, "Die Einführung hat vier Seiten")
        // A new user gets no list of changes, also not after a restart.
        app.terminate()
        app.launch()
        XCTAssertFalse(app.navigationBars["Neu in Elyra Budget"].waitForExistence(timeout: 6))
    }

    @MainActor
    func testWhatsNewShowsOnceAndStaysAvailableInSettings() throws {
        let app = launch()
        app.terminate()
        app.launchArguments += ["-ui-testing-whats-new"]
        app.launch()
        let page = app.navigationBars["Neu in Elyra Budget"]
        // The monthly budget question may come first.
        let later = app.navigationBars.buttons["Später"]
        if later.waitForExistence(timeout: 3) { later.tap() }
        XCTAssertTrue(page.waitForExistence(timeout: 8))
        shot(app, "neu")
        tap(app.buttons["Weiter"], app, "Weiter")
        XCTAssertTrue(page.waitForNonExistence(timeout: 5))

        tap(app.settingsButton, app, "Einstellungen")
        for _ in 0..<3 { app.swipeUp() }
        tap(app.buttons["Was ist neu"], app, "Was ist neu")
        XCTAssertTrue(page.waitForExistence(timeout: 5))
    }

    @MainActor
    func testBudgetCanBeEditedFromItsPage() throws {
        let app = launch()
        shot(app, "status")
        tap(app.tabBars.buttons["Budgets"], app, "Budgets")
        tap(app.staticTexts["Wohnen"].firstMatch, app, "Wohnen")
        shot(app, "budgetseite")
        tap(app.buttons["Budget bearbeiten"], app, "Bearbeiten")
        XCTAssertTrue(app.navigationBars.buttons["Speichern"].waitForExistence(timeout: 5))
        shot(app, "budget-editor")
        app.navigationBars.buttons["Abbrechen"].tap()
        XCTAssertTrue(app.buttons["Budget bearbeiten"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testOverviewRowOpensTheBooking() throws {
        let app = launch()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Miete' OR label CONTAINS 'Kino' OR label CONTAINS 'Wochen' OR label CONTAINS 'Café'")).firstMatch
        tap(row, app, "Buchungszeile")
        XCTAssertTrue(app.navigationBars["Buchung"].waitForExistence(timeout: 5))
    }

    /// The card heads lead on, and a budget row opens its page.
    @MainActor
    func testOverviewHeadsAndBudgetRowsLeadOn() throws {
        let app = launch()
        let overview = app.tabBars.buttons["Übersicht"]

        func open(_ identifier: String) {
            tap(overview, app, "Übersicht")
            let head = app.buttons[identifier]
            for _ in 0..<8 where !head.exists || !head.isHittable { app.swipeUp() }
            tap(head, app, identifier)
        }

        open("overview-fixed-costs")
        XCTAssertTrue(app.segmentedControls.buttons["Fixkosten"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.segmentedControls.buttons["Fixkosten"].isSelected)
        open("overview-budgets")
        XCTAssertTrue(app.tabBars.buttons["Budgets"].isSelected)
        open("overview-transactions")
        XCTAssertTrue(app.tabBars.buttons["Buchungen"].isSelected)
        open("overview-savings")
        XCTAssertTrue(app.segmentedControls.buttons["Sparen"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.segmentedControls.buttons["Sparen"].isSelected)

        tap(overview, app, "Übersicht")
        let row = app.buttons.matching(
            NSPredicate(format: "label CONTAINS ' frei' OR label CONTAINS ' drüber'")
        ).firstMatch
        for _ in 0..<8 where !row.exists || !row.isHittable { app.swipeDown() }
        for _ in 0..<8 where !row.exists || !row.isHittable { app.swipeUp() }
        tap(row, app, "Budgetzeile")
        XCTAssertTrue(app.buttons["Budget bearbeiten"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testOverviewStatisticsCardOpensItsPage() throws {
        let app = XCUIApplication.germanApp()
        app.launchArguments += [
            "-ui-testing-skip-onboarding", "-elyraBudget.demoData", "YES",
            "-elyraBudget.debug.proEnabled", "YES"
        ]
        app.launchEnvironment["ELYRA_BUDGET_USE_CLOUDKIT"] = "NO"
        app.launch()
        let later = app.navigationBars.buttons["Später"]
        if later.waitForExistence(timeout: 3) { later.tap() }

        let card = app.buttons["overview-statistics"]
        for _ in 0..<6 where !card.exists || !card.isHittable { app.swipeUp() }
        tap(card, app, "Statistik-Karte")
        XCTAssertTrue(app.navigationBars["Statistik"].waitForExistence(timeout: 5))
        XCTAssertTrue(text(app, "Übrig geblieben").waitForExistence(timeout: 5))
        shot(app, "statistik-seite")
        app.navigationBars["Statistik"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Übersicht"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testDueFixedCostCanBeBookedFromTheOverview() throws {
        let app = XCUIApplication.germanApp()
        app.launchArguments += [
            "-ui-testing-skip-onboarding", "-elyraBudget.demoData", "YES",
            // Puts this month's fixed costs into this month.
            "-elyraBudget.demoData.wholeMonth", "YES"
        ]
        app.launchEnvironment["ELYRA_BUDGET_USE_CLOUDKIT"] = "NO"
        app.launch()
        let later = app.navigationBars.buttons["Später"]
        if later.waitForExistence(timeout: 3) { later.tap() }

        // Rent is due on the first, so it is open on every day of a month.
        let book = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Miete am ' AND label ENDSWITH ' buchen'")).firstMatch
        tap(book, app, "Miete buchen")
        XCTAssertTrue(book.waitForNonExistence(timeout: 8))
        shot(app, "gebucht-aus-uebersicht")
    }

    @MainActor
    func testBookedFixedCostsCanBeTakenBack() throws {
        let app = XCUIApplication.germanApp()
        app.launchArguments += [
            "-ui-testing-skip-onboarding", "-elyraBudget.demoData", "YES",
            "-elyraBudget.demoData.wholeMonth", "YES",
            "-elyraBudget.debug.undoSeconds", "600"
        ]
        app.launchEnvironment["ELYRA_BUDGET_USE_CLOUDKIT"] = "NO"
        app.launch()
        let later = app.navigationBars.buttons["Später"]
        if later.waitForExistence(timeout: 3) { later.tap() }

        let book = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Miete am ' AND label ENDSWITH ' buchen'")).firstMatch
        let undo = app.buttons["booking-undo"]
        tap(book, app, "Miete buchen")
        XCTAssertTrue(undo.waitForExistence(timeout: 8))
        shot(app, "leiste-uebersicht")

        // The bar goes along to the other tabs, and changing tabs is safe.
        for tab in ["Buchungen", "Budgets", "Planen", "Übersicht"] {
            tap(app.tabBars.buttons[tab], app, tab)
            XCTAssertTrue(undo.waitForExistence(timeout: 8), "Leiste fehlt auf \(tab)")
        }
        tap(undo, app, "Rückgängig")
        XCTAssertTrue(undo.waitForNonExistence(timeout: 8))
        XCTAssertTrue(book.waitForExistence(timeout: 8), "Miete ist nicht wieder fällig")

        app.openPlan("Fixkosten")
        let due = app.buttons.matching(identifier: "fixedcost-book")
        XCTAssertTrue(due.firstMatch.waitForExistence(timeout: 8))
        let open = due.count
        XCTAssertGreaterThan(open, 1)
        shot(app, "vor-alle-buchen")
        tap(app.buttons["Alle zum Fälligkeitstag buchen"], app, "Alle buchen")
        XCTAssertTrue(undo.waitForExistence(timeout: 8))
        XCTAssertTrue(due.firstMatch.waitForNonExistence(timeout: 8))
        shot(app, "leiste-alle")
        tap(undo, app, "Rückgängig")
        XCTAssertTrue(due.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(due.count, open)
        shot(app, "alle-zurueckgenommen")

        // One booking from the list of the fixed costs.
        tap(due.firstMatch, app, "Am … buchen")
        XCTAssertTrue(undo.waitForExistence(timeout: 8))
        shot(app, "leiste-fixkosten")
    }

    /// Everything the old menus offered is still a tap or two away.
    @MainActor
    func testShellKeepsMenusMonthsAndSheetsReachable() throws {
        let app = launch()

        // Months: a cell of the strip, then any month through the picker.
        let previous = Calendar.current.date(byAdding: .month, value: -1, to: .now)!
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "LLLL yyyy"
        let cell = app.buttons[formatter.string(from: previous)]
        tap(cell, app, "Vormonat")
        XCTAssertTrue(cell.isSelected)
        tap(app.buttons["Monat wählen"], app, "Monat wählen")
        XCTAssertTrue(app.navigationBars["Monat wählen"].waitForExistence(timeout: 5))
        tap(app.navigationBars.buttons["Fertig"], app, "Fertig")

        tap(app.tabBars.buttons["Buchungen"], app, "Buchungen")
        tap(app.buttons["Buchungsaktionen"], app, "Buchungsaktionen")
        for action in ["CSV importieren", "CSV exportieren", "PDF exportieren"] {
            XCTAssertTrue(app.buttons[action].waitForExistence(timeout: 3), action)
        }
        app.tap()

        tap(app.tabBars.buttons["Budgets"], app, "Budgets")
        tap(app.buttons["Budgetaktionen"], app, "Budgetaktionen")
        XCTAssertTrue(app.buttons["Budgets verwalten"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Archivierte Budgets"].exists)
        app.tap()

        app.openPlan("Sparen")
        tap(app.buttons["Sparaktionen"], app, "Sparaktionen")
        XCTAssertTrue(app.buttons["Verwalten"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Archiv"].exists)
        app.tap()
        app.openPlan("Fixkosten")
        shot(app, "planen-fixkosten")

        // The plus opens a sheet and leaves the tab where it was.
        tap(app.captureTab, app, "Erfassen")
        shot(app, "erfassen")
        tap(app.navigationBars["Erfassen"].buttons["Abbrechen"], app, "Schließen")
        XCTAssertTrue(app.navigationBars["Planen"].waitForExistence(timeout: 5))

        tap(app.settingsButton, app, "Einstellungen")
        XCTAssertTrue(app.navigationBars["Einstellungen"].waitForExistence(timeout: 5))
        shot(app, "einstellungen")
        // The row carries the number of areas in its label.
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Bereiche verwalten'")).firstMatch.exists)
        let recurring = app.buttons["Wiederkehrende Buchungen"]
        for _ in 0..<4 where !recurring.exists || !recurring.isHittable { app.swipeUp() }
        XCTAssertTrue(recurring.exists, "Wiederkehrende Buchungen fehlen in den Einstellungen")
        tap(app.navigationBars["Einstellungen"].buttons["Fertig"], app, "Fertig")
        XCTAssertTrue(app.navigationBars["Planen"].waitForExistence(timeout: 5))
    }
}
