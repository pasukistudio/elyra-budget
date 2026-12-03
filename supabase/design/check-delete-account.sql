-- Prüft delete-account.sql mit erfundenen Nutzern und bricht absichtlich ab,
-- damit nichts davon bleibt. Erwartet: "ERGEBNIS" mit zwölfmal true.
-- Hinweis: Direktes Löschen aus storage.objects blockiert Supabase (die Datei
-- soll nur über die Storage-API gehen). Das Löschrecht prüft deshalb die
-- Funktion, auf der die Regel beruht.
do $$
declare
    a uuid := gen_random_uuid();
    b uuid := gen_random_uuid();
    shared uuid := gen_random_uuid();
    alone uuid := gen_random_uuid();
    file_alone text;
    file_shared text;
    n integer;
    r text := '';
begin
    file_alone := alone::text || '/' || gen_random_uuid()::text || '/beleg';
    file_shared := shared::text || '/' || gen_random_uuid()::text || '/beleg';
    insert into auth.users (id) values (a), (b);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    insert into public.households (id, name) values (shared, 'Gemeinsam');
    insert into public.households (id, name) values (alone, 'Allein');
    insert into public.budgets (id, household_id, name) values (gen_random_uuid(), shared, 'G');
    insert into public.budgets (id, household_id, name) values (gen_random_uuid(), alone, 'A');
    insert into storage.objects (bucket_id, name) values ('receipts', file_alone);
    insert into storage.objects (bucket_id, name) values ('receipts', file_shared);
    insert into public.household_invitations (household_id, code_hash)
    values (shared, encode(sha256(convert_to('pruefung-konto', 'UTF8')), 'hex'));
    perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
    perform public.accept_invitation('pruefung-konto');

    -- Vorher: Wer weder Mitglied ist noch geht, hat keinen Zugriff.
    r := r || ' | 1 Fremder ohne Merkzettel hat keinen Zugriff=' || (not private.may_handle_receipts(alone));

    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    perform public.delete_account();
    perform set_config('role', 'postgres', true);

    select count(*) into n from auth.users where id = a;
    r := r || ' | 2 Konto ist weg=' || (n = 0);
    select count(*) into n from public.households where id = alone;
    r := r || ' | 3 eigener Bereich ist weg=' || (n = 0);
    select count(*) into n from public.budgets where household_id = shared;
    r := r || ' | 4 gemeinsame Daten bleiben=' || (n = 1);
    select count(*) into n from public.household_members
    where household_id = shared and user_id = b and role = 'owner';
    r := r || ' | 5 Mitglied wird Besitzer=' || (n = 1);
    select count(*) into n from private.pending_receipt_deletions
    where user_id = a and household_id = alone;
    r := r || ' | 6 Merkzettel für den eigenen Bereich=' || (n = 1);
    select count(*) into n from private.pending_receipt_deletions
    where household_id = shared;
    r := r || ' | 7 keiner für den übergebenen Bereich=' || (n = 0);

    -- Nach dem Löschen, mit dem noch gültigen Zugangsschlüssel
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    select count(*) into n from storage.objects where bucket_id = 'receipts' and name = file_alone;
    r := r || ' | 8 Gegangener sieht die Datei des gelöschten Bereichs noch=' || (n = 1);
    r := r || ' | 9 und darf sie entfernen=' || private.may_handle_receipts(alone);
    select count(*) into n from storage.objects where bucket_id = 'receipts' and name = file_shared;
    r := r || ' | 10 aber nicht die des übergebenen Bereichs=' || (n = 0 and not private.may_handle_receipts(shared));

    perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
    select count(*) into n from storage.objects where bucket_id = 'receipts' and name = file_alone;
    r := r || ' | 11 Fremder sieht auch jetzt nichts=' || (n = 0 and not private.may_handle_receipts(alone));

    -- Aufräumen durch die App
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    perform public.finish_account_deletion();
    r := r || ' | 12 danach kein Zugriff mehr=' || (not private.may_handle_receipts(alone));

    raise exception 'ERGEBNIS%', r;
end;
$$;
