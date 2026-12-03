# Pro-Status auf dem Server prüfen (Entwurf)

Stand 03.12.2026. Nur ein Entwurf: nichts davon ist gebaut, ausgeführt oder bei
Apple oder Supabase eingerichtet.

Ziel: Die Regel aus `PRO-KONZEPT.md` wirksam machen, nämlich "7 Tage Kulanz,
dann pausiert das Teilen; jedes Mitglied darf zahlen; nichts wird gelöscht".
Heute kennt nur die App den Kaufstatus (StoreKit). `SharingAccess` rechnet die
Regel schon, bekommt aber kein Datum vom Server.

## Empfehlung in Kürze

1. **Kaufstatus kommt auf zwei Wegen zum Server, beide mit von Apple signierten
   Daten (JWS):**
   - **Verknüpfen:** Die App schickt nach Kauf, Wiederherstellen, Anmeldung und
     beim Start die signierte Transaktion an die Edge Function `link-purchase`.
     Sie verknüpft den Kauf (`originalTransactionId`) mit dem Konto.
   - **Aktuell halten:** Apple meldet Verlängerung, Ablauf, Rückerstattung und
     Widerruf per **App Store Server Notifications V2** an die Edge Function
     `apple-notifications`.
2. **Zur Absicherung später** (vor dem Scharfschalten): ein nächtlicher Abgleich
   mit der **App Store Server API** für Käufe, die bald ablaufen oder gerade
   abgelaufen sind. Er fängt verpasste Meldungen ab.
3. **Durchgesetzt wird in der Datenbank**, nicht in der App: Eine Tabelle
   `private.household_sharing` speichert je geteiltem Bereich, bis wann er offen
   ist (`open_until`). Die Zugriffsregeln (RLS) der sieben Datentabellen prüfen
   das. Kein Dauerauftrag nötig, weil ein absolutes Datum gespeichert wird.
4. **Erst beobachten, dann sperren:** Phase "Schatten" (Status wird berechnet und
   angezeigt, aber nichts gesperrt), danach ein Schalter in der Datenbank.
5. Pause sperrt nur das Abgleichen mit **anderen Personen**; Daten bleiben
   überall erhalten, der Besitzer gleicht seine eigenen Geräte weiter ab.

Aufwand grob 8 bis 10 Arbeitstage, siehe unten. Größtes Risiko: ein zahlendes
Mitglied wird fälschlich gesperrt. Dagegen helfen Schattenphase, Kulanzfrist,
Abgleich mit Apple, Warnhinweise und ein Notschalter.

## Warum nicht nur eines der drei Wege

| Weg | Gut | Schlecht |
|---|---|---|
| Signierte Transaktion (JWS) von der App | Sofort nach dem Kauf, keine Schlüssel nötig (Prüfung über Apples Zertifikatskette), verknüpft Kauf und Konto | Meldet nur, wenn die App läuft. Läuft ein Abo aus, während niemand die App öffnet, erfährt der Server nichts. |
| Benachrichtigungen V2 | Auch bei geschlossener App, kostenlos, kein Schlüssel nötig (Prüfung per Zertifikatskette) | Apple liefert nur ab, wenn der Server erreichbar ist (Apple wiederholt eine Zeit lang). Ordnet nur über `originalTransactionId` zu, kennt also das Konto erst nach dem Verknüpfen oder über `appAccountToken`. |
| Server API (Abfragen bei Apple) | Maßgeblicher Stand, heilt Lücken | Braucht einen Schlüssel (`.p8`), muss selbst anfragen, mehr Aufwand |

Darum: JWS zum Verknüpfen und für Sofort-Updates, Benachrichtigungen für den
laufenden Betrieb, Server API als Netz unter dem Seil.

Die JWS-Prüfung verlangt keinen geheimen Schlüssel: Die Signatur wird gegen die
mitgelieferte Zertifikatskette geprüft, die Kette gegen Apples öffentliches
Root-Zertifikat. Empfohlen wird Apples eigene Bibliothek
`@apple/app-store-server-library` (in Deno per `npm:`), statt die Prüfung selbst
zu schreiben wie bei `revoke-apple`. Das Wurzelzertifikat (öffentlich) kommt ins
Projekt.

