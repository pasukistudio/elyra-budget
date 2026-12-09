# Währung je Bereich (Entwurf, 09.12.2026)

Dateien: `bereich-waehrung.sql` (Änderung, wiederholbar),
`check-bereich-waehrung.sql` (Prüfung, 10 Fälle, bricht absichtlich ab).
**Nicht ausgeführt.** Ausführung nur nach Freigabe von Pascal; zuerst das
Skript, dann die Prüfung.

## Ziel

Konzept "Mehrere Währungen", Variante A: Ein Bereich hat eine feste Währung,
alles darin (Buchungen, Budgets, Fixkosten, Sparziele, Raten) gilt in ihr,
nirgends wird umgerechnet. Heute gibt es nur `user_settings.currency`; sie
bleibt unverändert und ist künftig der Standard für neue Bereiche.

## Was das Skript ändert

- `households.currency text not null default 'EUR'`, geprüft gegen die zwölf
  Codes EUR, USD, GBP, CHF, CAD, AUD, NZD, SEK, NOK, DKK, PLN, CZK
  (Prüfung `households_currency_known`). Eine weitere Währung bräuchte eine
  neue Fassung dieser Prüfung.
- Trigger `guard_household_currency`: Nur der Besitzer darf die Währung eines
  bestehenden Bereichs ändern. Mitglieder lesen sie und dürfen alles andere am
  Bereich wie bisher ändern. Beim Anlegen gilt der mitgeschickte Wert (die
  Mitgliedschaft entsteht erst nach dem Einfügen).
- `public.invitation_preview(code)`: liefert Name und Währung einer offenen
  Einladung, ohne beizutreten (gleiche Bedingungen wie `accept_invitation`).
  Die App zeigt das vor dem Beitritt. Fehlt die Funktion (älterer Stand), zeigt
  die App keinen Hinweis und tritt wie bisher bei.

## Verträglichkeit mit 1.6.x

Ältere Apps laden Bereiche mit `select()` und schreiben nur ihre Spalten. Ein
Upsert ohne `currency` lässt den Wert stehen (Fall 9). Neue Bereiche aus alten
Apps bekommen EUR. Eine alte App zeigt einen Bereich weiter in der eigenen
Nutzerwährung (siehe Konzept 3.2); deshalb schaltet die neue App die Auswahl
einer Fremdwährung erst frei, wenn sie breit verteilt ist.

## Bestehende Bereiche

Der Server setzt EUR. Die App trägt beim ersten Start nach dem Update für die
Bereiche, die der Nutzer besitzt, seine bisherige Nutzerwährung ein und schreibt
sie hoch (nur der Besitzer darf das). Bereiche anderer Besitzer werden erst
richtig, wenn deren App aktualisiert ist; bis dahin zeigt ein Mitglied EUR.

## Getestet

Am 09.12.2026 lokal mit PGlite 0.6.3 (ohne Supabase, `auth.users`, `auth.uid()`
und Rollen nachgebaut) nach `schema.sql` und `sync.sql`: Skript zweimal, dann
die Prüfung: 10 von 10 Fällen. Gegen die echte Datenbank ist nichts gelaufen.
