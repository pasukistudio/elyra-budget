# Pro-Prüfung Schritt 2 einrichten (Edge Functions)

Stand 08.12.2026. Für den Eigentümer. Nichts davon ist ausgeführt.
Hintergrund: `pro-pruefung.md`, Abschnitt "Schritt 2".

Es braucht **keinen neuen Schlüssel und kein neues Secret**: Die Prüfung der
Käufe läuft über Apples öffentliche Zertifikate, Bundle-ID, Apple-ID der App
(6800257447) und Produkte stehen im Code. Die Funktionen nutzen nur die
Secrets, die Supabase jeder Edge Function mitgibt (`SUPABASE_URL`,
`SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_ANON_KEY`).

Solange die App (Schritt 3) noch nichts schickt und der Schalter
`enforce = false` steht, ändert sich für Nutzer nichts. Es entstehen nur
Einträge in `private.pro_purchases` und `private.apple_notifications`.

## 1. Datenbank (SQL Editor)

1. `pro-pruefung-kaeufe.sql` ganz ausführen. Setzt `pro-pruefung.sql` voraus
   (läuft schon). Wiederholbar.
2. `check-pro-pruefung-kaeufe.sql` ausführen. Erwartet: ein Fehler
   "ERGEBNIS" mit 30-mal `true`, gespeichert wird nichts.
3. Zur Sicherheit `check-pro-pruefung.sql` noch einmal: weiter 28-mal `true`.

## 2. Edge Functions (Supabase)

Beide Funktionen nutzen gemeinsame Dateien in `supabase/functions/_shared`.
Am einfachsten mit der Supabase-CLI aus dem Projektordner (lädt `_shared`
automatisch mit; `npx` installiert nichts dauerhaft):

```sh
npx supabase login
npx supabase functions deploy link-purchase --project-ref kebnrmyeyirwlpepqgxu --no-verify-jwt
npx supabase functions deploy apple-notifications --project-ref kebnrmyeyirwlpepqgxu --no-verify-jwt
```

Ohne Docker zusätzlich `--use-api` anhängen (die CLI bündelt dann bei
Supabase). Nicht ausprobiert: ob die CLI ohne `supabase/config.toml` im
Projekt meckert; dann einmal `npx supabase init` (legt nur diese Datei an)
oder den zweiten Weg nehmen.

Alternativ gemeinsam über die Supabase-Verbindung, mit diesen Dateien je
Funktion: `index.ts`, `handler.ts`, `../_shared/apple-store.ts`,
`../_shared/apple-root.ts`. Im Dashboard-Editor besser nicht, weil die
gemeinsamen Dateien dort mitkopiert werden müssten.

Danach im Dashboard unter Edge Functions je Funktion prüfen:

| Funktion | Verify JWT | Warum |
|---|---|---|
| `apple-notifications` | **aus** (Pflicht) | Apple schickt kein Token. Echt ist eine Meldung allein durch Apples Signatur. |
| `link-purchase` | aus | Wie `revoke-apple`: Die Funktion fragt selbst beim Auth-Server nach, wer anfragt, und lehnt ohne gültige Anmeldung mit 401 ab. |

Secrets: keine neuen. Nur im Notfall `APPLE_OCSP=off` (siehe unten).

### Kurzer Test ohne Apple

```sh
curl -i https://kebnrmyeyirwlpepqgxu.supabase.co/functions/v1/apple-notifications
# erwartet: 405 (nur POST)
curl -i -X POST -H 'Content-Type: application/json' -d '{"signedPayload":"a.b.c"}' \
  https://kebnrmyeyirwlpepqgxu.supabase.co/functions/v1/apple-notifications
# erwartet: 400 (keine gültige Meldung von Apple)
curl -i -X POST -d '{}' https://kebnrmyeyirwlpepqgxu.supabase.co/functions/v1/link-purchase
# erwartet: 401 (keine Anmeldung)
```

Kommt stattdessen 500 mit "not set up", fehlt `SUPABASE_SERVICE_ROLE_KEY` in
der Umgebung der Funktion (etwa wenn die alten JWT-Schlüssel abgeschaltet
sind); dann melden, die Funktion braucht dann eine Anpassung.

## 3. App Store Connect

1. Apps > Elyra Budget > Allgemein > **App-Informationen** > Abschnitt
   **App Store Server Notifications**.
2. **Sandbox-Server-URL** zuerst, Version **2**:
   `https://kebnrmyeyirwlpepqgxu.supabase.co/functions/v1/apple-notifications`
3. Mit einem Testkauf in TestFlight prüfen (sobald die App-Version aus
   Schritt 3 da ist, sonst kommt nur die Meldung, ohne Verknüpfung): Im SQL
   Editor

   ```sql
   select type, subtype, environment, outcome, received_at
   from private.apple_notifications order by received_at desc limit 10;
   ```

   Eine Sandbox-Meldung zählt nur für Konten in `private.pro_testers`.
4. Danach die **Production-Server-URL**, dieselbe Adresse, Version 2. Die
   Funktion trennt Sandbox und Production selbst.
5. Familienfreigabe bei den Abos aus lassen (Entscheidung 4).

"Testbenachrichtigung anfordern" geht nur über die App Store Server API und
braucht deren Schlüssel; das ist Phase 2 (nächtlicher Abgleich).

## 4. Beobachten in der Schattenphase

```sql
-- Meldungen je Art und Ergebnis.
select environment, type, subtype, outcome, count(*)
from private.apple_notifications group by 1, 2, 3, 4 order by 1, 2, 3, 4;

-- Käufe je Umgebung, ob verknüpft, ob widerrufen.
select environment, kind, user_id is not null as linked,
       revoked_at is not null as revoked, count(*)
from private.pro_purchases group by 1, 2, 3, 4 order by 1, 2, 3, 4;
```

In den Logs der Funktionen stehen nur Art, Ergebnis und Fehlergrund, nie
Kauf-Kennungen, Token oder Konto-IDs.

## Notschalter und Fehlerbilder

- **OCSP:** `apple-notifications` fragt bei Apple nach, ob das Signierzertifikat
  gesperrt ist. Scheitert das, antwortet die Funktion 503 und Apple
  wiederholt (mehrmals über einige Tage). Scheitert es dauerhaft, Secret
  `APPLE_OCSP=off` setzen; danach wird die Kette wie bei `link-purchase` ohne
  Sperrliste geprüft. Wieder entfernen, sobald es geht.
- **Datenbank nicht erreichbar:** 500, Apple wiederholt. Die App wiederholt
  `link-purchase` beim nächsten Start.
- **Neues Pro-Produkt** (etwa `lifetime.v2`): muss in
  `supabase/functions/_shared/apple-store.ts` (`PRODUCTS`) ergänzt und neu
  veröffentlicht werden, sonst wird es als fremd übergangen (Meldung mit
  Ergebnis `ignored`).
- **Sperre aufheben:** wie bisher `update private.pro_config set enforce = false`.
  Die Funktionen ändern den Schalter nie.