## Verknüpfung Kauf und Konto

- Bei neuen Käufen setzt die App `appAccountToken` = Supabase-Nutzer-ID. Das
  steht dann in jeder Meldung und ordnet sie dem Konto zu.
- Bestehende Käufe (viele Nutzer haben Pro schon, oft ohne Konto) haben kein
  Token. Hier verknüpft `link-purchase` über die von der App geschickte
  `originalTransactionId`. Der Nutzer muss nichts tun, nur angemeldet sein.
- Ein Kauf gehört zu **einem** Konto. Meldet sich dieselbe Apple-ID unter einem
  zweiten Konto an und verknüpft dort, wird neu verknüpft (letzter gewinnt,
  Zeitpunkt wird festgehalten). Offene Frage 5.
- Wer Pro ohne Konto nutzt, braucht nichts davon; die App prüft wie bisher
  lokal. Der Server ist nur für Teilen wichtig.

## Tabellen

```sql
-- Ein Eintrag je Kauf (Abo oder Lifetime), unabhängig vom Konto.
create table private.pro_purchases (
    original_transaction_id text primary key,
    store text not null default 'apple' check (store in ('apple', 'google')),
    environment text not null check (environment in ('Production', 'Sandbox')),
    product_id text not null,
    kind text not null check (kind in ('subscription', 'lifetime')),
    user_id uuid references auth.users(id) on delete set null,
    linked_at timestamptz,
    expires_at timestamptz,           -- null bei Lifetime
    grace_expires_at timestamptz,     -- Apples Zahlungs-Kulanz (Billing Grace)
    is_trial boolean not null default false,
    auto_renew boolean,
    revoked_at timestamptz,           -- Rückerstattung oder Widerruf
    ownership text not null default 'PURCHASED',  -- oder FAMILY_SHARED
    last_signed_at timestamptz not null,          -- Stand der letzten Meldung
    updated_at timestamptz not null default now()
);
create index on private.pro_purchases (user_id);

-- Schon verarbeitete Meldungen (Apple wiederholt, Reihenfolge nicht garantiert).
create table private.apple_notifications (
    notification_uuid uuid primary key,
    original_transaction_id text,
    type text not null,
    subtype text,
    signed_at timestamptz not null,
    received_at timestamptz not null default now()
);

-- Ausnahmen von Hand (Support, Kulanz, Tester).
create table private.pro_overrides (
    user_id uuid primary key references auth.users(id) on delete cascade,
    pro_until timestamptz not null,   -- 'infinity' erlaubt
    note text not null default ''
);

-- Einstellungen, Schalter.
create table private.pro_config (
    id boolean primary key default true check (id),
    enforce boolean not null default false,       -- Notschalter: false = nie sperren
    enforced_since timestamptz,
    grace_days integer not null default 7
);
```

Alle ohne RLS-Regeln für Clients (Zugriff nur über Funktionen mit
`security definer`), wie `household_counters`.

Aus einem Kauf wird "Pro bis":

```
pro_until(Kauf) =
    revoked_at gesetzt            -> revoked_at   (also in der Vergangenheit)
    kind = lifetime               -> 'infinity'
    sonst                         -> greatest(expires_at, grace_expires_at)
pro_until(Nutzer) = max über seine Käufe (nur Production, außer Tester) und pro_overrides
```

- **Testphase** ist ein normaler Abo-Zeitraum (`is_trial`); sie zählt als Pro.
  Wer die Testphase abbricht, hat Pro bis zum Ende des Zeitraums, danach läuft
  die Kulanz.
- **Lifetime** ist ein einmaliger Kauf ohne Ablauf; Apple meldet ihn als
  `ONE_TIME_CHARGE`, bei Rückerstattung `REFUND`. Wer ihn schon hat, behält
  alles, sobald er verknüpft ist.
