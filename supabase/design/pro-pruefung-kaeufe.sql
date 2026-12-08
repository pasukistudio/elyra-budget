-- Pro-Status auf dem Server, Schritt 2: Käufe schreiben (#229).
-- Entwurf vom 08.12.2026, noch nicht ausgeführt. Begründung: pro-pruefung.md,
-- Abschnitt "Schritt 2". Prüfung: check-pro-pruefung-kaeufe.sql (bricht
-- absichtlich ab).
--
-- Setzt pro-pruefung.sql voraus und ergänzt es, ohne etwas daran zu ändern:
--   * drei Spalten in private.pro_purchases, eine in private.apple_notifications,
--   * Schreibfunktionen für die Edge Functions link-purchase und
--     apple-notifications. Ausführen darf sie nur service_role (der Schlüssel,
--     den nur die Edge Functions kennen), nicht anon und nicht authenticated.
-- Keine Zugriffsregel wird angelegt oder geändert, der Schalter bleibt, wie er
-- ist. Kann beliebig oft ausgeführt werden; gespeicherte Käufe und Meldungen
-- bleiben stehen.
--
-- Die Funktionen liegen im Schema public, weil die Edge Functions über die API
-- (PostgREST) schreiben und das Schema private dort nicht erreichbar ist. Die
-- Rechte unten sperren sie für alle außer service_role.
begin;

-- Spalten ------------------------------------------------------------------

-- Reihenfolge: Apple liefert Meldungen mehrfach und in beliebiger Reihenfolge,
-- die App schickt beim Start ältere, auf dem Gerät gespeicherte Daten. Ein
-- Stand ersetzt den gespeicherten nur, wenn er jünger ist:
--   1. Kaufdatum der Transaktion (purchased_at): Bei Abos ist jede Verlängerung
--      eine eigene Transaktion mit eigenem Kaufdatum. Eine ältere Transaktion
--      setzt den Ablauf nie zurück, auch wenn sie später signiert wurde.
--   2. Bei gleicher Transaktion: Signaturdatum (last_signed_at), etwa für
--      Rückerstattung und deren Rücknahme.
alter table private.pro_purchases
    add column if not exists transaction_id text,         -- jüngste bekannte Transaktion
    add column if not exists purchased_at timestamptz,    -- deren Kaufdatum
    -- Stand der letzten Verlängerungsinfo (auto_renew, grace_expires_at). Sie
    -- kommt nur mit Apples Meldungen und hat ihr eigenes Signaturdatum.
    add column if not exists renewal_signed_at timestamptz;

-- Was die Meldung bewirkt hat (für die Auswertung der Schattenphase).
alter table private.apple_notifications
    add column if not exists outcome text;

-- Kauf speichern -----------------------------------------------------------

-- Speichert den Stand einer von Apple signierten Transaktion. Die Prüfung der
-- Signatur, der App (Bundle-ID, Apple-ID), der Umgebung und des Produkts
-- übernimmt die Edge Function; hier wird nur noch einmal die Form geprüft.
--
-- Verknüpfung mit einem Konto:
--   p_link_user  link-purchase: das angemeldete Konto, das den Kauf schickt.
--                Gewinnt immer (Entscheidung 5, der letzte gewinnt), auch mit
--                einem älteren Stand.
--   p_token_user apple-notifications: appAccountToken aus dem Kauf (die App
--                setzt ihn beim Kauf auf die Konto-ID). Wird nur genommen, wenn
--                der Kauf noch mit keinem Konto verknüpft ist und das Konto
--                existiert. Eine Meldung nimmt einem Konto nie einen Kauf weg,
--                den es selbst verknüpft hat.
--
-- Ergebnis: linked (Konto gesetzt oder gewechselt), stored (neu, ohne Konto),
-- updated (jüngerer Stand), unchanged (derselbe Stand), stale (älterer Stand,
-- nichts geändert), conflict (gleiche Kennung, aber andere Umgebung, Art oder
-- Eigentum: nichts geändert), no_account (Konto gibt es nicht).
create or replace function private.store_apple_purchase(
    p_original_transaction_id text,
    p_transaction_id text,
    p_environment text,
    p_product_id text,
    p_kind text,
    p_ownership text,
    p_purchased_at timestamptz,
    p_expires_at timestamptz,
    p_revoked_at timestamptz,
    p_is_trial boolean,
    p_signed_at timestamptz,
    p_link_user uuid,
    p_token_user uuid
) returns text
language plpgsql security definer set search_path = '' as $$
declare
    cur private.pro_purchases;
    token_user uuid;
    first_user uuid;
    target uuid;
    newer boolean;
begin
    if p_original_transaction_id is null or p_original_transaction_id !~ '^[0-9]{1,32}$'
       or p_transaction_id is null or p_transaction_id !~ '^[0-9]{1,32}$'
       or p_environment is null or p_environment not in ('Production', 'Sandbox')
       or p_product_id is null or length(p_product_id) not between 1 and 200
       or p_kind is null or p_kind not in ('subscription', 'lifetime')
       or p_ownership is null or p_ownership not in ('PURCHASED', 'FAMILY_SHARED')
       or p_purchased_at is null or p_signed_at is null
       or (p_kind = 'subscription') <> (p_expires_at is not null) then
        raise exception 'invalid purchase' using errcode = '22023';
    end if;

    if p_link_user is not null
       and not exists (select 1 from auth.users u where u.id = p_link_user) then
        return 'no_account';
    end if;
    select u.id into token_user from auth.users u where u.id = p_token_user;
    first_user := coalesce(p_link_user, token_user);

    insert into private.pro_purchases as p (
        original_transaction_id, store, environment, product_id, kind, ownership,
        transaction_id, purchased_at, expires_at, revoked_at, is_trial,
        last_signed_at, user_id, linked_at)
    values (
        p_original_transaction_id, 'apple', p_environment, p_product_id, p_kind, p_ownership,
        p_transaction_id, p_purchased_at, p_expires_at, p_revoked_at, coalesce(p_is_trial, false),
        p_signed_at, first_user, case when first_user is not null then now() end)
    on conflict (original_transaction_id) do nothing;
    if found then
        return case when first_user is null then 'stored' else 'linked' end;
    end if;

    -- Gleichzeitige Aufrufe (App und Meldung) rechnen nacheinander.
    select * into cur from private.pro_purchases p
    where p.original_transaction_id = p_original_transaction_id
    for update;

    -- Eine Sandbox-Meldung ändert nie einen Production-Kauf und umgekehrt.
    if cur.store <> 'apple' or cur.environment <> p_environment
       or cur.kind <> p_kind or cur.ownership <> p_ownership then
        return 'conflict';
    end if;

    newer := (p_purchased_at, p_signed_at)
             > (coalesce(cur.purchased_at, '-infinity'::timestamptz), cur.last_signed_at);
    target := coalesce(p_link_user, cur.user_id, token_user);

    if not newer and target is not distinct from cur.user_id then
        return case
            when (p_purchased_at, p_signed_at) = (cur.purchased_at, cur.last_signed_at) then 'unchanged'
            else 'stale'
        end;
    end if;

    update private.pro_purchases p set
        transaction_id = case when newer then p_transaction_id else p.transaction_id end,
        product_id     = case when newer then p_product_id else p.product_id end,
        purchased_at   = case when newer then p_purchased_at else p.purchased_at end,
        expires_at     = case when newer then p_expires_at else p.expires_at end,
        revoked_at     = case when newer then p_revoked_at else p.revoked_at end,
        is_trial       = case when newer then coalesce(p_is_trial, false) else p.is_trial end,
        last_signed_at = case when newer then p_signed_at else p.last_signed_at end,
        user_id        = target,
        linked_at      = case when target is distinct from cur.user_id then now() else p.linked_at end
    where p.original_transaction_id = p_original_transaction_id;

    return case when target is distinct from cur.user_id then 'linked' else 'updated' end;
end;
$$;

-- Speichert Apples Verlängerungsinfo eines Abos: ob es sich verlängert und bis
-- wann Apples Zahlungs-Kulanz läuft (gracePeriodExpiresDate; fehlt sie, ist
-- keine Kulanz offen). Nur für einen schon gespeicherten Abo-Kauf derselben
-- Umgebung und nur, wenn die Info jünger ist.
-- Ergebnis: updated, stale, unknown (kein passender Kauf).
create or replace function private.store_apple_renewal(
    p_original_transaction_id text,
    p_environment text,
    p_auto_renew boolean,
    p_grace_expires_at timestamptz,
    p_signed_at timestamptz
) returns text
language plpgsql security definer set search_path = '' as $$
declare
    cur private.pro_purchases;
begin
    if p_original_transaction_id is null or p_signed_at is null then
        raise exception 'invalid renewal' using errcode = '22023';
    end if;

    select * into cur from private.pro_purchases p
    where p.original_transaction_id = p_original_transaction_id
    for update;
    if not found or cur.environment is distinct from p_environment or cur.kind <> 'subscription' then
        return 'unknown';
    end if;
    if p_signed_at <= coalesce(cur.renewal_signed_at, '-infinity'::timestamptz) then
        return 'stale';
    end if;

    update private.pro_purchases p set
        auto_renew = p_auto_renew,
        grace_expires_at = p_grace_expires_at,
        renewal_signed_at = p_signed_at
    where p.original_transaction_id = p_original_transaction_id;
    return 'updated';
end;
$$;

-- Für die Edge Functions (nur service_role) ---------------------------------

-- link-purchase: Die App schickt einen Kauf, die Edge Function hat Signatur und
-- Aufrufer geprüft. Verknüpft mit p_user (der letzte gewinnt).
create or replace function public.pro_link_purchase(
    p_user uuid,
    p_original_transaction_id text,
    p_transaction_id text,
    p_environment text,
    p_product_id text,
    p_kind text,
    p_ownership text,
    p_purchased_at timestamptz,
    p_expires_at timestamptz,
    p_revoked_at timestamptz,
    p_is_trial boolean,
    p_signed_at timestamptz
) returns text
language plpgsql security definer set search_path = '' as $$
begin
    if p_user is null then
        raise exception 'account required' using errcode = '22023';
    end if;
    return private.store_apple_purchase(
        p_original_transaction_id, p_transaction_id, p_environment, p_product_id,
        p_kind, p_ownership, p_purchased_at, p_expires_at, p_revoked_at,
        p_is_trial, p_signed_at, p_user, null);
end;
$$;

-- apple-notifications: eine geprüfte Meldung von Apple. Alles in einer
-- Transaktion: Schlägt etwas fehl, bleibt auch die Meldung ungespeichert, die
-- Edge Function antwortet mit einem Fehler und Apple schickt sie noch einmal.
-- Dieselbe Meldung (notification_uuid) wirkt nur einmal.
--
-- Kaufdaten (p_kind und folgende) sind null, wenn die Meldung keinen Kauf
-- enthält (etwa TEST) oder das Produkt nicht zu Pro gehört; dann wird nur die
-- Meldung festgehalten. Die Verlängerungsinfo (p_renewal_*) ist null, wenn die
-- Meldung keine enthält.
--
-- Ergebnis: duplicate, recorded (ohne Kauf), ignored (fremdes Produkt) oder
-- das Ergebnis von store_apple_purchase.
create or replace function public.pro_apply_apple_notification(
    p_notification_uuid uuid,
    p_type text,
    p_subtype text,
    p_environment text,
    p_signed_at timestamptz,
    p_original_transaction_id text default null,
    p_transaction_id text default null,
    p_product_id text default null,
    p_kind text default null,
    p_ownership text default null,
    p_purchased_at timestamptz default null,
    p_expires_at timestamptz default null,
    p_revoked_at timestamptz default null,
    p_is_trial boolean default null,
    p_purchase_signed_at timestamptz default null,
    p_token_user uuid default null,
    p_renewal_auto_renew boolean default null,
    p_renewal_grace_expires_at timestamptz default null,
    p_renewal_signed_at timestamptz default null
) returns text
language plpgsql security definer set search_path = '' as $$
declare
    result text;
begin
    if p_notification_uuid is null or p_signed_at is null
       or p_type is null or p_type !~ '^[A-Z_]{1,64}$'
       or (p_subtype is not null and p_subtype !~ '^[A-Z_]{1,64}$')
       or p_environment is null or p_environment not in ('Production', 'Sandbox')
       or (p_original_transaction_id is not null and p_original_transaction_id !~ '^[0-9]{1,32}$') then
        raise exception 'invalid notification' using errcode = '22023';
    end if;

    insert into private.apple_notifications
        (notification_uuid, original_transaction_id, environment, type, subtype, signed_at)
    values
        (p_notification_uuid, p_original_transaction_id, p_environment, p_type, p_subtype, p_signed_at)
    on conflict (notification_uuid) do nothing;
    if not found then
        return 'duplicate';
    end if;

    if p_original_transaction_id is null then
        result := 'recorded';
    elsif p_kind is null then
        result := 'ignored';
    else
        result := private.store_apple_purchase(
            p_original_transaction_id, p_transaction_id, p_environment, p_product_id,
            p_kind, p_ownership, p_purchased_at, p_expires_at, p_revoked_at,
            p_is_trial, p_purchase_signed_at, null, p_token_user);
        if p_renewal_signed_at is not null and result <> 'conflict' then
            perform private.store_apple_renewal(
                p_original_transaction_id, p_environment, p_renewal_auto_renew,
                p_renewal_grace_expires_at, p_renewal_signed_at);
        end if;
    end if;

    update private.apple_notifications n set outcome = result
    where n.notification_uuid = p_notification_uuid;
    return result;
end;
$$;

-- Rechte --------------------------------------------------------------------
-- Funktionen sind ohne revoke für alle ausführbar, und Supabase gibt neuen
-- Funktionen in public per Voreinstellung anon und authenticated dazu.
revoke all on function private.store_apple_purchase(
    text, text, text, text, text, text, timestamptz, timestamptz, timestamptz,
    boolean, timestamptz, uuid, uuid) from public, anon, authenticated, service_role;
revoke all on function private.store_apple_renewal(
    text, text, boolean, timestamptz, timestamptz) from public, anon, authenticated, service_role;

revoke all on function public.pro_link_purchase(
    uuid, text, text, text, text, text, text, timestamptz, timestamptz, timestamptz,
    boolean, timestamptz) from public, anon, authenticated;
grant execute on function public.pro_link_purchase(
    uuid, text, text, text, text, text, text, timestamptz, timestamptz, timestamptz,
    boolean, timestamptz) to service_role;

revoke all on function public.pro_apply_apple_notification(
    uuid, text, text, text, timestamptz, text, text, text, text, text, timestamptz,
    timestamptz, timestamptz, boolean, timestamptz, uuid, boolean, timestamptz,
    timestamptz) from public, anon, authenticated;
grant execute on function public.pro_apply_apple_notification(
    uuid, text, text, text, timestamptz, text, text, text, text, text, timestamptz,
    timestamptz, timestamptz, boolean, timestamptz, uuid, boolean, timestamptz,
    timestamptz) to service_role;

-- Die API kennt die neuen Funktionen sofort.
notify pgrst, 'reload schema';

commit;
