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

## Fehler in der App

_Auf Wunsch zurückgestellt (30.11.2026), kommt später dran._

- [ ] **Gelöschte automatische Buchungen entstehen neu** (Sparziele und
      Fixkosten). Die Planer prüfen nur vorhandene Buchungen und legen eine
      gelöschte beim nächsten Start wieder an. Unabhängig von iCloud; beim
      eigenen Abgleich würde es hin und her gehen.
      **Entschieden (30.11.2026):** Behebung zusammen mit dem Umstieg auf
      Supabase, **bevor** echte Daten damit abgeglichen werden. Bis dahin beim
      betroffenen Sparziel oder der Fixkoste das automatische Buchen ausschalten.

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

- [ ] Feedback neu ordnen (die bisherige Tabelle erlaubt nur anonyme Sitzungen).
- [ ] Profil mit Anzeigename bei der Anmeldung anlegen.
- [ ] Beim Datenumzug Einträge ohne Budgetbereich einem Haushalt zuordnen.
- [ ] Web-App für Android-Nutzer am PC; eigene Mac-App erst nach iOS und Android.
