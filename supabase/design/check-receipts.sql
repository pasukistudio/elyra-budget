-- Prüft die Regeln für Belege mit erfundenen Nutzern. Der Block endet immer
-- mit einer Ausnahme, deshalb bleibt nichts gespeichert. Die Meldung ist das
-- Ergebnis. Am 01.12.2026 waren alle 4 Fälle erfüllt.
do $$
declare
    a uuid := gen_random_uuid();
    b uuid := gen_random_uuid();
    h uuid := gen_random_uuid();
    file text;
    n integer;
    r text := '';
begin
    file := h::text || '/' || gen_random_uuid()::text || '/beleg';
    insert into auth.users (id) values (a), (b);
    perform set_config('role', 'authenticated', true);

    perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
    insert into public.households (id, name) values (h, 'Test');
    insert into storage.objects (bucket_id, name) values ('receipts', file);
    select count(*) into n from storage.objects where bucket_id = 'receipts' and name = file;
    r := r || ' | 1 Mitglied legt ab und sieht=' || (n = 1);

    -- Ein voller Haushalt nimmt nichts mehr an.
    perform set_config('role', 'postgres', true);
    update storage.objects set metadata = '{"size": 1073741824}'
    where bucket_id = 'receipts' and name = file;
    perform set_config('role', 'authenticated', true);
    begin
        insert into storage.objects (bucket_id, name) values ('receipts', h::text || '/x/zuviel');
        r := r || ' | 2 voller Haushalt nimmt nichts an=false';
    exception when others then r := r || ' | 2 voller Haushalt nimmt nichts an=true';
    end;

    perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
    select count(*) into n from storage.objects where bucket_id = 'receipts' and name = file;
    r := r || ' | 3 Fremder sieht nichts=' || (n = 0);
    begin
        insert into storage.objects (bucket_id, name) values ('receipts', h::text || '/x/einbruch');
        r := r || ' | 4 Fremder kann nichts ablegen=false';
    exception when others then r := r || ' | 4 Fremder kann nichts ablegen=true';
    end;

    raise exception 'ERGEBNIS%', r;
end;
$$;
