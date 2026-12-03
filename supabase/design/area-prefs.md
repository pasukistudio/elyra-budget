# Archivieren und Sortieren je Mitglied (Entwurf, 03.12.2026)

Dateien: `area-prefs.sql` (Änderung, wiederholbar), `check-area-prefs.sql`
(Prüfung, 14 Fälle, bricht absichtlich ab).

## Ziel

Ob ein Bereich archiviert ist und wo er in der Liste steht, ist die Wahl der
Person. In einem geteilten Bereich soll jedes Mitglied das für sich bestimmen,
und die Wahl soll auf allen eigenen Geräten gelten. Seit der Änderung vom
03.12.2026 (PR 128) lädt die iOS-App `households.sort_order` und
`households.is_archived` weder hoch noch herunter; die Wahl gilt nur je Gerät.

## Entwurf

Neue Tabelle `public.user_area_prefs` (Person, Bereich, `sort_order`,
`is_archived`, `updated_at`), Schlüssel (Person, Bereich).

Warum nicht Spalten an `household_members`: Dort sieht jedes Mitglied jede
Zeile, die Mitgliederliste braucht das. Die Wahl soll aber niemand sonst sehen.
Mit Spaltenrechten ließe sich das lösen, aber PostgREST-Upserts schreiben alle
gesendeten Spalten und bräuchten dann Rechte auf Spalten, die niemand ändern
darf. Eine eigene Tabelle mit einfachen Zeilenregeln ist klarer.

- **Regeln:** lesen, anlegen, ändern nur die eigene Zeile (`user_id =
  auth.uid()`) und nur für einen Bereich, in dem die Person Mitglied ist. Kein
  Löschen durch die App. `anon` hat keinen Zugriff.
- **Unveränderlich:** Ein Trigger verbietet, Person oder Bereich einer Zeile zu
  ändern, und setzt `updated_at` mit der Serverzeit.
- **Aufräumen:** Ein zusammengesetzter Fremdschlüssel auf
  `household_members (household_id, user_id)` mit `on delete cascade` nimmt die
  Zeile mit, wenn die Person den Bereich verlässt oder entfernt wird, der
  Bereich oder das Konto gelöscht wird. Nach einem erneuten Beitritt startet
  die Person ohne Wahl.
- **Bestehende Daten:** Wer den Bereich angelegt hat (`households.created_by`),
  bekommt eine Zeile mit den Werten, die bisher am Bereich standen. Andere
  Mitglieder bekommen keine, sonst würde ein später Beitretender das Archiv des
  Gründers erben.
- **Live:** Die Tabelle ist in der Publikation `supabase_realtime`. Die App
  hört schon auf alle Änderungen im Schema `public`; die Regeln begrenzen das
  auf die eigenen Zeilen.
- **`households.sort_order`/`is_archived` bleiben** und werden nicht verändert.
  Android nutzt sie weiter.

## App (iOS)

`SyncAreaPrefs.swift`, aufgerufen am Ende jedes Abgleichs, nach den Bereichen
und vor den Einstellungen. Die Tabelle hat keinen Änderungszähler (sie ist
klein, höchstens eine Zeile je Bereich), deshalb wird sie wie die Einstellungen
abgeglichen: Das Gerät merkt sich den zuletzt abgeglichenen Wert je Bereich.

- Hier seit dem letzten Abgleich geändert: hochladen.
- Sonst gilt der Wert im Konto, auch beim ersten Kontakt.
- Standardwerte (0, nicht archiviert) werden nie als Erstes hochgeladen, damit
  ein neues Gerät nicht die Wahl eines anderen ersetzt.
- Ändern zwei Geräte gleichzeitig, gewinnt der spätere Abgleich.
- Fehlt die Tabelle (Fehler `42P01` oder `PGRST205`), bleibt alles wie heute:
  die Wahl gilt nur auf dem Gerät, es gibt keine Fehlermeldung, und die App
  fragt erst nach einer Stunde wieder.

Android lädt die Wahl weiter mit dem Bereich hoch und liest sie von dort. Eine
Änderung auf Android erreicht iOS daher nicht und umgekehrt, bis Android
nachzieht (nicht Teil dieser Änderung; Android bricht nicht).

## Reihenfolge der Einführung

1. `area-prefs.sql` im Dashboard ausführen, dann `check-area-prefs.sql`
   (erwartet vierzehnmal `true`).
2. Danach die iOS-App ausliefern.

- **App neu, SQL fehlt:** Wie heute, siehe oben.
- **SQL neu, App alt:** Die Tabelle wird nicht benutzt. Die kopierten Werte
  sind unschädlich.

## Rest-Risiken

- Die erste Anordnung nach der Einführung kommt aus den Werten am Bereich (nur
  für den Gründer). Wer sie nie gesetzt hat, bekommt sie vom ersten Gerät, das
  etwas anderes als die Standardwerte hat.
- Zwei Geräte derselben Person mit verschiedener Anordnung vor der Einführung:
  Das erste, das hochlädt, bestimmt. Das andere übernimmt es.
- Das SQL wurde nicht gegen eine Datenbank ausgeführt (kein Zugriff). Die
  Prüfung muss einmal laufen.
