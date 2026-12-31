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

### Release-Build für Google Play

Google Play nimmt ein App-Bundle (AAB) an, keine APK:

```bash
export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
export ANDROID_HOME="$HOME/Library/Android/sdk"   # falls keine local.properties existiert
cd Android
./gradlew :app:testDebugUnitTest
./gradlew :app:lintRelease          # muss ohne Fehler laufen
./gradlew :app:bundleRelease        # app/build/outputs/bundle/release/app-release.aab
```

Prüfen: `jarsigner -verify app-release.aab` (muss „JAR verifiziert“ nennen), `keytool -printcert -jarfile app-release.aab`
(Fingerabdruck des Upload-Schlüssels). Für einen Test auf dem Gerät reicht `./gradlew :app:assembleRelease` (APK unter
`app/build/outputs/apk/release`).

**Upload-Schlüssel:** Der Keystore und `signing.properties` liegen außerhalb des Repos (Standard
`~/Documents/Schluessel/Android`, sonst Pfad in `ELYRA_SIGNING_PROPERTIES`) und kommen nie ins Repo; `*.jks` und
`signing.properties` stehen deshalb in der `.gitignore`. Ohne die Datei baut Gradle unsigniert. Passwörter in den
Passwortmanager und den Keystore an einem zweiten Ort sichern. In der Play Console ist Play App Signing an: Google hält
den App-Schlüssel, dieser Keystore ist nur der Upload-Schlüssel.

Die Release-Variante läuft mit R8 (Code und Ressourcen verkleinert, Regeln in `app/proguard-rules.pro`).
**Nach jedem Upload die `app/build/outputs/mapping/release/mapping.txt` in der Play Console hochladen**
(App-Bundle-Explorer > Version > Downloads > Dateien zur Entschlüsselung), sonst sind Absturzberichte unlesbar.
`versionCode` muss bei jedem Upload zu Google Play steigen (1.6.2 = 2, 1.7.2 = 3); `versionName` folgt der iOS-App.

## Aufbau

| Ordner | Inhalt |
|---|---|
| `data/` | Lokale Datenbank als Zeilenspeicher (`LocalStore`), Modelle, `Repository` (alle Schreibwege, automatische Buchungen), Wiederholungsrechnung |
| `sync/` | `SyncEngine`, REST-Zugriff auf Supabase, Anmeldung, Einladungscodes |
| `notify/` | Lokale Benachrichtigungen: `NotificationPlanner` (reine Regeln), `NotificationScheduler` (Alarme), `Notifier` (Ereignisse), `SavingsForecast`, Einstellungen |
| `capture/` | Was von außen kommt: geteilte Belege samt Texterkennung, vorgemerkte Zahlungen, Kachel und Verknüpfungen |
| `ui/` | Compose-Oberfläche: Übersicht, Buchungen, Budgets, Fixkosten, Sparen, Konto |

Die lokale Kopie speichert die Zeilen so, wie der Server sie führt. Neue Spalten brauchen deshalb nur
einen Eintrag in `Table.columns` und im Modell.

## Schnell erfassen

- **Belege teilen:** Die App nimmt ein Bild oder PDF über „Teilen“ an, liest Betrag, Datum und Händler auf dem Gerät und
  öffnet einen ausgefüllten Editor. Die Texterkennung ist ML Kit in der gebündelten Fassung: rund 6 MB mehr Download je
  Gerät, rund 12 MB mehr auf dem Gerät (eine APK für alle Prozessoren wächst um 43 MB). Belege verlassen das Gerät dafür
  nicht, ML Kit schickt aber laut Google eigene Nutzungsdaten. **Vor dem Release Datenschutzerklärung und Angaben zur
  Datensicherheit in der Play Console anpassen.**
- **Zahlungen vormerken:** Automations-Apps (Tasker, MacroDroid) schicken einen ausdrücklich adressierten Broadcast. Er ist
  aus, bis die Person ihn unter Einstellungen > Schnell erfassen einschaltet, und legt nie selbst eine Buchung an.
  Betrag oder Händler genügt; höchstens 20 Zahlungen warten.

  ```bash
  adb shell am broadcast -a de.pasukistudio.elyrabudget.action.NOTE_PAYMENT \
    -n de.pasukistudio.elyrabudget/.capture.PaymentReceiver \
    --es amount "'12,50 €'" --es merchant Kiosk --es card Visa --es date 2026-12-22
  ```
- **Einladungslink:** `https://pasukistudio.de/budget/join/?code=<12 Zeichen>` öffnet „Bereich beitreten“ mit Code. Damit
  Android den Link der App gibt, muss `store/assetlinks.json` mit dem echten SHA-256 (Play Console > App-Integrität >
  App-Signatur) unter `https://pasukistudio.de/.well-known/assetlinks.json` liegen, als `application/json` und ohne
  Weiterleitung. Der Einladungstext nennt den Link schon: Diese Datei und die Seite `/budget/join/` müssen vor dem
  Release online sein.

## Was geht, was fehlt

