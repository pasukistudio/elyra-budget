-- Prüft revive-deleted.sql mit einem erfundenen Nutzer und bricht absichtlich
-- ab, damit nichts davon bleibt. Erwartet: "ERGEBNIS" mit viermal true.
do $$
declare
    a uuid := gen_random_uuid();
    area uuid := gen_random_uuid();
    entry uuid := gen_random_uuid();
    n integer;
    r text := '';
begin
    insert into auth.users (id) values (a);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a)::text, true);
    insert into public.households (id, name) values (area, 'Prüfung');
    insert into public.monthly_allocations (id, household_id, month, amount)
    values (entry, area, date_trunc('month', now())::date, 1);
    update public.monthly_allocations set deleted_at = now() where id = entry;

    -- So schreibt die App: einfügen, bei vorhandener ID ändern.
    insert into public.monthly_allocations (id, household_id, month, amount)
    values (entry, area, date_trunc('month', now())::date, 2)
    on conflict (id) do update set amount = excluded.amount;
    select count(*) into n from public.monthly_allocations
    where id = entry and deleted_at is not null;
    r := r || ' | 1 ohne Angabe bleibt gelöscht=' || (n = 1);

    update public.monthly_allocations set deleted_at = now() + interval '1 day'
    where id = entry;
    select count(*) into n from public.monthly_allocations
    where id = entry and deleted_at <= now();
    r := r || ' | 2 der Löschzeitpunkt bleibt=' || (n = 1);

    insert into public.monthly_allocations (id, household_id, month, amount, deleted_at)
    values (entry, area, date_trunc('month', now())::date, 3, null)
    on conflict (id) do update
    set amount = excluded.amount, deleted_at = excluded.deleted_at;
    select count(*) into n from public.monthly_allocations
    where id = entry and deleted_at is null and amount = 3;
    r := r || ' | 3 ausdrücklich neu erscheint wieder=' || (n = 1);

    update public.monthly_allocations set deleted_at = now() where id = entry;
    select count(*) into n from public.monthly_allocations
    where id = entry and deleted_at is not null;
    r := r || ' | 4 und lässt sich wieder löschen=' || (n = 1);

    raise exception 'ERGEBNIS%', r;
end;
$$;
