# Gemeinsame Testfälle für iOS und Android

JSON-Dateien mit Eingabe und erwarteter Ausgabe, die beide Seiten lesen. **iOS
ist das Zielbild:** Die erwarteten Werte stammen aus dem iOS-Code
(`ElyraBudgetTests+SharedTests.swift` schreibt sie), nicht aus Android.

| Datei | Inhalt |
|---|---|
| `roundup.json` | Aufrunden einer Buchung, Original und Rücklagen-Buchung, Betrag nachträglich ändern |
| `roundup-fixed-costs.json` | Aufrunden gilt nur für selbst eingetragene Ausgaben: Fixkosten-Buchungen (manuell und automatisch) und Import bleiben ungerundet, gerundeter Bestand bleibt, auch nach dem Start-Lauf. Schritte: `create`, `enableRoundUp`, `bookFixedCost`, `import`, `legacyRoundedFixedCost`, `startup` |
| `roundup-ids.json` | ID der Rücklagen-Buchung einer aufgerundeten Buchung, aus der Buchungs-ID abgeleitet (`roundup-contribution|` + Buchungs-ID in Großbuchstaben), damit zwei Geräte dieselbe ID erzeugen |
| `daily-budget.json` | Tagesansicht: welche Fixkosten und Sparbuchungen vom Monatsbudget abgehen, Tagesbudget, Betrag je Resttag, Werte je Tag. `bookings` mit `fixedCost` sind gebuchte Termine (`special`: Sonderzahlung ohne Termin), `savings` ist eine Sparbuchung (`automatic` aus dem Sparplan, `manual` von Hand). Android liest die Datei erst mit der Tagesansicht |
| `fixed-costs.json` | Termine einer Fixkost im Fenster, Pause, übersprungene Termine, offene Termine, Wirksamkeitsdatum, Anker aus anderer Zone |
| `installments.json` | Ratenzahlung: offener Betrag, verbleibende Raten mit letzter Teilrate, Ende; Sonderzahlung, Pause, übersprungene Termine, Tag 31, Zonenwechsel |
| `savings.json` | Automatische Sparbuchungen bis zum Ziel, letzter Beitrag, Sparprognose |
| `occurrence-markers.json` | Marker, Überspringen-Schlüssel und Buchungs-IDs aus einem gespeicherten Zeitpunkt bei Zonenwechsel |

## Format

```json
{
  "version": 1,
  "description": "Was die Datei prüft",
  "cases": [
    {
      "name": "kurzer Name",
      "description": "optional, was der Fall zeigt",
      "input": { "…": "…" },
      "expected": { "…": "…" },
      "knownIssue": "optional, siehe unten"
    }
  ]
}
```

- `version` ändert sich nur, wenn sich das Format einer Datei ändert.
- Tage sind `yyyy-MM-dd` als Mitternacht in der Zone des Falls (`zone`).
  `anchorZone` ist die Zone, in der ein Anker gesetzt wurde. Zonen sind
  IANA-Namen (`Europe/Berlin`).
- **Beträge sind Dezimalzahlen als Text mit Punkt** (`"4.3"`). Verglichen wird
  der Zahlenwert, nicht die Schreibweise: `"4.30"` und `"4.3"` sind gleich.
  Gleitkommazahlen sind nicht erlaubt.
- Die Ausgaben der Dateien sind je Datei in der Beschreibung (`description`)
  und in den Fällen selbst zu sehen; die Auswertung steht in
  `ElyraBudgetTests+SharedTests.swift` (`evaluate`-Abschnitte).

## Fälle mit `knownIssue`

Hier zeigt iOS heute ein Verhalten, das vom gewollten abweicht (siehe
Beschreibung des Falls). `expected` ist das heutige iOS-Verhalten. Android soll
diese Fälle **nicht** als Vorbild übernehmen und beim Lesen überspringen oder
als bekannt melden, bis die Regel entschieden ist; danach ändern sich iOS und
Android gemeinsam, und `knownIssue` fällt weg.

## Einen Fall ergänzen

1. Fall mit `name`, `input` (ohne `expected`) in die JSON-Datei schreiben.
2. Auf iOS mit `TEST_RUNNER_SHARED_TESTS_RECORD=1` die Tests laufen lassen:

   ```bash
   TEST_RUNNER_SHARED_TESTS_RECORD=1 xcodebuild test -project ElyraBudget.xcodeproj \
     -scheme ElyraBudget -destination 'platform=iOS Simulator,name=<Gerät>' \
     -only-testing:ElyraBudgetTests -parallel-testing-enabled NO
   ```

   Das trägt `expected` für Fälle ein, die noch keins haben, und ändert
   vorhandene nicht.
3. Den Unterschied in der Datei prüfen. Ein Wert, der falsch aussieht, wird
   nicht stillschweigend übernommen, sondern gemeldet und mit `knownIssue`
   markiert.
4. Normal testen (ohne die Variable): iOS prüft alle Fälle gegen `expected`.

## Android

Pfad vom Android-Ordner: `../shared-tests` (also `<Projektordner>/shared-tests`).
`SharedCasesTest.kt` führt `input` mit der Android-Logik aus und vergleicht mit
`expected` (Beträge als Zahl, Tage als Text). Fälle mit `knownIssue` rechnet
Android bewusst wie iOS. `zone` und `anchorZone` gelten auch dort: Der Anker
wird als Zeitpunkt in `anchorZone` gebildet und in `zone` als Tag gelesen.

## Neue Datei

Beide Seiten prüfen, dass jede `*.json` einen Test hat
(`everySharedFileHasATest`) und dass `version` passt. Eine neue Datei braucht
dort einen Eintrag.

## Abläufe (`booking-scenarios.json`)

Mehrere Schritte nacheinander: Bereichswechsel, Aufrunden ausschalten, Wechsel
auf automatisches Buchen, Deckung aus einem Sparziel, Rücklage oder Ziel
löschen, gebuchte Termine löschen, Buchungen bearbeiten. Tage sind der Erste
eines Monats (`monthsAgo`), damit die Fälle unabhängig vom heutigen Datum sind.
`expected` zeigt danach Buchungen, Sparstände und offene oder übersprungene
Termine. `movedBookingKeptID`: iOS legt eine verschobene Buchung unter neuer ID
an; Android weicht hier noch ab.
