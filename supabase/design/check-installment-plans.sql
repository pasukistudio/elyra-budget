-- Prüft installment-plans.sql mit erfundenen Nutzern und bricht absichtlich
-- ab, damit nichts davon bleibt. Erwartet: "ERGEBNIS" mit elfmal true.
-- Fall 10 leert im Lauf auch alle anderen gelöschten Einträge (wird mit
-- zurückgenommen, sperrt aber kurz deren Zähler): zu ruhiger Zeit ausführen.
do $$
declare
    a uuid := gen_random_uuid();
    b uuid := gen_random_uuid();
    area uuid := gen_random_uuid();
    other uuid := gen_random_uuid();
    budget uuid := gen_random_uuid();
    foreign_budget uuid := gen_random_uuid();
    plan uuid := gen_random_uuid();
    seq bigint;
    n integer;
    r text := '';
begin
    insert into auth.users (id) values (a), (b);
    perform set_config('role', 'authenticated', true);

    -- B hat einen eigenen Bereich mit Budget.
    perform set_config('request.jwt.claims', json_build_object('sub', b)::text, true);
    insert into public.households (id, name) values (other, 'Fremd');
    insert into public.budgets (id, household_id, name) values (foreign_budget, other, 'F');

    perform set_config('request.jwt.claims', json_build_object('sub', a)::text, true);
    insert into public.households (id, name) values (area, 'Prüfung');
    insert into public.budgets (id, household_id, name) values (budget, area, 'B');
    seq := public.household_seq(area);
    insert into public.installment_plans
        (id, household_id, budget_id, title, amount, total_amount, anchor_date)
    values (plan, area, budget, 'Sofa', 100, 1000, current_date);
    select count(*) into n from public.installment_plans where id = plan and change_seq > seq;
    r := r || ' | 1 Mitglied legt an, Zähler läuft=' || (n = 1);

    begin
        insert into public.installment_plans (id, household_id, budget_id, title, anchor_date)
        values (gen_random_uuid(), area, foreign_budget, 'X', current_date);
        set constraints all immediate;
        r := r || ' | 2 fremdes Budget wird abgelehnt=false';
    exception when foreign_key_violation then
        r := r || ' | 2 fremdes Budget wird abgelehnt=true';
    end;
    set constraints all deferred;

    perform set_config('request.jwt.claims', json_build_object('sub', b)::text, true);
    select count(*) into n from public.installment_plans where id = plan;
    r := r || ' | 3 Fremde sehen nichts=' || (n = 0);
    update public.installment_plans set title = 'gekapert' where id = plan;
    get diagnostics n = row_count;
    r := r || ' | 4 Fremde ändern nichts=' || (n = 0);
    begin
        insert into public.installment_plans (id, household_id, title, anchor_date)
        values (gen_random_uuid(), area, 'X', current_date);
        r := r || ' | 5 Fremde legen nichts an=false';
    exception when insufficient_privilege then
        r := r || ' | 5 Fremde legen nichts an=true';
    end;
    -- Eine bekannte ID lässt sich auch nicht in den eigenen Bereich holen.
    begin
        insert into public.installment_plans (id, household_id, title, anchor_date)
        values (plan, other, 'geholt', current_date)
        on conflict (id) do update set household_id = excluded.household_id;
        r := r || ' | 6 fremde ID wird nicht übernommen=false';
    exception when insufficient_privilege then
        r := r || ' | 6 fremde ID wird nicht übernommen=true';
    end;

    perform set_config('role', 'anon', true);
    begin
        select count(*) into n from public.installment_plans;
        r := r || ' | 7 ohne Anmeldung kein Zugriff=false';
    exception when insufficient_privilege then
        r := r || ' | 7 ohne Anmeldung kein Zugriff=true';
    end;

    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims', json_build_object('sub', a)::text, true);
    begin
        delete from public.installment_plans where id = plan;
        r := r || ' | 8 hartes Löschen verboten=false';
    exception when insufficient_privilege then
        r := r || ' | 8 hartes Löschen verboten=true';
    end;
    update public.installment_plans set deleted_at = now() where id = plan;
    -- Ein veraltetes Gerät schickt eine andere Löschzeit: die erste bleibt.
    update public.installment_plans set deleted_at = now() + interval '1 day' where id = plan;
    select count(*) into n from public.installment_plans where id = plan and deleted_at = now();
    r := r || ' | 9 Gelöschtes bleibt gelöscht=' || (n = 1);

    perform set_config('role', 'postgres', true);
    perform private.purge_deleted(interval '0');
    select count(*) into n from public.installment_plans
    where id = plan and title = '' and amount = 0 and total_amount = 0 and budget_id is null;
    r := r || ' | 10 Inhalt wird geleert, die Markierung bleibt=' || (n = 1);

    begin
        delete from public.households where id = area;
        select count(*) into n from public.installment_plans where household_id = area;
        r := r || ' | 11 Bereich löschen nimmt die Pläne mit=' || (n = 0);
    exception when foreign_key_violation then
        r := r || ' | 11 Bereich löschen nimmt die Pläne mit=false';
    end;

    raise exception 'ERGEBNIS%', r;
end;
$$;