Geht: Ohne Konto benutzen; Anmeldung per E-Mail-Code; Abgleich mit dem Konto
(auch mit iOS), Teilen per Einladungscode, Konto löschen, Name/Darstellung/Farbe folgen dem Konto;
Einführung und "Neu in Elyra Budget"; Einstellungen in der Reihenfolge der iOS-App mit der Seite "Geteilte Bereiche";
Übersicht mit Budgetstatus, fälligen Fixkosten, Ausgabenverteilung, Karten zum Sortieren und Ausblenden und dem
Hinweis auf die Monatsauswertung; Buchungen mit Suche, Filter, Tagesgruppen, Wischen zum Löschen und
Belegen (Kamera oder Datei); "Rückgängig" nach dem Löschen einer Buchung und nach dem Buchen von Fixkosten, Rückfrage vor
dem Verwerfen von Änderungen; Budgets mit Sortieren, Detailseite und Archiv, ein Editor für Standard und Monatswert des
Monatsbudgets; Fixkosten und Raten mit automatischer Buchung, Pause, Verlauf und "Sparziel anlegen"; Sparziele und Rücklagen
mit Detailseite, Prognose und Rundungs-Sparen (Termine, die bei vollem Ziel ausfielen, bucht der Plan nicht nach);
"Erfassen" mit schnellen Beträgen und "Beleg scannen"; Schnell erfassen von außen (siehe oben) und Einladung per Link;
Statistiken; Sicherung als iOS-kompatible Datei (das Einspielen holt auch Gelöschtes zurück), CSV-Import und
-Export, PDF-Auswertung; lokale Benachrichtigungen; Währung und eigene Akzentfarbe; Bewertungsabfrage über
Google Play (nach 5 Tagen, 5 Starts und 8 Buchungen, höchstens alle 120 Tage);
Pro über Google Play (Monat, Jahr mit 14 Tagen Testphase, Für immer); Teilen und Mitglieder (einladen, übergeben,
entfernen, verlassen, Bereich für alle löschen) und der Umgang mit Bereichen, die das Konto nicht mehr hat;
Hinweise zu Frist und Pause geteilter Bereiche (`sync/SharingStatus.kt`), sobald der Server Pro prüft.

Fehlt noch:
- Seite und `assetlinks.json` für den Einladungslink auf der Website (siehe "Schnell erfassen"); bis dahin hilft nur der Code.
- Käufe aus Google Play dem Konto melden. Der Server kennt sie nicht; prüft er Pro, zählt ein Kauf auf Android dort nicht.
- App-Sperre. Die iOS-App speichert dafür nur einen Schalter, eine Sperre gibt es dort noch nicht.
- Apple-Widerruf beim Konto-Löschen (die iOS-App ruft dafür `revoke-apple` mit einem frischen Apple-Code auf).

## Was geprüft ist und was nicht

Geprüft auf dem Emulator, gegen das echte Supabase-Projekt, mit einem eigenen Testkonto
(E-Mail-Anmeldung mit Code):

- Anmeldung per E-Mail-Code und erster Abgleich ohne Fehler.
- Eine auf Android angelegte Buchung liegt danach auf dem Server.
- Nach dem Löschen der App-Daten und neuer Anmeldung kommt sie zurück, ohne doppelten Bereich.
- Löschen in der App setzt auf dem Server `deleted_at`, wie bei iOS.

Noch nicht geprüft:

- Abgleich mit der iPhone-App und zwei Geräte, die gleichzeitig ändern.
- Ob ein mit Apple und "E-Mail verbergen" angelegtes Konto mit der Relay-Adresse auf Android ankommt.
  Mit Apple und echter Adresse landet man per E-Mail-Code im selben Konto, das wurde geprüft.
- Eine Sicherung von iOS auf Android und zurück.
- Der Kauf in Google Play, Benachrichtigungen im Hintergrund und die Bewertungsabfrage (die Play-Bibliothek
  zeigt sie nur in Test-Tracks und Store-Versionen).
- Darstellung auf einem echten Gerät. Auf dem Emulator wirkte ein Betrag in der Übersicht einmal falsch
  gesetzt, der Text selbst war richtig.

Nach dem Einspielen einer Sicherung kann die Schutzgrenze gegen Massenlöschungen im Abgleich ansprechen.

## Vor dem ersten echten Einsatz (macht der Kontoinhaber)

1. **E-Mail-Anmeldung:** läuft. Das Limit liegt bei 30 Mails pro Stunde.
2. **Apple im Browser:** vorerst weggelassen, die Android-App hat keinen Apple-Knopf. Der Redirect
   `elyrabudget://login` steht trotzdem schon unter "Redirect URLs". Soll es später kommen: Services-ID bei Apple
   anlegen (Return URL `https://kebnrmyeyirwlpepqgxu.supabase.co/auth/v1/callback`), ihre ID bei Supabase im
   Apple-Provider zu den Client-IDs hinzufügen und das Secret erzeugen (läuft alle sechs Monate ab).
3. **Play Store:** Signierschlüssel anlegen (Play App Signing), Datenschutzerklärung und Angaben zur
   Datensicherheit, Konto-Löschung im Store-Eintrag nennen.
4. **Pro in der Play Console:** Abos `de.pasukistudio.elyrabudget.pro.monthly` und `.pro.yearly` (je ein Basisplan mit
   Angebot "14 Tage kostenlos") sowie das einmalige Produkt `de.pasukistudio.elyrabudget.pro.lifetime.v1` anlegen und
   aktivieren; die App über einen Test-Track hochladen und Lizenztester eintragen, sonst liefert Google Play keine
   Produkte. Pro prüft heute nur die App, der Server kennt die Käufe nicht.
5. **Pro im Debug-Build testen:** Einstellungen > Entwicklung > "Pro zum Testen" (nur Debug-Builds).