- **Familienfreigabe:** Für Abos in App Store Connect nur einschaltbar, wenn man
  das will, und danach nicht mehr abschaltbar. Empfehlung: ausgeschaltet lassen
  (Offene Frage 4). Falls an, zählt nur `ownership = PURCHASED`.
- **Google später:** Die Spalte `store` ist dafür da. Play-Meldungen (RTDN)
  bekommen eine eigene Funktion; der Rest bleibt gleich.

## Von "Pro ist aus" zu "Teilen pausiert"

```sql
-- Je Haushalt: geteilt? und bis wann offen?
create table private.household_sharing (
    household_id uuid primary key references public.households(id) on delete cascade,
    shared boolean not null default false,   -- mehr als ein Mitglied
    shared_since timestamptz,
    open_until timestamptz                   -- null = nie gesperrt
);
```

`open_until` = **spätestens "Pro bis" aller Mitglieder** (`max`), plus
`grace_days`, mit Untergrenze `enforced_since + grace_days`. Zwei Folgen:

- Jedes Mitglied kann zahlen: Jeder Kauf eines Mitglieds hebt `max` an.
- Wer beim Scharfschalten noch nicht verknüpft ist, hat mindestens 7 Tage, um
  das nachzuholen (auch Haushalte, in denen nie Pro verknüpft war: Frist ab
  `greatest(shared_since, enforced_since)`).

Neu berechnet wird **bei Ereignissen**, nicht nach der Uhr:

- Kauf wird verknüpft oder durch eine Meldung geändert (`pro_purchases`).
- Mitglied tritt bei oder geht (`household_members`), Konto wird gelöscht.
- Zur Sicherheit einmal nachts über `pg_cron` (gibt es im Projekt schon für
  `purge-deleted`).

Weil `open_until` ein absolutes Datum ist, läuft die Sperre von selbst ab, auch
wenn der Auftrag einmal ausfällt.

### Wirkung in den Regeln

```sql
create function private.sharing_open(target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
    select coalesce(
        (select not s.shared or s.open_until is null or s.open_until > now()
                or not (select enforce from private.pro_config)
                or private.is_owner(target)          -- Entscheidung 6
         from private.household_sharing s where s.household_id = target),
        true);
$$;
```

Die Richtlinie `members only` der sieben Datentabellen wird um
`and private.sharing_open(household_id)` ergänzt, für Lesen und Schreiben. Für
`households`, `household_members` und `profiles` bleibt alles wie bisher, damit
Mitglieder ihren Bereich, die Mitgliederliste und den Pausen-Hinweis sehen und
den Bereich verlassen können. Für Belege (`storage.objects`) gilt dieselbe
Prüfung beim Hochladen (das schließt nebenbei die offene Lücke "der Server prüft
beim Beleg-Upload nicht, ob Pro vorliegt", jedenfalls für geteilte Bereiche; für
einzelne Nutzer wäre eine eigene Regel nötig, siehe Offene Frage 7).

Was Pause **nicht** tut:

- Kein Löschen, auch nicht auf dem Server. Alles bleibt, wie es war.
- Kein Eingriff in Bereiche mit nur einem Mitglied. Eigene Geräte gleichen frei
  ab (`shared = false`).
- Der **Besitzer** gleicht seine eigenen Geräte weiter ab (Vorschlag). Andere
  Mitglieder können lokal weiterarbeiten, aber nicht hoch- oder herunterladen.
  Ihre Änderungen bleiben auf dem Gerät und werden beim Wiederaufleben des Pro
  durch den bestehenden Abgleich zusammengeführt (Hochladen ist je Datensatz ein
  `upsert` mit Fingerabdruck; was nicht hochgeladen wurde, wird später
  hochgeladen). Das passt zu "mit Pro läuft der Abgleich weiter und führt
  zusammen". Gegenvorschlag: Auch den Besitzer pausieren, dann ist es für alle
  gleich, aber die Regel "eigene Geräte frei" hätte eine Ausnahme.

## App-Änderungen

