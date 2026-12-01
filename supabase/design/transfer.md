# Übertragung der echten Daten von iCloud zu Supabase (Plan)

## Regeln

- Kopieren, nie verschieben. Der SwiftData- und iCloud-Bestand bleibt.
- Ohne Konto ändert sich nichts.
- Vorher entsteht eine Sicherungsdatei.
- Umgeschaltet wird erst, wenn Anzahl und Summen übereinstimmen.

## Vorher zu erledigen

1. **Wiederkehrende automatische Buchungen** (siehe OFFENE-PUNKTE.md).
2. **Fehler je Haushalt abfangen:** Heute bricht der ganze Abgleich ab, wenn
   ein Haushalt scheitert.
3. **Gemeinsamer Haushalt:** Beide Geräte haben ihn mit denselben IDs. Wer
   noch nicht beigetreten ist, darf ihn nicht neu anlegen, sondern muss zuerst
   beitreten.
4. **Alter iCloud-Freigabe-Sync aus** für übertragene Bereiche, sonst arbeiten
   zwei Abgleiche auf denselben Daten.
5. **Vorabprüfung** in der App: Einträge ohne Bereich (auch Bereich nur über
   das Budget), Beiträge ohne Sparziel, doppelte IDs, ungültige Werte, Beträge
   mit mehr als zwei Nachkommastellen.

## Generalprobe (zuerst, ohne Risiko für die Originale)

1. In der echten App ein Backup exportieren.
2. Die Testdaten in Supabase entfernen.
3. Das Backup in der **Test-App** wiederherstellen (ersetzt deren Testdaten).
4. Vorabprüfung, abgleichen, nachzählen.
5. Ergebnis auf Sophies Test-App per Einladung ansehen.
6. Danach die Daten der Probe wieder aus Supabase entfernen, damit die echte
   Übertragung nicht mit denselben IDs zusammenstößt.

Dabei landet eine Kopie echter Daten in Supabase und in der iCloud-Testumgebung.
Vorher mit Sophie absprechen.

## Echte Übertragung

1. Anmelden. Die App legt automatisch eine Sicherung an.
2. Vorabprüfung. Bei Befunden wird nicht übertragen.
3. Eine Person überträgt den gemeinsamen Haushalt und lädt die andere ein.
4. Die andere tritt bei. Zuerst gilt der Stand vom Server; was nur auf ihrem
   Gerät liegt, wird **angezeigt und erst nach Bestätigung** hochgeladen, damit
   früher Gelöschtes nicht zurückkommt.
5. Nachzählen je Bereich: Anzahl je Art und Summe der Beträge.
6. Erst dann gilt Supabase als führend.

## Führung der Nutzer

Siehe `umstellung-nutzer.md`.

## Rückweg

Solange iCloud-Daten und Sicherung bestehen: abmelden, Abgleich aus, notfalls
die Sicherung wiederherstellen (danach muss neu geteilt werden).

## Noch offen

- Belege nutzt niemand, sie werden nicht übertragen.
- Name, Darstellung und Farbe gleicht das Konto ab (siehe `sync.md`);
  Währung und Mitteilungen bleiben auf dem Gerät.
- Was die alte App-Version nach der Übertragung noch in iCloud schreibt, wird
  nicht übernommen. Beide müssen zur selben Zeit aktualisieren.
