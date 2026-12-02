# Elyra Budget für Android

Native App (Kotlin, Jetpack Compose) auf demselben Supabase-Projekt wie die iOS-App.
Der Abgleich ist eine Übertragung der iOS-Engine (`ElyraBudget/Shared/Services/Backend/Sync`):
gleiche Tabellen, gleiche Fingerabdruck-Logik, gleiche festen IDs für Monatsbudgets und
automatische Buchungen. Dadurch bilden iPhone und Android dieselbe Buchung statt sie doppelt anzulegen.

## Bauen

Android Studio öffnen und den Ordner `Android` wählen, oder auf der Kommandozeile:

```bash
export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
cd Android
./gradlew :app:assembleDebug        # APK unter app/build/outputs/apk/debug
./gradlew :app:testDebugUnitTest    # Abgleich, IDs, Fixkosten
```

## Aufbau

| Ordner | Inhalt |
|---|---|
| `data/` | Lokale Datenbank als Zeilenspeicher (`LocalStore`), Modelle, `Repository` (alle Schreibwege, automatische Buchungen), Wiederholungsrechnung |
| `sync/` | `SyncEngine`, REST-Zugriff auf Supabase, Anmeldung, Einladungscodes |
| `notify/` | Lokale Benachrichtigungen: `NotificationPlanner` (reine Regeln), `NotificationScheduler` (Alarme), `Notifier` (Ereignisse), `SavingsForecast`, Einstellungen |
| `ui/` | Compose-Oberfläche: Übersicht, Buchungen, Budgets, Fixkosten, Sparen, Konto |

Die lokale Kopie speichert die Zeilen so, wie der Server sie führt. Neue Spalten brauchen deshalb nur
einen Eintrag in `Table.columns` und im Modell.

## Was geht, was fehlt

Geht: Ohne Konto benutzen; Anmeldung per E-Mail-Code und im Browser (Apple); Abgleich mit dem Konto
(auch mit iOS), Teilen per Einladungscode, Konto löschen, Name/Darstellung/Farbe folgen dem Konto;
Einführung und "Was ist neu"; Übersicht mit Begrüßung, Budgetstatus, Ausgabenverteilung und dem
Hinweis auf die Monatsauswertung; Buchungen mit Suche, Filter, Tagesgruppen, Wischen zum Löschen und
Belegen (Kamera oder Datei); Budgets und Monatsbudgets mit Sortieren, Detailseite und Archiv;
Fixkosten mit automatischer Buchung, Pause, Verlauf und "Sparziel anlegen"; Sparziele und Rücklagen
mit Detailseite, Prognose und Rundungs-Sparen; Statistiken; Sicherung als iOS-kompatible Datei, CSV-Import und
-Export, PDF-Auswertung; lokale Benachrichtigungen; Währung und eigene Akzentfarbe; Bewertungsabfrage über
Google Play (nach 5 Tagen, 5 Starts und 8 Buchungen, höchstens alle 120 Tage);
Pro über Google Play (Monat, Jahr mit 14 Tagen Testphase, Für immer); Teilen und Mitglieder (einladen, übergeben,
entfernen, verlassen, Bereich für alle löschen) und der Umgang mit Bereichen, die das Konto nicht mehr hat.

Fehlt noch:
- App-Sperre. Die iOS-App speichert dafür nur einen Schalter, eine Sperre gibt es dort noch nicht.
- Apple-Widerruf beim Konto-Löschen (die iOS-App ruft dafür `revoke-apple` mit einem frischen Apple-Code auf).
- Gelöschte Buchungen lassen ihren Beleg auf dem Server liegen.

## Was geprüft ist und was nicht

Geprüft auf dem Emulator, gegen das echte Supabase-Projekt, mit einem eigenen Testkonto
(E-Mail-Anmeldung mit Code):

- Anmeldung per E-Mail-Code und erster Abgleich ohne Fehler.
- Eine auf Android angelegte Buchung liegt danach auf dem Server.
- Nach dem Löschen der App-Daten und neuer Anmeldung kommt sie zurück, ohne doppelten Bereich.
- Löschen in der App setzt auf dem Server `deleted_at`, wie bei iOS.

Noch nicht geprüft:

- Abgleich mit der iPhone-App und zwei Geräte, die gleichzeitig ändern.
- Anmeldung mit Apple im Browser (braucht die Services-ID, siehe unten) und ob ein Apple-Konto mit
  Relay-Adresse und ein E-Mail-Konto zusammenlaufen.
- Eine Sicherung von iOS auf Android und zurück.
- Der Kauf in Google Play, Benachrichtigungen im Hintergrund und die Bewertungsabfrage (die Play-Bibliothek
  zeigt sie nur in Test-Tracks und Store-Versionen).
- Darstellung auf einem echten Gerät. Auf dem Emulator wirkte ein Betrag in der Übersicht einmal falsch
  gesetzt, der Text selbst war richtig.

Nach dem Einspielen einer Sicherung kann die Schutzgrenze gegen Massenlöschungen im Abgleich ansprechen.

## Vor dem ersten echten Einsatz (macht der Kontoinhaber)

1. **E-Mail-Anmeldung:** läuft. Das Limit liegt bei 30 Mails pro Stunde.
2. **Apple im Browser:** `elyrabudget://login` steht schon unter "Redirect URLs". Bei Apple eine Services-ID anlegen (Return URL
   `https://kebnrmyeyirwlpepqgxu.supabase.co/auth/v1/callback`), ihre ID bei Supabase im Apple-Provider
   zu den bestehenden Client-IDs hinzufügen (kommagetrennt) und das Secret mit dem Schlüssel erzeugen.
   Das Secret läuft alle sechs Monate ab. Wer sich schon auf dem iPhone mit Apple angemeldet hat, bekommt
   so dasselbe Konto.
3. **Play Store:** Signierschlüssel anlegen (Play App Signing), Datenschutzerklärung und Angaben zur
   Datensicherheit, Konto-Löschung im Store-Eintrag nennen.
4. **Pro in der Play Console:** Abos `de.pasukistudio.elyrabudget.pro.monthly` und `.pro.yearly` (je ein Basisplan mit
   Angebot "14 Tage kostenlos") sowie das einmalige Produkt `de.pasukistudio.elyrabudget.pro.lifetime.v1` anlegen und
   aktivieren; die App über einen Test-Track hochladen und Lizenztester eintragen, sonst liefert Google Play keine
   Produkte. Pro prüft heute nur die App, der Server kennt die Käufe nicht.
5. **Pro im Debug-Build testen:** Konto und Einstellungen > Entwicklung > "Pro zum Testen" (nur Debug-Builds).