- **Kauf:** `product.purchase(options: [.appAccountToken(userID)])`, wenn
  angemeldet. Danach und bei jedem Start/Wiederherstellen: `link-purchase` mit
  den JWS der aktuellen Einträge (`currentEntitlements`, `jwsRepresentation`).
  Fehler dabei sind still und werden beim nächsten Start wiederholt; der Kauf
  selbst darf nie daran scheitern.
- **Status:** neue Funktion `sharing_status(household)` liefert
  `state` (`active|grace|paused`), `open_until`, `days_left`, `pro_until` und
  ob die Sperre überhaupt scharf ist. `SharingAccess` bleibt für Vorschau und
  Test, die Anzeige nimmt den Serverwert. Lifetime kommt als `infinity` an und
  wird zu `.distantFuture`.
- **Hinweise für alle Mitglieder** (nicht nur den Besitzer), damit jeder zahlen
  kann: Beginn der Kulanz ("Pro ist abgelaufen, das Teilen pausiert in X Tagen"
  mit Kaufseite), nach 5 Tagen noch einmal, bei Pause ein ruhiger Hinweis in
  Bereich und Kontoseite ("Teilen pausiert. Deine Daten sind sicher."), beim
  Wiederaufleben ein kurzes "läuft wieder".
- **Abgleich:** Vor dem Abgleich eines geteilten Bereichs den Status prüfen.
  Pausierte Bereiche überspringen, ohne den Fehlerhinweis "Abgleich
  fehlgeschlagen" auszulösen. Sicherheitsnetz: Ein RLS-Fehler (`42501`) bei einem
  geteilten Bereich gilt als Pause, nicht als Fehler. Der Fingerabdruck bleibt
  dabei unverändert, sodass später alles nachgeholt wird. Die bestehende
  Schutzregel gegen Massenlöschung greift beim Wiederaufleben nicht fälschlich,
  weil gelöschte Einträge nur markiert werden.
- **Einladen** bleibt Pro in der App; zusätzlich kann der Server das in der
  Einladungsregel prüfen (Pro des Besitzers), optional.
- **Konto löschen:** `delete-account.sql` setzt `user_id` in `pro_purchases` auf
  `null` (passiert durch `on delete set null`), der Kauf bleibt erhalten und
  kann sich mit einem neuen Konto wieder verknüpfen.

## Einrichtung durch Pascal (selbst oder gemeinsam im Browser)

Nichts davon passiert ohne Absprache, Schlüssel tippe ich nicht ein.

**App Store Connect**

1. App > App-Informationen > **App Store Server Notifications**: Version 2
   wählen. Production-URL und Sandbox-URL:
   `https://kebnrmyeyirwlpepqgxu.supabase.co/functions/v1/apple-notifications`
   (für beide dieselbe, die Funktion unterscheidet an `environment`).
2. Nur für den nächtlichen Abgleich (Phase 2): Benutzer und Zugriff >
   Integrationen > **In-App-Kauf** > Schlüssel anlegen, `.p8` laden (geht nur
   einmal), **Key ID** und **Issuer ID** notieren. Ein eigener Schlüssel, nicht
   der von "Mit Apple anmelden".
3. Familienfreigabe bei den Abos prüfen (aus lassen).
4. Die numerische **Apple ID** der App (App-Informationen) notieren; die
   Bibliothek braucht sie für die Production-Prüfung.

**Supabase**

1. Migrationen aus diesem Entwurf ausführen (macht Pascal oder wir gemeinsam, wie
   bei den anderen Dateien in `supabase/design`).
2. Edge Functions `link-purchase` (mit Aufruferprüfung beim Auth-Server wie
   `revoke-apple`) und `apple-notifications` (**Verify JWT aus**, weil Apple
   keinen Token schickt; die Echtheit kommt aus der Signatur) anlegen.
3. Secrets: `APPLE_APP_ID`, `APPLE_BUNDLE_ID`; später `APPLE_IAP_KEY_ID`,
   `APPLE_IAP_ISSUER_ID`, `APPLE_IAP_PRIVATE_KEY`.

