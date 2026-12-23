# Datenmodell für den Wechsel von iCloud zu Supabase

## Stand

- Projekt `elyra-budget`, Region Frankfurt (`eu-central-1`),
  `https://kebnrmyeyirwlpepqgxu.supabase.co`
- `schema.sql` ist seit dem 30.11.2026 angelegt.
- `check-access.sql` prüft 13 Fälle der Zugriffsregeln und speichert nichts.
  Alle 13 waren erfüllt.
- Abgleich: wird selbst gebaut, siehe `sync.md`. `sync.sql` ist seit dem
  30.11.2026 angelegt; `check-sync.sql` prüft 9 Fälle, alle waren erfüllt.
- Live-Meldungen (`realtime.sql`) sind seit dem 30.11.2026 für die sieben
  Datentabellen eingeschaltet.
- Konto löschen (`delete-account.sql`) ist angelegt, 6 Prüffälle erfüllt.
- Bereich löschen und übergeben (`area-ownership.sql`,
  `check-area-ownership.sql`): seit dem 01.12.2026 angelegt, 9 Prüffälle
  erfüllt.
- Inhalt gelöschter Einträge nach 30 Tagen leeren (`purge-deleted.sql`,
  `check-purge-deleted.sql`, Erweiterung `pg_cron`): seit dem 01.12.2026
  angelegt, 6 Prüffälle erfüllt, Auftrag jede Nacht.
- Nie bestätigte Konten (Tippfehler bei der Adresse) nach 24 Stunden löschen
  (`purge-unconfirmed.sql`, `check-purge-unconfirmed.sql`, `pg_cron`): seit dem
  06.12.2026 angelegt, 4 Prüffälle erfüllt, Auftrag jede Nacht um 3:23 Uhr (UTC).
- Neu Angelegtes mit gleicher ID wieder zulassen (`revive-deleted.sql`,
  `check-revive-deleted.sql`): seit dem 01.12.2026 angelegt, 4 Prüffälle
  erfüllt.
- Einladung bleibt offen, wenn ein Mitglied sie öffnet (`invitation-member.sql`,
  `check-invitation-member.sql`, ersetzt `accept_invitation`): seit dem
  23.12.2026 angelegt, 8 Prüffälle erfüllt.
- Entwürfe vom 03.12.2026, noch nicht ausgeführt: Archivieren und Sortieren je
  Mitglied (`area-prefs.sql`, `area-prefs.md`, `check-area-prefs.sql`) und
  Belegdateien beim Konto-Löschen (`delete-account.sql` ergänzt,
  `delete-account.md`, `check-delete-account.sql`).
- Entwurf vom 04.12.2026, noch nicht ausgeführt: Bereich löschen mit
  Belegdateien danach (`delete-household.sql`, `delete-household.md`,
  `check-delete-household.sql`). Setzt `delete-account.sql` voraus. Die App
  nutzt es, sobald es da ist, und löscht bis dahin wie bisher.
- Ratenzahlungen (`installment-plans.sql`, `check-installment-plans.sql`):
  seit dem 08.12.2026 angelegt, 11 Prüffälle erfüllt.
- Limits früherer Monate (`budget-limit-history.sql`,
  `check-budget-limit-history.sql`, neue Spalte `budgets.limit_history`): seit
  dem 23.12.2026 angelegt, 13 Prüffälle erfüllt.
- Archivdatum der Budgets (`budget-archived-at.sql`,
  `check-budget-archived-at.sql`): seit dem 08.12.2026 angelegt, 6 Prüffälle
  erfüllt.
- `check-access.sql` wurde danach in Fall 10 angepasst und seither nicht erneut
  ausgeführt.
- Pro-Status auf dem Server, Schritt 1 Schattenphase (`pro-pruefung.sql`,
  `check-pro-pruefung.sql`): seit dem 08.12.2026 angelegt, 28 Prüffälle
  erfüllt. Ändert keine Zugriffsregel, `enforce = false`. Die
  Scharfschaltung (`pro-pruefung-scharf.sql`, `check-pro-pruefung-scharf.sql`)
  ist vorbereitet und **noch nicht auszuführen**. Siehe `pro-pruefung.md`.
