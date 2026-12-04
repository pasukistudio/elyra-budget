-- Prüft delete-household.sql mit erfundenen Nutzern und bricht absichtlich ab,
-- damit nichts davon bleibt. Erwartet: "ERGEBNIS" mit neunmal true.
-- Hinweis: Direktes Löschen aus storage.objects blockiert Supabase (die Datei
-- soll nur über die Storage-API gehen). Das Löschrecht prüft deshalb die
-- Funktion, auf der die Regel beruht.
do $$
declare
    a uuid := gen_random_uuid();
    b uuid := gen_random_uuid();
    eins uuid := gen_random_uuid();
    zwei uuid := gen_random_uuid();
    datei text;
    n integer;
    r text := '';
begin
    datei := eins::text || '/' || gen_random_uuid()::text || '/beleg';
    insert into auth.users (id) values (a), (b);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    insert into public.households (id, name) values (eins, 'Eins');
    insert into public.households (id, name) values (zwei, 'Zwei');
    insert into public.budgets (id, household_id, name) values (gen_random_uuid(), eins, 'E');
    insert into storage.objects (bucket_id, name) values ('receipts', datei);
    insert into public.household_invitations (household_id, code_hash)
    values (eins, encode(sha256(convert_to('pruefung-bereich', 'UTF8')), 'hex'));
    perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
    perform public.accept_invitation('pruefung-bereich');

    -- Ein Mitglied, das nicht Besitzer ist, darf nicht löschen.
    begin
        perform public.delete_household_noted(eins);
        r := r || ' | 1 Mitglied darf nicht löschen=false';
    exception when others then
        r := r || ' | 1 Mitglied darf nicht löschen=true';
    end;

    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    perform public.delete_household_noted(eins);
    perform public.delete_household_noted(zwei);
    perform set_config('role', 'postgres', true);

    select count(*) into n from public.households where id = eins;
    r := r || ' | 2 Bereich ist weg=' || (n = 0);
    select count(*) into n from private.household_counters where household_id = eins;
    r := r || ' | 3 Zähler ist weg=' || (n = 0);
    select count(*) into n from private.pending_receipt_deletions where household_id = eins and user_id = a;
    r := r || ' | 4 Merkzettel für den Besitzer=' || (n = 1);

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    r := r || ' | 5 Besitzer darf die Dateien noch entfernen=' || private.may_handle_receipts(eins);
    select count(*) into n from storage.objects where bucket_id = 'receipts' and name = datei;
    r := r || ' | 6 und sieht sie noch=' || (n = 1);

    perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
    select count(*) into n from storage.objects where bucket_id = 'receipts' and name = datei;
    r := r || ' | 7 früheres Mitglied hat keinen Zugriff=' || (n = 0 and not private.may_handle_receipts(eins));

    -- Aufräumen durch die App, nur für den einen Bereich
    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    perform public.finish_household_deletion(eins);
    r := r || ' | 8 danach kein Zugriff mehr=' || (not private.may_handle_receipts(eins));
    r := r || ' | 9 der andere Merkzettel bleibt=' || private.may_handle_receipts(zwei);

    raise exception 'ERGEBNIS%', r;
end;
$$;