Hinweis: Der kostenlose Tarif pausiert das Projekt nach einer Woche ohne
Zugriff. Dann kämen Apples Meldungen nicht an. Apple wiederholt, doch das ist ein
weiterer Grund, mit den ersten Abos auf Pro zu wechseln, wie schon beschlossen.

## Sandbox und TestFlight

- Käufe in TestFlight laufen in der **Sandbox**. Sandbox-Meldungen kommen an die
  Sandbox-URL; Zeit ist gerafft (ein Monat dauert 5 Minuten, ein Abo läuft nach
  ca. 6 Verlängerungen aus).
- Es gibt nur ein Supabase-Projekt. Darum zählen Sandbox-Käufe **nur für
  freigegebene Tester** (Liste in der Datenbank), sonst könnte jeder
  TestFlight-Kauf Teilen freischalten. In Production zählen nur
  `Production`-Käufe.
- 7 Tage Kulanz lassen sich nicht abwarten. `grace_days` ist deshalb
  einstellbar; beim Test auf wenige Minuten stellen. Außerdem eine SQL-Datei
  `check-pro-pruefung.sql` im Stil der anderen `check-*.sql` (läuft in einer
  Transaktion, speichert nichts) mit etwa diesen Fällen:
  Lifetime nie gesperrt; Abo aktiv; Abo abgelaufen, Tag 3 / Tag 8; Zahlung durch
  zweites Mitglied hebt auf; Rückerstattung; Besitzer allein nie gesperrt;
  Schalter aus sperrt nie; Sandbox ohne Tester zählt nicht; zweites Mitglied
  tritt bei, Frist ab Beitritt.
- Funktionstests ohne Apple: JWS-Prüfung mit selbst erzeugter Kette in Node, wie
  `apple.ts` heute getestet wurde.
- Echte Prüfung: Testkauf in TestFlight, Meldung erscheint in
  `apple_notifications`; "Testbenachrichtigung anfordern" (Server API, Phase 2);
  Sandbox-Abo bis Ablauf laufen lassen; Rückerstattung in der Sandbox ist nicht
  möglich und wird nur per SQL-Fall geprüft.
- Auch bei lokalen StoreKit-Dateien in Xcode kommt nichts an den Server; dort
  nur die App-Seite prüfen.
- **Nicht geprüft** werden kann vorab: das Verhalten von Apple in Production
  (Wiederholungen, Reihenfolge). Deshalb die Schattenphase mit echten Käufen.

## Risiken: fälschlich gesperrte Zahler

| Risiko | Gegenmittel |
|---|---|
| Meldung geht verloren, Ablaufdatum bleibt alt | App sendet bei jedem Start das aktuelle JWS; nächtlicher Abgleich mit Apple; 7 Tage Kulanz |
| Kauf nie verknüpft (vor dem Konto gekauft, App nie geöffnet) | Beim Scharfschalten mindestens 7 Tage ab `enforced_since`, Hinweis in der App, "Kauf wiederherstellen" verknüpft ebenfalls |
| Kauf mit Apple-ID A, Konto mit Anmeldung B (auch verstecktes Apple-Postfach) | Verknüpfung über die App, nicht über die E-Mail; letzter gewinnt; `pro_overrides` für Einzelfälle |
| Zahlungsproblem bei der Verlängerung | Apples Zahlungs-Kulanz (`grace_expires_at`) und Wiederholversuche zählen mit, erst dann beginnen die 7 Tage |
| Reihenfolge der Meldungen | `last_signed_at` und `notification_uuid`: ältere Meldungen überschreiben nichts |
| Supabase pausiert oder fällt aus | Apple wiederholt; der Notschalter `enforce = false` hebt alle Sperren sofort auf |
| Rückerstattung trifft nur ein Produkt | wie in der App: Pro, solange irgendein Kauf gilt |
| Fehler in den Regeln sperrt alle | Schattenphase, SQL-Prüffälle, Notschalter, Sperre betrifft nie Besitzer-Geräte und nie ungeteilte Bereiche |

