-- Prüft area-ownership.sql mit erfundenen Nutzern und bricht absichtlich ab,
-- damit nichts davon bleibt. Erwartet: "ERGEBNIS" mit neunmal true.
do $$
declare
    a uuid := gen_random_uuid();
    b uuid := gen_random_uuid();
    area uuid := gen_random_uuid();
    other uuid := gen_random_uuid();
    budget uuid := gen_random_uuid();
    cost uuid := gen_random_uuid();
    goal uuid := gen_random_uuid();
    n integer;
    r text := '';
begin
    insert into auth.users (id) values (a), (b);
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a)::text, true);

    -- Zwei Bereiche mit allen Verknüpfungen, damit auch diese mitgeprüft sind.
    insert into public.households (id, name) values (area, 'Weg');
    insert into public.households (id, name) values (other, 'Bleibt');
    insert into public.budgets (id, household_id, name) values (budget, area, 'B');
    insert into public.budgets (id, household_id, name) values (gen_random_uuid(), other, 'C');
    insert into public.fixed_costs (id, household_id, budget_id, title, anchor_date)
    values (cost, area, budget, 'F', current_date);
    insert into public.savings_goals (id, household_id, budget_id, fixed_cost_id, name, anchor_date)
    values (goal, area, budget, cost, 'S', current_date);
    insert into public.savings_contributions (id, household_id, savings_goal_id, amount, booked_at)
    values (gen_random_uuid(), area, goal, 1, now());
    insert into public.transactions (id, household_id, budget_id, title, amount, booked_at)
    values (gen_random_uuid(), area, budget, 'T', 1, now());
    insert into public.household_invitations (household_id, code_hash)
    values (area, encode(sha256(convert_to('pruefung-1', 'UTF8')), 'hex'));
    perform set_config('request.jwt.claims', json_build_object('sub', b)::text, true);
    perform public.accept_invitation('pruefung-1');

    -- Als Mitglied
    r := r || ' | 1 Mitglied darf nicht löschen=' || (not public.can_delete_household(area));
    begin
        perform public.delete_household(area);
        r := r || ' | 2 Löschen abgelehnt=false';
    exception when raise_exception then
        r := r || ' | 2 Löschen abgelehnt=true';
    end;
    begin
        perform public.transfer_household(area, b);
        r := r || ' | 3 Übernehmen abgelehnt=false';
    exception when raise_exception then
        r := r || ' | 3 Übernehmen abgelehnt=true';
    end;

    -- Als Besitzer abgeben
    perform set_config('request.jwt.claims', json_build_object('sub', a)::text, true);
    begin
        perform public.transfer_household(area, gen_random_uuid());
        r := r || ' | 4 nur an Mitglieder=false';
    exception when raise_exception then
        r := r || ' | 4 nur an Mitglieder=true';
    end;
    perform public.transfer_household(area, b);
    r := r || ' | 5 bisheriger Besitzer ist nur Mitglied=' || (not public.can_delete_household(area));
    perform set_config('request.jwt.claims', json_build_object('sub', b)::text, true);
    r := r || ' | 6 Nachfolger ist Besitzer=' || public.can_delete_household(area);

    -- Als neuer Besitzer löschen
    perform public.delete_household(area);
    set constraints all immediate;
    perform set_config('role', 'postgres', true);
    select count(*) into n from public.households where id = area;
    r := r || ' | 7 Bereich ist weg=' || (n = 0);
    select (select count(*) from public.budgets where household_id = area)
         + (select count(*) from public.fixed_costs where household_id = area)
         + (select count(*) from public.savings_goals where household_id = area)
         + (select count(*) from public.savings_contributions where household_id = area)
         + (select count(*) from public.transactions where household_id = area)
         + (select count(*) from public.household_members where household_id = area)
         + (select count(*) from private.household_counters where household_id = area)
    into n;
    r := r || ' | 8 seine Daten auch=' || (n = 0);
    select count(*) into n from public.budgets where household_id = other;
    r := r || ' | 9 anderer Bereich bleibt=' || (n = 1);

    raise exception 'ERGEBNIS%', r;
end;
$$;
