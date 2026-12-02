# Apple-Anmeldung beim Konto-Löschen widerrufen

Apple verlangt, dass beim Löschen eines Kontos auch "Mit Apple anmelden"
widerrufen wird. Gebaut am 01.12.2026. Am 02.12.2026 eingerichtet: Schlüssel
`Elyra Budget Apple-Anmeldung` bei Apple, drei Secrets und die Funktion
`revoke-apple` in Supabase (Einstellung "Verify JWT" aus, die Funktion prüft den
Aufrufer selbst beim Auth-Server). Mit einem Testkonto auf Sophies iPad geprüft
(02.12.2026): kein Hinweis in der App, die Funktion antwortete 200, also hat
Apple den Widerruf angenommen.

Der Schlüssel gehört zur App-ID der Test-App (`…elyrabudget.dev`), die bei
Apple als Haupt-App-ID eingetragen ist. Vor dem Release braucht
`de.pasukistudio.elyrabudget` "Sign in with Apple" und muss damit gruppiert
werden (oder einen eigenen Schlüssel bekommen).

## Ablauf

1. Die App fragt nach dem Bestätigen noch einmal bei Apple nach und erhält einen
   frischen Code. Bricht die Person ab, wird nichts gelöscht.
2. Die Server-Funktion `revoke-apple` prüft, wer anfragt, tauscht den Code bei
   Apple gegen ein Token, vergleicht die Apple-Kennung mit der des Kontos und
   widerruft das Token. Gespeichert wird nichts davon.
3. Danach löscht die App das Konto. Klappt der Widerruf nicht, wird trotzdem
   gelöscht, und die App erklärt, wie man die Anmeldung selbst beendet.

Konten ohne Apple-Anmeldung (E-Mail) sind nicht betroffen.

## Einrichten (macht der Kontoinhaber selbst)

Der Schlüssel ist geheim: nicht ins Projekt legen und niemandem schicken.

1. Apple Developer > Certificates, Identifiers & Profiles > Keys: neuen
   Schlüssel mit "Sign in with Apple" anlegen, bei "Configure" die App-ID
   `de.pasukistudio.elyrabudget` wählen und die `.p8`-Datei laden (geht nur
   einmal). Key ID und Team ID notieren.
2. Damit auch die Test-App geht, muss ihre App-ID
   `de.pasukistudio.elyrabudget.dev` bei "Sign in with Apple" mit derselben
   Haupt-App-ID gruppiert sein. Das ändert, wie Apple die Test-App sieht; wer
   das nicht will, prüft den Widerruf erst mit der echten App.
3. Supabase > Edge Functions > Secrets: `APPLE_TEAM_ID`, `APPLE_KEY_ID`,
   `APPLE_PRIVATE_KEY` (ganzer Inhalt der Datei) eintragen. Für die Store-App
   (`de.pasukistudio.elyrabudget`, eigene Haupt-ID, eigener Schlüssel) dieselben
   Secrets mit Endung `_STORE`: `APPLE_KEY_ID_STORE`, `APPLE_PRIVATE_KEY_STORE`.
4. Funktion `revoke-apple` mit `index.ts` und `apple.ts` anlegen
   (`supabase/functions/revoke-apple`).

## Geprüft

`apple.ts` mit Node und einem selbst erzeugten Schlüssel: Aufbau und Signatur
des Client-Secrets, Reihenfolge der Aufrufe, Ablehnung einer fremden
Apple-Kennung. **Nicht** geprüft: die Funktion in Supabase und alles gegen
Apples Server.
