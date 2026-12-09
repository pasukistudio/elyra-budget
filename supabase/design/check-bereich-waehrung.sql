-- Prüft bereich-waehrung.sql mit erfundenen Nutzern und bricht absichtlich ab,
-- damit nichts davon bleibt. Erwartet: "ERGEBNIS" mit zehnmal true.
-- Nur ausführen, nachdem bereich-waehrung.sql freigegeben und ausgeführt ist.
do $$
declare
    a uuid := gen_random_uuid();
    b uuid := gen_random_uuid();
    c uuid := gen_random_uuid();
    area uuid := gen_random_uuid();
    pound uuid := gen_random_uuid();
    value text;
    preview record;
    n integer;
    ok boolean;
    r text := '';
begin
    insert into auth.users (id) values (a), (b), (c);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a)::text, true);

    -- 1 Ohne Angabe gilt EUR (ältere Apps schicken die Spalte nicht).
    insert into public.households (id, name) values (area, 'Haushalt');
    select currency into value from public.households where id = area;
    r := r || ' | 1 Standard EUR=' || (value = 'EUR');

    -- 2 Beim Anlegen darf die App eine Währung mitschicken.
    insert into public.households (id, name, currency) values (pound, 'Urlaub', 'GBP');
    select currency into value from public.households where id = pound;
    r := r || ' | 2 anlegen mit GBP=' || (value = 'GBP');

    -- 3 Der Besitzer darf ändern.
    update public.households set currency = 'USD' where id = area;
    select currency into value from public.households where id = area;
    r := r || ' | 3 Besitzer ändert=' || (value = 'USD');

    -- 4 Unbekannte Währung wird abgelehnt.
    ok := false;
    begin
        update public.households set currency = 'JPY' where id = area;
    exception when check_violation then
        ok := true;
    end;
    r := r || ' | 4 unbekannter Code abgelehnt=' || ok;

    -- Mitglied b über eine Einladung.
    insert into public.household_invitations (household_id, code_hash)
    values (area, encode(sha256(convert_to('waehrung-1', 'UTF8')), 'hex'));

    -- 5 Die Vorschau zeigt Name und Währung, ohne beizutreten.
    perform set_config('request.jwt.claims', json_build_object('sub', b)::text, true);
    select * into preview from public.invitation_preview('waehrung-1');
    select count(*) into n from public.household_members where household_id = area and user_id = b;
    r := r || ' | 5 Vorschau ohne Beitritt=' || (preview.name = 'Haushalt' and preview.currency = 'USD' and n = 0);

    -- 6 Ein falscher Code zeigt nichts.
    select count(*) into n from public.invitation_preview('falsch');
    r := r || ' | 6 falscher Code leer=' || (n = 0);

    perform public.accept_invitation('waehrung-1');

    -- 7 Das Mitglied liest die Währung.
    select currency into value from public.households where id = area;
    r := r || ' | 7 Mitglied liest=' || (value = 'USD');

    -- 8 Das Mitglied darf sie nicht ändern.
    ok := false;
    begin
        update public.households set currency = 'EUR' where id = area;
    exception when others then
        ok := true;
    end;
    select currency into value from public.households where id = area;
    r := r || ' | 8 Mitglied ändert nicht=' || (ok and value = 'USD');

    -- 9 Das Mitglied darf anderes ändern; ein Upsert mit gleichem Wert oder
    -- ohne die Spalte lässt die Währung stehen.
    update public.households set name = 'Neu' where id = area;
    insert into public.households (id, name) values (area, 'Neu2')
    on conflict (id) do update set name = excluded.name;
    select currency into value from public.households where id = area;
    select name into preview from public.households where id = area;
    r := r || ' | 9 Name ändern, Währung bleibt=' || (value = 'USD' and preview.name = 'Neu2');

    -- 10 Ein Nutzer ohne Einladung erfährt aus der Vorschau nichts über
    -- bereits angenommene Einladungen.
    perform set_config('request.jwt.claims', json_build_object('sub', c)::text, true);
    select count(*) into n from public.invitation_preview('waehrung-1');
    r := r || ' | 10 angenommene Einladung leer=' || (n = 0);

    raise exception 'ERGEBNIS%', r;
end;
$$;
