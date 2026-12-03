-- Konto löschen. Teil 1 legt die Funktion an (am 30.11.2026 ausgeführt),
-- Teil 2 prüft sie mit erfundenen Nutzern und bricht absichtlich ab, damit
-- nichts davon bleibt. Alle 6 Fälle waren erfüllt.
begin;

-- Haushalte mit weiteren Mitgliedern gehen an das dienstälteste Mitglied,
-- Haushalte ohne andere Mitglieder werden mit allen Daten entfernt.
create or replace function public.delete_account() returns void
language plpgsql security definer set search_path = '' as $$
declare
    me uuid := auth.uid();
    owned record;
    successor uuid;
begin
    if me is null then
        raise exception 'account required';
    end if;

    for owned in
        select household_id from public.household_members
        where user_id = me and role = 'owner'
    loop
        select id into successor from public.household_members
        where household_id = owned.household_id and user_id <> me
        order by created_at, id
        limit 1;

        if successor is null then
            delete from public.households where id = owned.household_id;
            delete from private.household_counters where household_id = owned.household_id;
        else
            update public.household_members set role = 'owner' where id = successor;
        end if;
    end loop;

    -- Profil, Einstellungen und Mitgliedschaften hängen am Nutzer.
    delete from auth.users where id = me;
end;
$$;

revoke all on function public.delete_account() from public, anon;
grant execute on function public.delete_account() to authenticated;

commit;

do $$
declare
    a uuid := gen_random_uuid();
    b uuid := gen_random_uuid();
    shared uuid := gen_random_uuid();
    alone uuid := gen_random_uuid();
    n integer;
    r text := '';
begin
    insert into auth.users (id) values (a), (b);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a)::text, true);
    insert into public.households (id, name) values (shared, 'Gemeinsam');
    insert into public.households (id, name) values (alone, 'Allein');
    insert into public.budgets (id, household_id, name) values (gen_random_uuid(), shared, 'G');
    insert into public.budgets (id, household_id, name) values (gen_random_uuid(), alone, 'A');
    insert into public.household_invitations (household_id, code_hash)
    values (shared, encode(sha256(convert_to('pruefung', 'UTF8')), 'hex'));
    perform set_config('request.jwt.claims', json_build_object('sub', b)::text, true);
    perform public.accept_invitation('pruefung');

    perform set_config('request.jwt.claims', json_build_object('sub', a)::text, true);
    perform public.delete_account();
    perform set_config('role', 'postgres', true);

    select count(*) into n from auth.users where id = a;
    r := r || ' | 1 Konto ist weg=' || (n = 0);
    select count(*) into n from public.households where id = alone;
    r := r || ' | 2 eigener Bereich ist weg=' || (n = 0);
    select count(*) into n from public.budgets where household_id = alone;
    r := r || ' | 3 seine Daten auch=' || (n = 0);
    select count(*) into n from public.budgets where household_id = shared;
    r := r || ' | 4 gemeinsame Daten bleiben=' || (n = 1);
    select count(*) into n from public.household_members
    where household_id = shared and user_id = b and role = 'owner';
    r := r || ' | 5 Mitglied wird Besitzer=' || (n = 1);
    select count(*) into n from public.household_members where user_id = a;
    r := r || ' | 6 keine Mitgliedschaft bleibt=' || (n = 0);

    raise exception 'ERGEBNIS%', r;
end;
$$;
