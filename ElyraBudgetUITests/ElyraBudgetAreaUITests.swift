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
        openAreaMenu(app, selected: "Haushalt")
        tap(app.buttons["Einstellungen"].firstMatch, app, "Einstellungen")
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

    /// The area menu is labelled with the selected area.
    @MainActor
    private func openAreaMenu(_ app: XCUIApplication, selected: String) {
        tap(app.buttons[selected].firstMatch, app, "Bereichsmenü \(selected)")
    }

    @MainActor
    private func addArea(_ app: XCUIApplication, name: String, selected: String) {
        openAreaMenu(app, selected: selected)
        tap(app.buttons["Neuen Bereich hinzufügen"], app, "Neuer Bereich")
        let field = app.textFields["Bezeichnung"]
        tap(field, app, "Bezeichnung")
        field.typeText(name)
        tap(app.navigationBars.buttons["Speichern"], app, "Speichern")
    }

    @MainActor
    func testQuickActionsWorkRightAfterStart() throws {
        for (action, title) in [("Neue Fixkosten", "Fixkosten"), ("Neues Sparziel", "Sparziel"), ("Neue freie Rücklage", "Rücklage")] {
            let app = launch()
            tap(app.buttons["Schnellaktionen"], app, "Schnellaktionen")
            tap(app.buttons[action], app, action)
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
        tap(app.buttons["Schnellaktionen"], app, "Schnellaktionen")
        tap(app.buttons["Neue Buchung"], app, "Neue Buchung")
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
        tap(app.buttons["Haushalt"], app, "Haushalt wählen")

        tap(app.tabBars.buttons["Buchungen"], app, "Buchungen")
        tap(app.staticTexts["Kino"].firstMatch, app, "Kino")
        app.swipeUp()
        tap(app.buttons["Foto oder PDF hinzufügen"], app, "Beleg hinzufügen")
        tap(app.buttons["Galerie"], app, "Galerie")
        // The photo picker runs in another process: tap by position.
        sleep(4)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.16, dy: 0.46)).tap()
        XCTAssertTrue(text(app, "Beleg-").waitForExistence(timeout: 15), "Beleg nicht angehängt")

        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Beleg-'")).firstMatch, app, "Beleg ansehen")
        tap(app.navigationBars["Beleg"].buttons["Fertig"], app, "Beleg schließen")

        app.swipeDown()
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Budgetbereich'")).firstMatch, app, "Bereich")
        tap(app.buttons["Ferien"], app, "Ferien")
        tap(app.navigationBars.buttons["Speichern"], app, "Speichern")
        let confirm = app.alerts.buttons["Verschieben"]
        if confirm.waitForExistence(timeout: 2) { confirm.tap() }

        XCTAssertTrue(app.navigationBars["Buchung"].waitForNonExistence(timeout: 8))
        openAreaMenu(app, selected: "Haushalt")
        tap(app.buttons["Ferien"], app, "Ferien wählen")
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
        tap(app.cells.buttons["Ferien"].firstMatch, app, "Zeile Ferien")
        for _ in 0..<4 { app.swipeUp() }
        tap(app.buttons["Archivieren"], app, "Archivieren")
        tap(app.buttons["Wiederherstellen"], app, "Wiederherstellen")
        XCTAssertTrue(app.buttons["Wiederherstellen"].waitForNonExistence(timeout: 8), "Wiederherstellen wirkt nicht")

        // Delete it from its page.
        tap(app.cells.buttons["Ferien"].firstMatch, app, "Zeile Ferien erneut")
        for _ in 0..<4 { app.swipeUp() }
        tap(app.buttons["Von diesem Gerät löschen"], app, "Löschen")
        tap(app.alerts.buttons["Löschen"], app, "Löschen bestätigen")
        XCTAssertTrue(app.cells.buttons["Ferien"].firstMatch.waitForNonExistence(timeout: 8))
        tap(app.navigationBars.buttons["Fertig"], app, "Fertig")
        XCTAssertTrue(app.buttons["Haushalt"].firstMatch.waitForExistence(timeout: 5))
        shot(app, "nach-loeschen")
    }

    @MainActor
    func testDeletingTheShownAreaFromTheOverview() throws {
        let app = launch()
        addArea(app, name: "Ferien", selected: "Haushalt")
        openAreaMenu(app, selected: "Ferien")
        tap(app.buttons["„Ferien“ bearbeiten"], app, "Bearbeiten")
        for _ in 0..<4 { app.swipeUp() }
        tap(app.buttons["Von diesem Gerät löschen"], app, "Löschen")
        tap(app.alerts.buttons["Löschen"], app, "Löschen bestätigen")
        XCTAssertTrue(app.buttons["Haushalt"].firstMatch.waitForExistence(timeout: 8), "Kein Bereich ausgewählt")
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
        XCTAssertTrue(app.staticTexts["Persönlich"].exists, "Kein Bereich ausgewählt")
        XCTAssertFalse(app.staticTexts["Bereich auswählen"].exists)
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

        openAreaMenu(app, selected: "Haushalt")
        tap(app.buttons["Einstellungen"], app, "Einstellungen")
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
}