Die Sperre betrifft nur das Abgleichen, nie Daten. Das begrenzt den Schaden eines
Fehlers auf "Teilen steht kurz still".

## Reihenfolge

1. **Datenbank (Schatten)**, 1 bis 1,5 Tage: Tabellen, `pro_until`,
   `household_sharing`, `sharing_status`, Ereignisse, SQL-Prüffälle. Noch keine
   RLS-Änderung.
2. **Edge Functions**, 2 Tage: `apple-notifications`, `link-purchase`, Tests in
   Node. Dazu Einrichtung bei Apple/Supabase (Pascal).
3. **App**, 2 bis 3 Tage: Token beim Kauf, Verknüpfen, Statusabfrage, Hinweise,
   Abgleich überspringt pausierte Bereiche. Als Teil einer normalen Version.
4. **Test in TestFlight/Sandbox**, 1 bis 2 Tage.
5. **Schattenphase**, etwa 2 Wochen mit echten Käufen: Prüfen, ob alle zahlenden
   Nutzer verknüpft sind und `pro_until` stimmt (Abgleich der Zahlen gegen App
   Store Connect). Keine Sperre.
6. **Nächtlicher Abgleich mit Apple** (Server API), etwa 1 Tag, vor dem nächsten
   Schritt.
7. **Scharfschalten**: RLS-Änderung ausrollen, `enforce = true`, `enforced_since`
   setzen. Mindestens eine App-Version mit den Hinweisen muss vorher breit
   verteilt sein.
8. Danach: Beleg-Upload-Prüfung auf Nutzerebene (Offene Frage 7), Datenschutz
   ergänzen.

Zusammen etwa 8 bis 10 Arbeitstage, plus Wartezeit der Schattenphase.

## Datenschutz

Gespeichert werden Kennung des Kaufs, Produkt, Ablauf und Konto-Verknüpfung, keine
Zahlungsdaten. Gehört in die Datenschutzerklärung (zusammen mit dem Eintrag zu
den Namen in `profiles`), bevor es scharf wird.

## Offene Fragen an Pascal

1. **Besitzer bei Pause:** Soll der Besitzer seine eigenen Geräte weiter
   abgleichen (Vorschlag), oder pausiert der Bereich für alle?
2. **Wer sieht was:** Reicht ein Hinweis in der App, oder soll bei Beginn der
   Kulanz zusätzlich eine Mitteilung kommen (Mail/Push gibt es noch nicht)?
3. **Kulanz bei Neustart:** Gilt beim Scharfschalten für jeden geteilten Bereich
   mindestens 7 Tage ab Start (Vorschlag)?
4. **Familienfreigabe** bei den Abos: aus (Vorschlag) oder soll sie gelten?
5. **Ein Kauf, mehrere Konten:** Letzter gewinnt (Vorschlag), oder darf ein Kauf
   nur einmal verknüpft werden und Umziehen läuft über dich?
6. **Zahlendes Mitglied ist nicht der Besitzer** und der Besitzer hat nie Pro:
   Das Teilen läuft, solange irgendwer zahlt. Soll der Besitzer dann trotzdem
   Einladungen aussprechen dürfen? (Heute: Einladen nur mit eigenem Pro.)
7. **Belege ohne Teilen:** Soll der Server Beleg-Uploads auch für einzelne
   Nutzer von Pro abhängig machen? Das braucht dieselbe Verknüpfung, hat aber
   mehr Folgen (falsch Gesperrte verlieren dann Belege hochladen).
8. **Test-App** (`…elyrabudget.dev`): Hat sie eigene Produkte bei Apple? Wenn
   ja, wäre eine zweite Benachrichtigungs-URL nötig; sonst verknüpft nur die
   App.
9. **Reihenfolge:** Soll die Prüfung vor oder nach den ersten Abos
   (Supabase Pro) kommen? Empfehlung: Schatten-Phase jetzt, Scharfschalten erst
   mit Supabase Pro und den ersten Abos.
10. **Bibliothek:** Einverstanden mit Apples `app-store-server-library` als
    Abhängigkeit statt Eigenbau?