- Entwurf vom 08.12.2026, noch nicht ausgeführt: Pro-Status Schritt 2, Käufe
  schreiben (`pro-pruefung-kaeufe.sql`, `check-pro-pruefung-kaeufe.sql`, 30
  Prüffälle; lokal mit PGlite erfüllt) für die Edge Functions `link-purchase`
  und `apple-notifications` (`supabase/functions`, nicht veröffentlicht).
  Einrichtung: `pro-pruefung-einrichtung.md`.
- Entwurf vom 09.12.2026, noch nicht ausgeführt: Währung je Bereich
  (`bereich-waehrung.sql`, `bereich-waehrung.md`, `check-bereich-waehrung.sql`,
  10 Prüffälle; lokal mit PGlite erfüllt). Neue Spalte `households.currency`,
  nur der Besitzer schreibt sie, dazu `invitation_preview`.
- Die App verbindet sich noch nicht mit diesem Projekt.

## Entscheidungen

- **Anmeldung:** "Mit Apple anmelden" und E-Mail mit Einmal-Code. Für den
  echten Betrieb braucht der Mailversand einen eigenen SMTP-Dienst. Anonyme
  Anmeldungen bleiben in diesem Projekt aus.
- **Eigenes Supabase-Projekt** für die Finanzdaten, EU-Region, getrennt vom
  Feedback. Das Feedback wird danach separat neu geordnet.
- **Haushalt statt Besitzer-Speicher:** Ein Budgetbereich ist ein Haushalt mit
  Mitgliedern. Die Daten liegen beim Dienst, nicht im Speicher einer Person.
- **IDs bleiben:** Die UUIDs aus der App werden übernommen. Übertragen lässt
  sich damit beliebig oft, ohne Duplikate.
- **Monatsbudgets** bekommen eine aus Haushalt und Monat abgeleitete ID.
- **Wenige Constraints:** Eine abgelehnte Änderung kann das Hochladen eines
  Geräts blockieren. Deshalb keine zusätzlichen Eindeutigkeitsregeln;
  Doppelbuchungen verhindern abgeleitete IDs.
- **Serverzeit** in `updated_at`. Falsch gehende Geräteuhren spielen keine Rolle
  mehr. Bei gleichzeitigen Änderungen gewinnt der spätere Upload.
- **Löschmarkierungen** auf dem Server (`deleted_at`), damit andere Geräte
  vom Löschen erfahren.

## Zuordnung

| App | Tabelle |
|---|---|
| BudgetGroup | households |
| BudgetGroupMonthlyAllocation | monthly_allocations |
| Budget (`limit`) | budgets (`spending_limit`) |
| Transaction (`date`) | transactions (`booked_at`) |
| FixedCost | fixed_costs |
| FixedCost mit Gesamtbetrag (Ratenzahlung) | installment_plans |
| SavingsGoal | savings_goals |
| SavingsContribution (`date`) | savings_contributions (`booked_at`) |
| UserSettings | user_settings, profiles; Gerätespezifisches bleibt lokal |

## Beim Übertragen zu beachten

- Datensätze **ohne Budgetbereich** müssen vorher einem Haushalt zugeordnet
  werden; `household_id` ist Pflicht.
- Reine Kalendertage (`date`) mit der Zeitzone des Geräts bilden, nicht mit UTC,
  sonst verschiebt sich der Tag.
- Reihenfolge: Haushalt, Budgets, Fixkosten, Sparziele, Buchungen, Beiträge.
- Der Haushalt wird mit `insert` angelegt (nicht `upsert`): Die Mitgliedschaft
  entsteht erst durch den Trigger.
- Belege liegen im privaten Speicher-Bereich `receipts` (`receipts.sql`, seit
  dem 01.12.2026, 4 Prüffälle erfüllt), der Pfad in `receipt_path`.

## Später: Feedback

Die bestehende Feedback-Tabelle erlaubt neue Beiträge nur anonymen Sitzungen.
Das ist beim Zusammenführen mit Konten zu beachten.

## Offen

- E-Mail-Code: Die Vorlagen "Confirm sign up" und "Magic link or OTP" lassen
  sich erst mit eigenem SMTP-Versand ändern. Danach muss beide Vorlagen
  `{{ .Token }}` enthalten.
- Konto löschen (von Apple und Google verlangt): Was passiert mit einem
  Haushalt, dessen Besitzer geht?
- Auftragsverarbeitungsvertrag und Datenschutzerklärung.
