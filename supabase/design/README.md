# Datenmodell für den Wechsel von iCloud zu Supabase (Entwurf)

Nichts davon ist auf einem Server angelegt. `schema.sql` wurde noch nie
ausgeführt.

## Entscheidungen

- **Haushalt statt Besitzer-Speicher:** Ein Budgetbereich ist ein Haushalt mit
  Mitgliedern. Die Daten liegen beim Dienst, nicht im Speicher einer Person.
- **IDs bleiben:** Die UUIDs aus der App werden übernommen. Übertragen lässt
  sich damit beliebig oft, ohne Duplikate.
- **Monatsbudgets** bekommen eine aus Haushalt und Monat abgeleitete ID.
- **Wenige Constraints:** Eine abgelehnte Änderung kann die Upload-Warteschlange
  eines Geräts blockieren. Deshalb keine zusätzlichen Eindeutigkeitsregeln;
  Doppelbuchungen verhindern abgeleitete IDs.
- **Serverzeit** in `updated_at`. Falsch gehende Geräteuhren spielen keine Rolle
  mehr. Bei gleichzeitigen Änderungen gewinnt der spätere Upload.
- **Keine Löschmarkierungen** mehr nötig, PowerSync repliziert Löschungen.

## Zuordnung

| App | Tabelle |
|---|---|
| BudgetGroup | households |
| BudgetGroupMonthlyAllocation | monthly_allocations |
| Budget (`limit`) | budgets (`spending_limit`) |
| Transaction (`date`) | transactions (`booked_at`) |
| FixedCost | fixed_costs |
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
- Belege nutzt bisher niemand. `receipt_path` ist vorgesehen, der
  Speicher-Bucket fehlt noch.

## Feedback-Funktion

Die bestehende Feedback-Tabelle erlaubt neue Beiträge nur **anonymen**
Sitzungen. Liegen Konten im selben Projekt, schlägt Feedback für angemeldete
Nutzer fehl. Entweder ein eigenes Projekt für die Finanzdaten (Empfehlung,
EU-Region) oder die Feedback-Regel anpassen.

## Offen

- Eigenes Supabase-Projekt oder das vorhandene?
- Anmeldung: nur "Mit Apple anmelden" oder auch E-Mail? Android braucht eine
  Möglichkeit ohne Apple-Gerät.
- Konto löschen (von Apple und Google verlangt): Was passiert mit einem
  Haushalt, dessen Besitzer geht?
- Besitzer wechseln innerhalb eines Haushalts.
- Auftragsverarbeitungsvertrag und Datenschutzerklärung.
