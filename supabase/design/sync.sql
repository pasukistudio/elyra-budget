-- Ergänzt schema.sql um das, was der eigene Abgleich braucht (siehe sync.md).
-- Am 30.11.2026 einmalig ausgeführt. Nicht erneut ausführen.

begin;

drop publication if exists powersync;

create table private.household_counters (
    household_id uuid primary key,
    seq bigint not null default 0
);
-- Ohne Regeln: Zugriff nur über die Funktionen mit "security definer".
alter table private.household_counters enable row level security;

-- Vergibt die nächste Nummer des Haushalts. Die gesperrte Zählerzeile sorgt
-- dafür, dass Nummern in Vergabereihenfolge sichtbar werden.
create function private.stamp_change() returns trigger
language plpgsql security definer set search_path = '' as $$
declare household uuid := (to_jsonb(new) ->> tg_argv[0])::uuid;
begin
    insert into private.household_counters as c (household_id, seq)
    values (household, 1)
    on conflict (household_id) do update set seq = c.seq + 1
    returning c.seq into new.change_seq;

    -- Gelöschtes bleibt gelöscht.
    if tg_op = 'UPDATE' and old.deleted_at is not null then
        new.deleted_at := old.deleted_at;
    end if;
    return new;
end;
$$;

do $$
declare t text;
begin
    foreach t in array array[
        'households','monthly_allocations','budgets','fixed_costs',
        'savings_goals','savings_contributions','transactions'
    ] loop
        execute format(
            'alter table public.%I
                 add column change_seq bigint not null default 0,
                 add column deleted_at timestamptz', t);
        execute format(
            'create trigger stamp_change before insert or update on public.%I
             for each row execute function private.stamp_change(%L)',
            t, case when t = 'households' then 'id' else 'household_id' end);
        if t <> 'households' then
            execute format('create index on public.%I (household_id, change_seq)', t);
            -- Clients löschen nicht mehr hart.
            execute format('revoke delete on public.%I from authenticated', t);
        end if;
    end loop;
end;
$$;

-- Nur der Besitzer darf einen Haushalt als gelöscht markieren.
create function private.guard_household_deletion() returns trigger
language plpgsql set search_path = '' as $$
begin
    if new.deleted_at is distinct from old.deleted_at
       and not private.is_owner(old.id) then
        raise exception 'only the owner can delete a household';
    end if;
    return new;
end;
$$;

create trigger guard_household_deletion before update on public.households
for each row execute function private.guard_household_deletion();

revoke delete on public.households from authenticated;

create function public.household_seq(household uuid) returns bigint
language sql stable security definer set search_path = '' as $$
    select coalesce(
        (select seq from private.household_counters where household_id = household), 0)
    where private.is_member(household);
$$;

revoke all on function public.household_seq(uuid) from public, anon;
grant execute on function public.household_seq(uuid) to authenticated;

commit;
