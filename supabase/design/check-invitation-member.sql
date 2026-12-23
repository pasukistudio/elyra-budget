-- Prüft invitation-member.sql mit erfundenen Nutzern. Der Block endet immer mit
-- einer Ausnahme, deshalb bleibt nichts gespeichert. Die Meldung ist das Ergebnis.
do $$
declare
    a uuid := gen_random_uuid();
    b uuid := gen_random_uuid();
    c uuid := gen_random_uuid();
    h uuid := gen_random_uuid();
    n integer;
    r text := '';
begin
    insert into auth.users (id) values (a), (b), (c);
    perform set_config('role', 'authenticated', true);

    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    insert into public.households (id, name) values (h, 'Test');
    -- Als Verwaltung der Datenbank angelegt, damit die Pro-Regel hier nicht stört.
    perform set_config('role', 'postgres', true);
    insert into public.household_invitations (household_id, code_hash, created_by)
    values (h, encode(sha256(convert_to('mitglied-1', 'UTF8')), 'hex'), a),
           (h, encode(sha256(convert_to('mitglied-2', 'UTF8')), 'hex'), a);
    perform set_config('role', 'authenticated', true);

    r := r || ' | 1 eigener Code nennt den Bereich=' || (public.accept_invitation('mitglied-1') = h);
    select count(*) into n from public.household_invitations where household_id = h and accepted_at is null;
    r := r || ' | 2 eigener Code bleibt offen=' || (n = 2);

    perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
    r := r || ' | 3 B tritt bei=' || (public.accept_invitation('mitglied-1') = h);
    r := r || ' | 4 B öffnet den zweiten Code=' || (public.accept_invitation('mitglied-2') = h);

    perform set_config('request.jwt.claims', json_build_object('sub', c, 'role', 'authenticated')::text, true);
    begin
        perform public.accept_invitation('mitglied-1');
        r := r || ' | 5 benutzter Code gilt nicht mehr=false';
    exception when others then r := r || ' | 5 benutzter Code gilt nicht mehr=true';
    end;
    r := r || ' | 6 zweiter Code gilt noch für C=' || (public.accept_invitation('mitglied-2') = h);
    select count(*) into n from public.household_members where household_id = h;
    r := r || ' | 7 drei Mitglieder=' || (n = 3);

    perform set_config('role', 'anon', true);
    begin
        perform public.accept_invitation('mitglied-2');
        r := r || ' | 8 ohne Anmeldung kein Zugriff=false';
    exception when insufficient_privilege then r := r || ' | 8 ohne Anmeldung kein Zugriff=true';
    end;

    raise exception 'ERGEBNIS%', r;
end;
$$;
