import XCTest

extension XCUIApplication {
    /// Die UI-Tests suchen Elemente über deutsche Texte, darum startet die App
    /// immer auf Deutsch, egal in welcher Sprache der Simulator läuft.
    static func germanApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        return app
    }
}
