import XCTest

/// Ways through the frame of the app, shared by the UI tests.
extension XCUIApplication {
    /// The area menu in the header, labelled with name and currency.
    func areaButton(_ name: String) -> XCUIElement {
        buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Bereich \(name),")).firstMatch
    }

    /// An area in the open area menu.
    func areaItem(_ name: String) -> XCUIElement {
        buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(name) · ")).firstMatch
    }

    var settingsButton: XCUIElement {
        navigationBars.buttons["Profil und Einstellungen"].firstMatch
    }

    /// The plus next to the tab bar.
    var captureTab: XCUIElement {
        tabBars.buttons["Erfassen"].firstMatch
    }

    /// A tile of the capture sheet, such as `expense` or `savingsGoal`.
    func captureTile(_ choice: String) -> XCUIElement {
        buttons["capture-\(choice)"]
    }

    /// Opens the plan tab on "Sparen" or "Fixkosten".
    func openPlan(_ section: String) {
        let tab = tabBars.buttons["Planen"]
        _ = tab.waitForExistence(timeout: 8)
        tab.tap()
        let segment = segmentedControls.buttons[section].firstMatch
        _ = segment.waitForExistence(timeout: 8)
        segment.tap()
    }
}
