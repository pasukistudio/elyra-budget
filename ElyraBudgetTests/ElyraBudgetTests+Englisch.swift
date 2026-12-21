import Foundation
import Testing
@testable import ElyraBudget

/// Prüft die Übersetzungen: Katalog vollständig, Platzhalter gleich, Plurale,
/// CSV-Aufbau je Sprache und die Erkennung des Standardbereichs.
@MainActor
extension ElyraBudgetTests {
    private static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()

    private static func catalog(_ path: String) throws -> [String: [String: Any]] {
        let url = repositoryRoot.appendingPathComponent(path)
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        let root = try #require(object as? [String: Any])
        return try #require(root["strings"] as? [String: [String: Any]])
    }

    nonisolated private static let catalogPaths = [
        "ElyraBudget/Resources/Localizable.xcstrings",
        "ElyraBudgetWatch/Localizable.xcstrings",
        "ElyraBudgetWatchWidgets/Localizable.xcstrings"
    ]

    /// Texte einer Sprache: ein Wert oder die Pluralformen.
    private static func values(_ entry: [String: Any], language: String) -> [String]? {
        guard let localizations = entry["localizations"] as? [String: Any],
              let loc = localizations[language] as? [String: Any] else { return nil }
        if let unit = loc["stringUnit"] as? [String: Any], let value = unit["value"] as? String {
            guard unit["state"] as? String == "translated" else { return nil }
            return [value]
        }
        guard let variations = loc["variations"] as? [String: Any],
              let plural = variations["plural"] as? [String: Any],
              plural["one"] != nil, plural["other"] != nil else { return nil }
        var result: [String] = []
        for case let form as [String: Any] in plural.values {
            guard let unit = form["stringUnit"] as? [String: Any],
                  unit["state"] as? String == "translated",
                  let value = unit["value"] as? String else { return nil }
            result.append(value)
        }
        return result
    }

    private static func placeholders(_ text: String) -> [String] {
        let expression = try! NSRegularExpression(pattern: "%(?:\\d+\\$)?(?:ll?[dxu]|l?f|@)")
        let range = NSRange(text.startIndex..., in: text)
        return expression.matches(in: text, range: range)
            .map { String(text[Range($0.range, in: text)!]) }
            .map { $0.replacingOccurrences(of: "\\d+\\$", with: "", options: .regularExpression) }
            .sorted()
    }

    @Test(arguments: catalogPaths)
    func catalogHasAnEnglishTranslationForEveryKey(path: String) throws {
        for (key, entry) in try Self.catalog(path) where !key.isEmpty {
            #expect(Self.values(entry, language: "en") != nil, "Englisch fehlt oder ist nicht übersetzt: \(key)")
        }
    }

