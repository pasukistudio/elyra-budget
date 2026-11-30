# Offene Punkte

Stand: 30.11.2026

## Vor einer Veröffentlichung Pflicht

- [ ] Beim Konto-Löschen auch die Apple-Anmeldung widerrufen (Apple verlangt
      das; braucht eine Server-Funktion mit einem Apple-Schlüssel).
- [x] Konto in der App löschen: gebaut und in der Datenbank angelegt
      (Test-App). Geteilte Bereiche gehen an das dienstälteste Mitglied. Vor
      der Veröffentlichung einmal echt durchspielen.
- [ ] Datenschutzangaben im App Store und Datenschutzerklärung um Supabase
      ergänzen, später auch um den Mailversand.
- [ ] Auftragsverarbeitungsvertrag mit Supabase, bevor echte Daten anderer
      Personen hineinkommen.
- [ ] Datensicherung klären: Die kostenlose Stufe zeigt "No backups".
- [ ] Eigenen Mailversand (SMTP) einrichten, danach beide E-Mail-Vorlagen auf
      `{{ .Token }}` umstellen. Bis dahin geht die E-Mail-Anmeldung nicht.

## Umstellung für bestehende Nutzer

- [ ] Nutzer in der App ankündigen, anleiten und durch die Umstellung führen,
      mit Übergangszeit; Backup automatisch
      (`supabase/design/umstellung-nutzer.md`).
- [x] Hinweise und Assistent gebaut (Debug-Build).
- [ ] Assistent mit echter Anmeldung auf zwei Geräten durchspielen.
- [ ] Prüfen, ob die iCloud-Spiegelung und der neue Abgleich sich bei mehreren
      eigenen Geräten vertragen.

## Pro

- [ ] Käufe auf dem Server prüfen, damit "Pause nach 7 Tagen" beim Teilen
      wirkt (`SharingAccess`).
- [x] Lifetime auf 74,99 € und 14 Tage Testphase für beide Abos eingerichtet.
- [ ] In App Store Connect: neue Fassung der "Paid Applications Schedule"
      annehmen (nur Kontoinhaber).

## Store-Seite

- [x] Werbetext geändert (30.11.2026).
- [ ] Neue Version anlegen und eintragen (erst möglich, wenn der Vertrag für
      bezahlte Apps angenommen ist):
      Untertitel `Fixkosten, Sparen, Gemeinsam`, Keywords
      `ausgaben,einnahmen,finanzen,planer,geld,paare,familie,wg,haushaltskasse,sparziel,kosten,tracker,abo`.
- [ ] Zweite Keyword-Liste über "Englisch (UK)" prüfen.
- [ ] Erst später um eine Bewertung bitten (heute beim zweiten Start).
- [ ] Neue Screenshots: größere Schrift, bessere Beispieldaten, Teilen und
      Statistiken zeigen.
- [ ] Beschreibung: Testphase nennen; iCloud-Text mit der Umstellung anpassen.

## Fehler in der App

- [x] Beträge aus CSV und Onboarding werden in deutscher und englischer
      Schreibweise richtig gelesen.
- [x] Eine Rückerstattung schaltet Pro nicht mehr ab, wenn noch ein anderes
      Produkt gültig ist.
- [x] Veraltete Fußnote auf der Kaufseite entfernt.
- [x] Abgleich: Änderungen während eines laufenden Abgleichs gingen verloren.
- [x] Ausgelassene automatische Fixkosten standen weiter als geplant in
      Übersicht und Verlauf.
- [x] Prognose-Mitteilungen gehören jetzt zu Pro.

- [x] Gelöschte automatische Buchungen entstehen nicht mehr neu (Feld
      `skippedOccurrences`).
- [ ] **Vor dem nächsten TestFlight- oder App-Store-Build:** das iCloud-Schema
      mit dem neuen Feld nach Production übertragen (CloudKit Dashboard,
      "Deploy Schema Changes"). Vorher einmal mit dem Debug-Build starten,
      damit das Feld in Development entsteht.

## Eigener Abgleich

- [ ] Versuch mit dem SwiftData-Verlauf, dann bauen (`supabase/design/sync.md`).
- [ ] Mit zwei Geräten testen, bevor jemand echte Daten abgleicht.
- [ ] Bei starkem Wachstum PowerSync neu bewerten.

## Für die aktuelle iCloud-Version

- [ ] Mit zwei Geräten und Konten testen: Sync geteilter Bereiche und "Auf mein
      iCloud-Konto verschieben".
- [ ] Im CloudKit Dashboard prüfen, ob `SharedBudgetArea` und
      `SharedBudgetReceipt` (mit abfragbarem `recordName`) in Production sind.

## Später

- [ ] Weitere Märkte (vorerst nur Deutschland): Verfügbarkeit für App, Abos
      und Lifetime erweitern, vorher Sprachen, Preise und Rechtstexte prüfen.
- [ ] Feedback neu ordnen (die bisherige Tabelle erlaubt nur anonyme Sitzungen).
- [ ] Profil mit Anzeigename bei der Anmeldung anlegen.
- [ ] Beim Datenumzug Einträge ohne Budgetbereich einem Haushalt zuordnen.
- [ ] Web-App für Android-Nutzer am PC; eigene Mac-App erst nach iOS und Android.
