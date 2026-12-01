-- Bewusst neu Angelegtes mit derselben ID darf wieder erscheinen (Monatsbudget,
-- manuell gebuchte Fixkosten). Ersetzt die Funktion aus sync.sql. Am 01.12.2026 einmalig
-- ausgeführt, alle vier Prüffälle erfüllt. Nicht erneut ausführen.
--
-- Gelöschtes bleibt gelöscht, wenn eine Änderung "deleted_at" nicht erwähnt
-- (veraltetes Gerät). Nur ein ausdrückliches "deleted_at": null hebt die
-- Löschung auf.
create or replace function private.stamp_change() returns trigger
language plpgsql security definer set search_path = '' as $$
declare household uuid := (to_jsonb(new) ->> tg_argv[0])::uuid;
begin
    insert into private.household_counters as c (household_id, seq)
    values (household, 1)
    on conflict (household_id) do update set seq = c.seq + 1
    returning c.seq into new.change_seq;

    if tg_op = 'UPDATE' and old.deleted_at is not null and new.deleted_at is not null then
        new.deleted_at := old.deleted_at;
    end if;
    return new;
end;
$$;
