-- Prüft purge-unconfirmed.sql (die Funktion muss schon da sein) mit erfundenen
-- Nutzern und bricht absichtlich ab, damit nichts davon bleibt.
-- Erwartet: "ERGEBNIS" mit viermal true.
do $$
declare
    old_open uuid := gen_random_uuid();
    old_confirmed uuid := gen_random_uuid();
    new_open uuid := gen_random_uuid();
    old_member uuid := gen_random_uuid();
    area uuid := gen_random_uuid();
    r text := '';
begin
    insert into auth.users (id, email, created_at, email_confirmed_at) values
        (old_open, 'a@pruefung.invalid', now() - interval '2 days', null),
        (old_confirmed, 'b@pruefung.invalid', now() - interval '2 days', now() - interval '2 days'),
        (new_open, 'c@pruefung.invalid', now() - interval '1 hour', null),
        (old_member, 'd@pruefung.invalid', now() - interval '2 days', null);
    -- Beim Anlegen eines Haushalts trägt ein Auslöser den Ersteller als Besitzer ein.
    perform set_config('request.jwt.claims', json_build_object('sub', old_member)::text, true);
    insert into public.households (id, name) values (area, 'Prüfung');

    perform private.purge_unconfirmed();

    r := r || ' | 1 alt und unbestätigt ist weg='
        || not exists (select 1 from auth.users where id = old_open);
    r := r || ' | 2 bestätigt bleibt='
        || exists (select 1 from auth.users where id = old_confirmed);
    r := r || ' | 3 neu und unbestätigt bleibt='
        || exists (select 1 from auth.users where id = new_open);
    r := r || ' | 4 mit Haushalt bleibt='
        || exists (select 1 from auth.users where id = old_member);

    raise exception 'ERGEBNIS%', r;
end;
$$;
