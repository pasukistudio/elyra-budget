import XCTest

/// Drives the write paths through the real UI. Data is kept in memory.
final class ElyraBudgetFlowUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-ui-testing-skip-onboarding"]
        app.launchEnvironment["ELYRA_BUDGET_USE_CLOUDKIT"] = "NO"
        app.launch()
        return app
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func require(_ element: XCUIElement, _ app: XCUIApplication, _ what: String) {
        if !element.waitForExistence(timeout: 8) {
            attach(app, "failure")
            print(app.debugDescription)
            XCTFail("Nicht gefunden: \(what)")
        }
    }

    @MainActor
    private func tap(_ element: XCUIElement, _ app: XCUIApplication, _ what: String) {
        require(element, app, what)
        element.tap()
    }

    @MainActor
    private func text(_ app: XCUIApplication, containing value: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", value))
            .firstMatch
    }

    @MainActor
    func testCreateEditAndDeleteTransaction() throws {
        let app = launch()
        tap(app.tabBars.buttons["Buchungen"], app, "Tab Buchungen")
        tap(app.buttons["Buchungsaktionen"], app, "Buchungsaktionen")
        tap(app.buttons["Neue Buchung"], app, "Neue Buchung")

        require(app.navigationBars.buttons["Speichern"], app, "Editor")
        attach(app, "transaction-editor")
        tap(app.textFields.element(boundBy: 0), app, "Betragsfeld")
        app.typeText("12")
        let title = app.textFields.element(boundBy: 1)
        tap(title, app, "Titelfeld")
        title.typeText("Testkauf")
        tap(app.navigationBars.buttons["Speichern"], app, "Speichern")

        require(text(app, containing: "Testkauf"), app, "neue Buchung in der Liste")
        require(text(app, containing: "12,00"), app, "Betrag 12,00")
        attach(app, "transaction-created")

        text(app, containing: "Testkauf").tap()
        let editTitle = app.textFields.element(boundBy: 1)
        tap(editTitle, app, "Titelfeld beim Bearbeiten")
        editTitle.typeText(" neu")
        tap(app.navigationBars.buttons["Speichern"], app, "Speichern")
        require(text(app, containing: "neu"), app, "geänderter Titel")

        text(app, containing: "Testkauf").swipeLeft()
        tap(app.buttons["Löschen"].firstMatch, app, "Löschen (Wischen)")
        let confirm = app.alerts.buttons["Löschen"].firstMatch
        if confirm.waitForExistence(timeout: 2) {
            confirm.tap()
        } else if app.buttons["Löschen"].firstMatch.waitForExistence(timeout: 1) {
            app.buttons["Löschen"].firstMatch.tap()
        }
        XCTAssertTrue(text(app, containing: "Testkauf").waitForNonExistence(timeout: 8))
        attach(app, "transaction-deleted")
    }

    @MainActor
    func testSavingsGoalDepositAndDeletion() throws {
        let app = launch()
        tap(app.tabBars.buttons["Sparen"], app, "Tab Sparen")
        tap(app.buttons["Sparaktionen"], app, "Sparaktionen")
        tap(app.buttons["Neues Sparziel"], app, "Neues Sparziel")

        let name = app.textFields["Bezeichnung"]
        tap(name, app, "Bezeichnung")
        name.typeText("Testziel")
        let amount = app.textFields.element(boundBy: 1)
        tap(amount, app, "Zielbetrag")
        amount.typeText("500")
        attach(app, "savings-editor")
        tap(app.navigationBars.buttons["Speichern"], app, "Speichern")

        require(text(app, containing: "Testziel"), app, "neues Sparziel")
        attach(app, "savings-created")

        text(app, containing: "Testziel").tap()
        require(app.navigationBars.firstMatch, app, "Detailansicht")
        attach(app, "savings-detail")
        // The deposit action sits in the menu of the detail view.
        tap(app.navigationBars["Testziel"].buttons.element(boundBy: 1), app, "Menü der Detailansicht")
        tap(app.buttons["Einzahlen"].firstMatch, app, "Einzahlen")
        tap(app.textFields.element(boundBy: 0), app, "Betrag der Einzahlung")
        app.typeText("50")
        tap(app.navigationBars.buttons["Speichern"], app, "Einzahlung speichern")
        require(text(app, containing: "50,00"), app, "Einzahlung 50,00")
        attach(app, "savings-deposit")

        // The deposit must also exist as a transaction.
        tap(app.tabBars.buttons["Buchungen"], app, "Tab Buchungen")
        require(text(app, containing: "Testziel"), app, "verknüpfte Buchung")
        attach(app, "savings-linked-transaction")

        tap(app.tabBars.buttons["Sparen"], app, "Tab Sparen")
        text(app, containing: "Testziel").press(forDuration: 1.2)
        tap(app.buttons["Löschen"].firstMatch, app, "Löschen (Kontextmenü)")
        let confirm = app.buttons["Löschen"].firstMatch
        if confirm.waitForExistence(timeout: 3) { confirm.tap() }
        XCTAssertTrue(text(app, containing: "Testziel").waitForNonExistence(timeout: 8))

        // Deleting the goal keeps the transaction in the history.
        tap(app.tabBars.buttons["Buchungen"], app, "Tab Buchungen")
        require(text(app, containing: "Testziel"), app, "Buchung nach dem Löschen")
        attach(app, "savings-after-delete")
    }

    @MainActor
    func testCreateAndDeleteFixedCost() throws {
        let app = launch()
        tap(app.tabBars.buttons["Fixkosten"], app, "Tab Fixkosten")
        tap(
            app.buttons["Fixkosten hinzufügen"].firstMatch,
            app, "Fixkosten hinzufügen"
        )
        let name = app.textFields["Bezeichnung"]
        tap(name, app, "Bezeichnung")
        name.typeText("Testmiete")
        let amount = app.textFields.matching(NSPredicate(format: "placeholderValue != 'Bezeichnung'")).firstMatch
        tap(amount, app, "Betrag")
        app.typeText("850")
        attach(app, "fixedcost-editor")
        tap(app.navigationBars.buttons["Speichern"], app, "Speichern")

        require(text(app, containing: "Testmiete"), app, "neue Fixkoste")
        attach(app, "fixedcost-created")

        app.cells.containing(NSPredicate(format: "label CONTAINS 'Testmiete'")).firstMatch.swipeLeft()
        tap(app.buttons["Löschen"].firstMatch, app, "Löschen (Wischen)")
        let confirm = app.buttons["Löschen"].firstMatch
        if confirm.waitForExistence(timeout: 3) { confirm.tap() }
        XCTAssertTrue(text(app, containing: "Testmiete").waitForNonExistence(timeout: 8))
        attach(app, "fixedcost-deleted")
    }

    @MainActor
    private func replaceText(in field: XCUIElement, with value: String) {
        // Tap at the trailing edge so the cursor sits behind the last digit.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12))
        field.typeText(value)
    }

    @MainActor
    func testEditingLinkedDepositUpdatesSavingsGoal() throws {
        let app = launch()
        tap(app.tabBars.buttons["Sparen"], app, "Tab Sparen")
        tap(app.buttons["Sparaktionen"], app, "Sparaktionen")
        tap(app.buttons["Neues Sparziel"], app, "Neues Sparziel")
        let name = app.textFields["Bezeichnung"]
        tap(name, app, "Bezeichnung")
        name.typeText("Linkziel")
        let target = app.textFields.element(boundBy: 1)
        tap(target, app, "Zielbetrag")
        target.typeText("500")
        tap(app.navigationBars.buttons["Speichern"], app, "Speichern")

        tap(app.buttons["Einzahlen"].firstMatch, app, "Einzahlen in der Liste")
        tap(app.textFields.element(boundBy: 0), app, "Betrag")
        app.typeText("50")
        tap(app.navigationBars.buttons["Speichern"], app, "Einzahlung speichern")
        require(text(app, containing: "50,00"), app, "Einzahlung 50,00")

        tap(app.tabBars.buttons["Buchungen"], app, "Tab Buchungen")
        tap(text(app, containing: "Linkziel"), app, "verknüpfte Buchung")
        require(app.navigationBars.buttons["Speichern"], app, "Editor")
        replaceText(in: app.textFields.element(boundBy: 0), with: "70")
        attach(app, "linked-edit")
        tap(app.navigationBars.buttons["Speichern"], app, "Speichern")
        require(text(app, containing: "70,00"), app, "Buchung 70,00")

        tap(app.tabBars.buttons["Sparen"], app, "Tab Sparen")
        require(text(app, containing: "70,00"), app, "Sparstand 70,00")
        attach(app, "linked-savings")
    }

    @MainActor
    func testManualFixedCostBooking() throws {
        let app = launch()
        tap(app.tabBars.buttons["Fixkosten"], app, "Tab Fixkosten")
        tap(app.buttons["Fixkosten hinzufügen"].firstMatch, app, "Fixkosten hinzufügen")
        let name = app.textFields["Bezeichnung"]
        tap(name, app, "Bezeichnung")
        name.typeText("Handbuchung")
        let amount = app.textFields.matching(NSPredicate(format: "placeholderValue != 'Bezeichnung'")).firstMatch
        tap(amount, app, "Betrag")
        app.typeText("40")
        // Scrolling also dismisses the keyboard that covers the switch.
        app.swipeUp()
        app.swipeUp()
        let automatic = app.switches["Automatisch buchen"]
        require(automatic, app, "Schalter Automatisch buchen")
        automatic.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(automatic.value as? String, "0", "Automatisch buchen ist noch an")
        attach(app, "manual-editor")
        tap(app.navigationBars.buttons["Speichern"], app, "Speichern")

        // The reminder option asks for notification permission.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons.matching(NSPredicate(format: "label IN {'Erlauben', 'Allow'}")).firstMatch
        if allow.waitForExistence(timeout: 3) { allow.tap() }

        attach(app, "manual-pending")
        tap(app.buttons["Jetzt buchen"], app, "Jetzt buchen")
        XCTAssertTrue(app.buttons["Jetzt buchen"].waitForNonExistence(timeout: 8))

        tap(app.tabBars.buttons["Buchungen"], app, "Tab Buchungen")
        require(text(app, containing: "Handbuchung"), app, "gebuchte Fixkoste")
        attach(app, "manual-booked")
    }

    @MainActor
    func testRoundUpCreatesReserve() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-ui-testing-skip-onboarding", "-elyraBudget.debug.proEnabled", "YES"]
        app.launchEnvironment["ELYRA_BUDGET_USE_CLOUDKIT"] = "NO"
        app.launch()

        require(app.tabBars.buttons["Buchungen"], app, "App gestartet")
        tap(app.buttons["Bereich auswählen"].firstMatch, app, "Bereichsmenü")
        tap(app.buttons["Neuen Bereich hinzufügen"], app, "Neuen Bereich hinzufügen")
        let name = app.textFields.element(boundBy: 0)
        tap(name, app, "Name")
        name.typeText("Rundung")
        let toggle = app.switches["Buchungen aufrunden"]
        // The switch sits below the icon and color pickers.
        for _ in 0..<6 where !toggle.exists || !toggle.isHittable {
            app.swipeUp()
        }
        require(toggle, app, "Schalter Aufrunden")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        tap(app.buttons["Aufrundung aktivieren"], app, "Aufrundung aktivieren")
        tap(app.navigationBars.buttons["Speichern"], app, "Bereich speichern")
        attach(app, "roundup-group")

        // The new area is selected right away, so the booking below uses it.

        tap(app.tabBars.buttons["Buchungen"], app, "Tab Buchungen")
        tap(app.buttons["Buchungsaktionen"], app, "Buchungsaktionen")
        tap(app.buttons["Neue Buchung"], app, "Neue Buchung")
        tap(app.textFields.element(boundBy: 0), app, "Betrag")
        app.typeText("12,40")
        let title = app.textFields.element(boundBy: 1)
        tap(title, app, "Titel")
        title.typeText("Runden")
        tap(app.navigationBars.buttons["Speichern"], app, "Speichern")
        require(text(app, containing: "13,00"), app, "aufgerundeter Betrag 13,00")
        attach(app, "roundup-transaction")

        tap(app.tabBars.buttons["Sparen"], app, "Tab Sparen")
        require(text(app, containing: "0,60"), app, "Rücklage 0,60")
        attach(app, "roundup-reserve")
    }

    @MainActor
    func testAccountScreenOffersAppleAndEmail() throws {
        let app = launch()
        tap(app.buttons["Bereich auswählen"].firstMatch, app, "Bereichsmenü")
        tap(app.buttons["Einstellungen"].firstMatch, app, "Einstellungen")
        let account = app.buttons["Konto (Test)"]
        for _ in 0..<8 where !account.exists || !account.isHittable {
            app.swipeUp()
        }
        tap(account, app, "Konto (Test)")
        require(app.textFields["E-Mail-Adresse"], app, "E-Mail-Feld")
        require(app.buttons["Code senden"], app, "Code senden")
        attach(app, "account-screen")
    }

    /// Page at start, hint on the overview, then the assistant up to sign-in.
    @MainActor
    func testSwitchAnnouncementLeadsToTheAssistant() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-ui-testing-skip-onboarding",
            "-elyraBudget.debug.migrationStage", "transition",
            "-elyraBudget.migration.introSeen", "NO",
            // The switch is only offered to someone who has data.
            "-elyraBudget.demoData", "YES"
        ]
        app.launchEnvironment["ELYRA_BUDGET_USE_CLOUDKIT"] = "NO"
        app.launch()

        // The monthly budget question may come first.
        let later = app.navigationBars.buttons["Später"]
        if later.waitForExistence(timeout: 5) { later.tap() }

        let page = text(app, containing: "Der Abgleich zieht um")
        require(page, app, "switch page at start")
        attach(app, "switch-page")
        tap(app.buttons["Später"], app, "postpone")

        let hint = app.buttons["Jetzt auf das neue Konto umstellen"]
        require(hint, app, "switch hint on the overview")
        attach(app, "switch-hint")
        tap(hint, app, "switch hint")
        require(app.navigationBars["Umstellung"], app, "assistant")
        attach(app, "switch-intro")
        tap(app.buttons["Los geht's"], app, "start")
        require(text(app, containing: "Ich wurde eingeladen"), app, "situations")
        attach(app, "switch-situation")
        tap(app.buttons["Weiter"], app, "next")
        require(text(app, containing: "Daraus entsteht dein Konto"), app, "sign-in step")
        attach(app, "switch-sign-in")
    }

    @MainActor
    func testFreeUsersSeeAPreviewAndAComparison() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-ui-testing-skip-onboarding", "-elyraBudget.debug.showFreeVersion", "YES"]
        app.launchEnvironment["ELYRA_BUDGET_USE_CLOUDKIT"] = "NO"
        app.launch()

        tap(app.tabBars.buttons["Sparen"], app, "Tab Sparen")
        tap(app.buttons["Sparaktionen"], app, "Sparaktionen")
        tap(app.buttons["Neues Sparziel"], app, "Neues Sparziel")
        let name = app.textFields["Bezeichnung"]
        tap(name, app, "Bezeichnung")
        name.typeText("Vorschau")
        let amount = app.textFields.element(boundBy: 1)
        tap(amount, app, "Zielbetrag")
        amount.typeText("500")
        tap(app.navigationBars.buttons["Speichern"], app, "Speichern")
        tap(text(app, containing: "Vorschau"), app, "Sparziel öffnen")
        require(app.buttons["Mit Pro ansehen"], app, "Vorschau statt Sperre")
        attach(app, "pro-teaser")

        app.buttons["Mit Pro ansehen"].tap()
        require(text(app, containing: "Haushalt teilen"), app, "Vergleich Frei und Pro")
        attach(app, "pro-paywall")
    }
}
