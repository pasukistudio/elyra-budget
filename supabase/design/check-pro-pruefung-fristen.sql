-- Prüft pro-pruefung-fristen.sql mit erfundenen Nutzern, Käufen und Meldungen
-- und bricht absichtlich ab, damit nichts davon bleibt (auch nicht, was der
-- Löschlauf sonst entfernt hätte). Erwartet: "ERGEBNIS" mit 12-mal true.
do $$
declare
    keeper uuid := gen_random_uuid();
    leaver uuid := gen_random_uuid();
    old timestamptz := now() - interval '13 months';
    young timestamptz := now() - interval '11 months';
    r text := '';

    -- Kennungen 99…01 bis 99…09, siehe unten.
    base text := '99000000000001';
begin
    insert into auth.users (id) values (keeper), (leaver);

    insert into private.pro_purchases
        (original_transaction_id, environment, product_id, kind, user_id,
         expires_at, grace_expires_at, revoked_at, last_signed_at, updated_at)
    values
        (base || '01', 'Production', 'abo', 'subscription', keeper, old, null, null, old, old),
        (base || '02', 'Production', 'abo', 'subscription', null, young, null, null, old, old),
        (base || '03', 'Production', 'abo', 'subscription', keeper, old, young, null, old, old),
        (base || '04', 'Production', 'leben', 'lifetime', keeper, null, null, null, old, old),
        (base || '05', 'Production', 'leben', 'lifetime', null, null, null, null, old, old),
        (base || '06', 'Production', 'leben', 'lifetime', null, null, null, null, young, young),
        (base || '07', 'Production', 'leben', 'lifetime', leaver, null, null, null, old, old),
        (base || '08', 'Production', 'leben', 'lifetime', null, null, null,
         now() - interval '2 years', old, old),
        (base || '09', 'Production', 'leben', 'lifetime', keeper, null, null,
         now() - interval '37 months', old, old);

    insert into private.apple_notifications
        (notification_uuid, environment, type, signed_at, received_at)
    values
        ('00000000-0000-4000-8000-0000000000a1', 'Production', 'TEST', old, old),
        ('00000000-0000-4000-8000-0000000000a2', 'Production', 'TEST', young, young);

    -- Konto löschen löst die Verknüpfung; damit beginnt die Frist neu.
    delete from auth.users u where u.id = leaver;

    perform private.purge_pro_data();

    select r
        || ' | 1 altes Abo weg=' || (not exists (select 1 from private.pro_purchases where original_transaction_id = base || '01'))::text
        || ' | 2 Abo vor 11 Monaten bleibt=' || (exists (select 1 from private.pro_purchases where original_transaction_id = base || '02'))::text
        || ' | 3 Zahlungs-Kulanz zählt=' || (exists (select 1 from private.pro_purchases where original_transaction_id = base || '03'))::text
        || ' | 4 Einmalkauf mit Konto bleibt=' || (exists (select 1 from private.pro_purchases where original_transaction_id = base || '04'))::text
        || ' | 5 Einmalkauf lange ohne Konto weg=' || (not exists (select 1 from private.pro_purchases where original_transaction_id = base || '05'))::text
        || ' | 6 Einmalkauf kurz ohne Konto bleibt=' || (exists (select 1 from private.pro_purchases where original_transaction_id = base || '06'))::text
        || ' | 7 nach Konto-Löschen noch da=' || (exists (select 1 from private.pro_purchases where original_transaction_id = base || '07' and user_id is null))::text
        || ' | 8 erstattet vor 2 Jahren bleibt=' || (exists (select 1 from private.pro_purchases where original_transaction_id = base || '08'))::text
        || ' | 9 erstattet vor 37 Monaten weg=' || (not exists (select 1 from private.pro_purchases where original_transaction_id = base || '09'))::text
        || ' | 10 alte Meldung weg=' || (not exists (select 1 from private.apple_notifications where notification_uuid = '00000000-0000-4000-8000-0000000000a1'))::text
        || ' | 11 junge Meldung bleibt=' || (exists (select 1 from private.apple_notifications where notification_uuid = '00000000-0000-4000-8000-0000000000a2'))::text
    into r;

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', keeper, 'role', 'authenticated')::text, true);
    begin
        perform private.purge_pro_data();
        r := r || ' | 12 Clients dürfen nicht löschen=false';
    exception when insufficient_privilege then
        r := r || ' | 12 Clients dürfen nicht löschen=true';
    end;

    raise exception 'ERGEBNIS%', r;
end;
$$;
