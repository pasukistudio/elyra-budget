# Abgleich zwischen iPhone und Android testen

Ziel: Prüfen, dass iOS und Android über Supabase dieselben Daten sehen und nichts doppelt anlegen.
Bisher geprüft ist nur Android allein (siehe README, "Was geprüft ist und was nicht").

## Wichtig vorab

- **Nicht mit deinem echten Konto und nicht mit deinem echten iPhone-Bestand testen.** Meldest du eine App mit
  Daten bei einem neuen Konto an, werden die lokalen Daten dort hochgeladen. Für den Test braucht es ein
  frisches Testkonto und Geräte ohne eigene Daten.
- **iOS-Seite: iOS-Simulator auf dem Mac** (Debug-Build) statt deines iPhones. Dort gibt es keinen Bestand, und
  Debug-Builds haben die Kontofunktion eingeschaltet.
- **Anmeldung nur per E-Mail-Code**, nicht mit Apple. Der Apple-Pfad ("E-Mail verbergen") ist ein eigener Test.
- Das Mail-Limit liegt bei 30 Mails pro Stunde. Adresse genau abtippen: Supabase legt bei jeder Eingabe ein
  Konto an, auch bei Tippfehlern.

## Vorbereitung

1. Testadresse als Gmail-Plus-Alias wählen, zum Beispiel `deinname+sync-test@gmail.com`. Die Mails kommen in
   dein normales Postfach.
2. Android-Emulator starten, Debug-Build installieren (`./gradlew :app:assembleDebug`, APK unter
   `app/build/outputs/apk/debug`).
3. iOS-Simulator starten, Debug-Build der iOS-App installieren.
4. Beide Apps frisch: App-Daten löschen beziehungsweise Simulator zurücksetzen.

## Ablauf

| # | Wo | Was | Erwartet |
|---|---|---|---|
| 1 | Android | Mit Testadresse per Code anmelden | Bereich "Persönlich", Abgleich ohne Fehler |
| 2 | Android | Buchung anlegen: "Android eins", 12,50 € | Erscheint in der Liste |
| 3 | iOS | Mit derselben Adresse per Code anmelden | Nach dem Abgleich ist "Android eins" da, **ein** Bereich "Persönlich", nicht zwei |
| 4 | iOS | Buchung anlegen: "iOS eins", 7,00 € | Erscheint in der Liste |
| 5 | Android | "Jetzt abgleichen" | "iOS eins" ist da, "Android eins" nur einmal |
| 6 | Android | Budget "Test" mit Limit 100 € anlegen, "Android eins" darauf buchen | Auf iOS nach Abgleich gleiches Budget, gleiche Zuordnung |
| 7 | iOS | Fixkosten "Test-Abo", 5 € monatlich, **automatische Buchung** | Auf Android nach Abgleich genau eine Fixkosten-Zeile |
| 8 | beide | Abgleich auslösen, Monatsansicht der Fixkosten vergleichen | Pro Termin nur **eine** automatische Buchung, nicht zwei |
| 9 | Android | "Android eins" löschen | Nach Abgleich auf iOS weg |
| 10 | iOS | Name ändern (Konto und Einstellungen) | Nach Abgleich auf Android derselbe Name |

Schritt 8 ist der wichtigste: Beide Seiten buchen Fixkosten automatisch und bilden die ID dafür gleich
(`DeterministicId.marker`). Zwei Buchungen für denselben Termin wären ein echter Fehler.

## Gleichzeitig ändern

Nur wenn Schritt 1 bis 10 sauber waren:

1. Beide Geräte offline (Flugmodus beziehungsweise Netzwerk des Simulators aus).
2. Auf Android "Android zwei" anlegen, auf iOS "iOS zwei". Beide ändern zusätzlich dieselbe Buchung
   (zum Beispiel den Betrag von "iOS eins").
3. Beide wieder online, abgleichen. Erwartet: Beide neuen Buchungen auf beiden Seiten, bei der gleichzeitig
   geänderten Buchung gewinnt eine Seite vollständig, nichts doppelt, kein Absturz.

## Danach aufräumen

1. Auf einem der Geräte "Konto löschen" (löscht Konto und Bereiche auf dem Server).
2. Im Supabase-Dashboard unter Authentication > Users prüfen, dass nur das echte Konto übrig ist. Nach Tippfehlern
   suchen.
3. Notieren, was geprüft wurde: im README unter "Was geprüft ist und was nicht".

## Wenn etwas nicht stimmt

Bitte festhalten: Schrittnummer, was auf welchem Gerät zu sehen war, Uhrzeit. Nichts löschen, bevor der Server-Stand
angesehen wurde (Tabellen `transactions`, `households`, `fixed_costs`; gelöschte Zeilen haben `deleted_at`).
