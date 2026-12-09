# Übersetzung (Deutsch / Englisch)

Stand: Version 1.6.5, iOS. Quellsprache ist Deutsch, der deutsche Text ist der Schlüssel.

## Aufbau

| Datei | Inhalt |
|---|---|
| `ElyraBudget/Resources/Localizable.xcstrings` | Alle Texte der iPhone-App (de = Schlüssel, en übersetzt, Plurale als Variationen) |
| `ElyraBudget/Resources/InfoPlist.xcstrings` | Berechtigungstexte (Kamera) |
| `ElyraBudgetWatch/Localizable.xcstrings` | Teilmenge für die Uhr-App (gleiche Schlüssel und Texte wie der Hauptkatalog) |
| `ElyraBudgetWatchWidgets/Localizable.xcstrings` | Teilmenge für Komplikation/Widget |
| `ElyraBudgetTests/ElyraBudgetTests+Englisch.swift` | Prüft: jeder Schlüssel hat Englisch (Status „translated“), Platzhalter stimmen, Pluralformen, CSV je Sprache, Standardbereich |

## Regeln im Code

- Feste Texte in `Text("…")`, `Button("…")`, `Label("…")`, `navigationTitle("…")` werden automatisch lokalisiert.
- Texte als `String` (Eigenschaften, Fehlertexte, Alert-Meldungen, Benachrichtigungen, Parameter vom Typ `String`) immer mit `String(localized: "Deutscher Text \(wert)")`. Ein `String`-Parameter bekommt sonst das rohe Literal und wird nie übersetzt; besser den Parameter als `LocalizedStringKey` führen.
- Plurale: `String(localized: "\(count) Raten")` und im Katalog „Vary by plural“ (de und en je one/other). Keine Verzweigung `n == 1 ? … : …` im Code.
- Datum, Zahl, Währung nur über `.formatted(…)`/`FormatStyle` mit der Umgebungs-Locale. Fest bleiben nur maschinenlesbare Formate (Sync, IDs, CSV-Dialekt).
- Gespeicherte Werte (Bereichs-, Budget-, Sparzielnamen, Notizen) werden beim Anlegen in der Gerätesprache gesetzt und danach nie übersetzt. Der Standardbereich heißt „Persönlich“ (de) bzw. „Personal“ (en); `BudgetGroup.isPersonalName` erkennt beide.
- Rückfallsprache ist Englisch (`developmentRegion = en`): Gerätesprachen ohne Übersetzung (z. B. Französisch) bekommen Englisch. Damit Deutsch Deutsch bleibt, trägt jeder Schlüssel in den Katalogen auch ausdrücklich `de` (Wert = Schlüssel); Xcode erzeugt sonst keine deutsche Tabelle. Neue Schlüssel also mit `de` anlegen.
- Neue Schlüssel: nach dem Build prüfen, dass der Katalog sie enthält (Xcode ergänzt sie beim Öffnen des Katalogs; neue Einträge sofort ins Englische übersetzen und für Plurale „Vary by plural“ anlegen).
- UI-Tests laufen immer auf Deutsch (`XCUIApplication.germanApp()`), Unit-Tests über das Schema (`-AppleLanguages (de)`).

## CSV

Dateiaufbau folgt der App-Sprache (`CSVDialect`): Deutsch `;` · Dezimalkomma · `dd.MM.yyyy` · Spalten Datum/Titel/Typ/Betrag/Währung/Budget/Bereich/Notiz. Sonst `,` · Dezimalpunkt · `yyyy-MM-dd` · Date/Title/Type/Amount/Currency/Budget/Area/Note. Der Import erkennt Trennzeichen, Zahl- und Datumsformat und beide Spaltenbezeichnungen selbst.

## Glossar (verbindlich)

| Deutsch | Englisch |
|---|---|
| Buchung | Transaction |
| Ausgabe / Einnahme / Rückerstattung | Expense / Income / Refund |
| Budget, Gesamtbudget | Budget, Total Budget |
| Standardbudget | Default Budget |
| Bereich (teilbare Gruppe von Budgets) | Area |
| Persönlich (Standardbereich) | Personal |
| Fixkosten | Fixed Costs (einzeln: fixed cost) |
| Sparziel / Freie Rücklage | Savings Goal / Free Reserve |
| Sparen (Tab) | Savings |
| Ratenzahlung / Rate | Installment Plan / installment |
| Sonderzahlung | Special Payment |
| Beleg | Receipt |
| Archiv, archivieren, wiederherstellen | Archive, archive, restore |
| Teilen / Einladungscode / einladen / Mitglied | Sharing (Share) / Invitation Code / invite / Member |
| Konto, Anmelden, Abmelden | Account, Sign In, Sign Out |
| Abgleichen (Sync) | Sync |
| Käufe wiederherstellen | Restore Purchases |
| Übersicht / Buchungen / Budgets / Sparen / Fixkosten (Tabs) | Overview / Transactions / Budgets / Savings / Fixed Costs |
| Mitteilungen, Ruhezeiten | Notifications, Quiet Hours |
| Aufrunden | Round Up |
| buchen / gebucht (Fixkosten, Sparbeiträge) | book / booked |
| Einzahlung / Auszahlung | Deposit / Withdrawal |
| Sicherung | Backup |
| Uhr-App | Watch App |

Stil: amerikanisches Englisch, „you/your“. Buttons und Titel in Title Case, Sätze in normaler Schreibung, typografische Anführungszeichen (“ ”) und Apostrophe (’).

## Für Android (1:1-Übernahme)

- `strings.xml` je Sprache (`values/` = Englisch als Standard, `values-de/` = Deutsch), Schlüssel aus dem iOS-Katalog übernehmen; Plurale als `<plurals>`.
- Standardbereich: „Persönlich“/„Personal“ beide als persönlicher Bereich erkennen.
- CSV: derselbe Dialekt je Sprache (`CSVDialect`), Import beider Kopfzeilen, Datumsformate und Trennzeichen.
- Texte aus diesem Glossar übernehmen, damit iOS und Android gleich lauten.