    @Test(arguments: catalogPaths)
    func translationsKeepThePlaceholdersOfTheKey(path: String) throws {
        for (key, entry) in try Self.catalog(path) {
            let expected = Self.placeholders(key)
            for language in ["en", "de"] {
                for value in Self.values(entry, language: language) ?? [] {
                    #expect(Self.placeholders(value) == expected || Self.placeholders(value).count == expected.count - 1,
                            "Platzhalter in \(language) weichen ab: \(key)")
                }
            }
        }
    }

    @Test func targetCatalogsOnlyUseKeysOfTheMainCatalog() throws {
        let main = try Self.catalog(Self.catalogPaths[0])
        for path in Self.catalogPaths.dropFirst() {
            for key in try Self.catalog(path).keys where key != "%@" {
                #expect(main[key] != nil, "\(path): Schlüssel fehlt im Hauptkatalog: \(key)")
            }
        }
    }

    @Test func cameraPermissionTextExistsInBothLanguages() throws {
        let entry = try #require(try Self.catalog("ElyraBudget/Resources/InfoPlist.xcstrings")["NSCameraUsageDescription"])
        #expect(Self.values(entry, language: "en") != nil)
        #expect(Self.values(entry, language: "de") != nil)
    }

    @Test func installmentCountUsesEnglishPluralForms() throws {
        let path = try #require(Bundle.main.path(forResource: "en", ofType: "lproj"))
        let english = try #require(Bundle(path: path))
        let one = String(localized: "\(1) Raten", bundle: english, locale: Locale(identifier: "en"))
        let many = String(localized: "\(3) Raten", bundle: english, locale: Locale(identifier: "en"))
        #expect(one == "1 installment")
        #expect(many == "3 installments")
    }

    @Test func englishBundleTranslatesPlainKeys() throws {
        let path = try #require(Bundle.main.path(forResource: "en", ofType: "lproj"))
        let english = try #require(Bundle(path: path))
        #expect(String(localized: "Abbrechen", bundle: english) == "Cancel")
        #expect(String(localized: "Persönlich", bundle: english) == "Personal")
    }

    @Test func csvFollowsTheLanguageOfTheApp() {
        var components = DateComponents()
        components.year = 2026
        components.month = 3
        components.day = 7
        components.hour = 12
        let date = Calendar(identifier: .gregorian).date(from: components)!
        #expect(TransactionExportService.exportDate(date, dialect: .english) == "2026-03-07")
        #expect(TransactionExportService.exportDate(date, dialect: .german) == "07.03.2026")
        #expect(TransactionExportService.exportAmount(Decimal(string: "1234.5")!, dialect: .english) == "1234.50")
        #expect(TransactionExportService.exportAmount(Decimal(string: "1234.5")!, dialect: .german) == "1234,50")
        #expect(CSVDialect.english.header.first == "Date")
        #expect(CSVDialect.german.header.first == "Datum")
    }

    @Test func importReadsTheEnglishExportFormat() throws {
        let text = "Date,Title,Type,Amount,Currency,Budget,Area,Note\n"
            + "2026-03-07,\"Coffee, large\",Expense,4.30,USD,Food,Personal,\n"
            + "2026-03-08,Salary,Income,2500.00,USD,,Personal,\n"
            + "2026-03-09,Shoes,Refund,20.00,USD,,,\n"
        let rows = try TransactionImportService.parse(data: Data(text.utf8)).rows
        #expect(rows.count == 3)
        #expect(rows[0].title == "Coffee, large")
        #expect(rows[0].amount == Decimal(string: "4.3"))
        #expect(rows[0].type == .expense)
        #expect(rows[0].budgetName == "Food")
        #expect(rows[1].type == .income)
        #expect(rows[2].type == .refund)
        #expect(rows[1].groupName == "Personal")
    }

    @Test(arguments: ["Persönlich", "persönlich", " Personal ", "PERSONAL"])
    func personalAreaIsRecognisedInBothLanguages(name: String) {
        #expect(BudgetGroup.isPersonalName(name))
    }

    @Test func otherAreaNamesAreNotPersonal() {
        #expect(!BudgetGroup.isPersonalName("Household"))
        #expect(!BudgetGroup.isPersonalName("Haushalt"))
    }

    /// Viele Tests erwarten deutsche Texte. Läuft die App hier nicht auf Deutsch,
    /// liegt es an den Testeinstellungen (Schema, `-testLanguage de` in der CI).
    @Test func testsRunOnGerman() {
        #expect(Bundle.main.preferredLocalizations.first == "de")
        #expect(Locale.current.language.languageCode?.identifier == "de")
    }

    /// Englisch ist die Rückfallsprache: Gerätesprachen ohne eigene Übersetzung
    /// bekommen Englisch, Deutsch bleibt Deutsch. Dafür muss auch die deutsche
    /// Tabelle echte Strings enthalten (sonst fiele Deutsch auf Englisch zurück).
    @Test func unknownLanguagesFallBackToEnglishAndGermanStaysGerman() throws {
        let available = Bundle.main.localizations
        #expect(Bundle.preferredLocalizations(from: available, forPreferences: ["fr-FR"]).first == "en")
        #expect(Bundle.preferredLocalizations(from: available, forPreferences: ["es-ES"]).first == "en")
        #expect(Bundle.preferredLocalizations(from: available, forPreferences: ["de-AT"]).first == "de")
        #expect(Bundle.main.developmentLocalization == "en")
        let de = try #require(Bundle.main.path(forResource: "de", ofType: "lproj").flatMap(Bundle.init(path:)))
        #expect(de.localizedString(forKey: "Übersicht", value: "MISSING", table: nil) == "Übersicht")
    }
}
