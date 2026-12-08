-- Pro-Status auf dem Server, Schritt 1: Datenbank in der Schattenphase (#229).
-- Entwurf vom 08.12.2026, noch nicht ausgeführt. Begründung und Regeln:
-- pro-pruefung.md. Prüfung: check-pro-pruefung.sql (bricht absichtlich ab).
--
-- Für Nutzer ändert sich hiermit nichts:
--   * keine Zugriffsregel (RLS) wird angelegt oder geändert,
--   * der Schalter private.pro_config.enforce steht auf false,
--   * die Trigger an household_members fangen jeden eigenen Fehler ab, damit
--     Beitreten, Verlassen, Bereich anlegen und Konto löschen nie daran
--     scheitern.
-- Die spätere Scharfschaltung liegt getrennt in pro-pruefung-scharf.sql
-- (NOCH NICHT AUSFÜHREN).
--
-- Kann beliebig oft ausgeführt werden. Ein erneuter Lauf lässt Käufe,
-- Ausnahmen, Tester und Einstellungen stehen und rechnet alle Bereiche neu.
-- Setzt schema.sql, sync.sql und purge-deleted.sql (pg_cron) voraus.
begin;

-- Tabellen ----------------------------------------------------------------
-- Alle im Schema private, mit eingeschaltetem RLS und ohne Regeln: Clients
-- (anon, authenticated) kommen weder lesend noch schreibend heran. Geschrieben
-- wird später nur von den Edge Functions (Schritt 2) über eigene Funktionen
-- und von Hand im Dashboard.

-- Ein Eintrag je Kauf (Abo oder Lifetime), unabhängig vom Konto.
create table if not exists private.pro_purchases (
    original_transaction_id text primary key,
    store text not null default 'apple' check (store in ('apple', 'google')),
    environment text not null check (environment in ('Production', 'Sandbox')),
    product_id text not null,
    kind text not null check (kind in ('subscription', 'lifetime')),
    -- Der letzte Verknüpfende gewinnt (Entscheidung 5). Beim Konto-Löschen
    -- bleibt der Kauf und kann sich mit einem neuen Konto verknüpfen.
    user_id uuid references auth.users(id) on delete set null,
    linked_at timestamptz,
    expires_at timestamptz,           -- null bei Lifetime
    grace_expires_at timestamptz,     -- Apples Zahlungs-Kulanz (Billing Grace)
    is_trial boolean not null default false,
    auto_renew boolean,
    revoked_at timestamptz,           -- Rückerstattung oder Widerruf
    ownership text not null default 'PURCHASED'
        check (ownership in ('PURCHASED', 'FAMILY_SHARED')),
    last_signed_at timestamptz not null,          -- Stand der letzten Meldung
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);
create index if not exists pro_purchases_user_id_idx on private.pro_purchases (user_id);

-- Schon verarbeitete Meldungen (Apple wiederholt, Reihenfolge nicht garantiert).
-- Kein Verweis auf pro_purchases: Eine Meldung kann vor dem Kauf eintreffen.
create table if not exists private.apple_notifications (
    notification_uuid uuid primary key,
    original_transaction_id text,
    environment text check (environment in ('Production', 'Sandbox')),
    type text not null,
    subtype text,
    signed_at timestamptz not null,
    received_at timestamptz not null default now()
);
create index if not exists apple_notifications_transaction_idx
    on private.apple_notifications (original_transaction_id);

-- Ausnahmen von Hand (Support, Kulanz). Heben Pro nur an, senken es nie.
create table if not exists private.pro_overrides (
    user_id uuid primary key references auth.users(id) on delete cascade,
    pro_until timestamptz not null,   -- 'infinity' erlaubt
    note text not null default '',
    created_at timestamptz not null default now()
);

-- Freigegebene Tester: Nur für sie zählen Käufe aus der Sandbox (TestFlight).
-- Es gibt nur ein Supabase-Projekt, sonst könnte jeder TestFlight-Kauf das
-- Teilen freischalten.
create table if not exists private.pro_testers (
    user_id uuid primary key references auth.users(id) on delete cascade,
    note text not null default '',
    created_at timestamptz not null default now()
);

-- Einstellungen und Notschalter, genau eine Zeile.
create table if not exists private.pro_config (
    id boolean primary key default true check (id),
    enforce boolean not null default false,       -- false = nie sperren
    enforced_since timestamptz,                   -- setzt der Trigger beim Einschalten
    -- Kulanz nach Ablauf von Pro. Ein Zeitraum statt ganzer Tage, damit sich
    -- die Frist zum Testen auf Minuten verkürzen lässt.
    grace interval not null default interval '7 days' check (grace >= interval '0'),
    updated_at timestamptz not null default now()
);
insert into private.pro_config (id) values (true) on conflict (id) do nothing;

-- Je Haushalt: geteilt? und bis wann offen? Wird bei Ereignissen und jede
-- Nacht neu berechnet (unten), nie von Clients geschrieben.
create table if not exists private.household_sharing (
    household_id uuid primary key references public.households(id) on delete cascade,
    shared boolean not null default false,   -- mehr als ein Mitglied
    shared_since timestamptz,                -- Beitritt des zweiten Mitglieds
    pro_until timestamptz,                   -- spätestes "Pro bis" der Mitglieder
    open_until timestamptz,                  -- null = nicht geteilt, nie gesperrt
    refreshed_at timestamptz not null default now()
);

do $$
declare t text;
begin
    foreach t in array array[
        'pro_purchases', 'apple_notifications', 'pro_overrides', 'pro_testers',
        'pro_config', 'household_sharing'
    ] loop
        execute format('alter table private.%I enable row level security', t);
        execute format('revoke all on private.%I from public, anon, authenticated', t);
    end loop;
end;
$$;

-- "Pro bis" ---------------------------------------------------------------

-- Je Kauf:
--   widerrufen oder erstattet -> revoked_at (liegt in der Vergangenheit)
--   Lifetime                  -> 'infinity'
--   Abo                       -> greatest(expires_at, grace_expires_at)
-- Je Nutzer das Maximum über seine Käufe (nur selbst gekauft, nur Production,
-- Sandbox nur für Tester) und seine Ausnahme. null = nie Pro.
create or replace function private.pro_until(person uuid) returns timestamptz
language sql stable security definer set search_path = '' as $$
    select max(x.until) from (
        select case
                   when p.revoked_at is not null then p.revoked_at
                   when p.kind = 'lifetime' then 'infinity'::timestamptz
                   else greatest(p.expires_at, p.grace_expires_at)
               end as until
        from private.pro_purchases p
        where p.user_id = person
          and p.ownership = 'PURCHASED'
          and (p.environment = 'Production'
               or exists (select 1 from private.pro_testers t where t.user_id = person))
        union all
        select o.pro_until from private.pro_overrides o where o.user_id = person
    ) x;
$$;

create or replace function private.has_pro(person uuid) returns boolean
language sql stable security definer set search_path = '' as $$
    select coalesce(private.pro_until(person) > now(), false);
$$;

-- Neu berechnen -----------------------------------------------------------

-- open_until = greatest(
--     spätestes "Pro bis" der Mitglieder + Kulanz,
--     greatest(shared_since, enforced_since) + Kulanz)
-- Der zweite Teil gibt jedem geteilten Bereich mindestens die Kulanz ab dem
-- Beitritt des zweiten Mitglieds und ab dem Scharfschalten (Entscheidung 3).
-- In der Schattenphase (enforced_since leer) zählt nur der Beitritt; so zeigt
-- die Schattenphase, was ohne Übergangsfrist gelten würde.
create or replace function private.refresh_sharing(target uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
    cfg private.pro_config;
    members integer;
    since timestamptz;
    best timestamptz;
    until timestamptz;
begin
    -- Bereich wird gerade gelöscht oder existiert nicht: nichts anlegen.
    if target is null
       or not exists (select 1 from public.households h where h.id = target) then
        return;
    end if;

    -- Zeile anlegen und sperren, damit gleichzeitige Beitritte nacheinander
    -- rechnen und keiner das Ergebnis des anderen überschreibt.
    insert into private.household_sharing (household_id) values (target)
    on conflict (household_id) do nothing;
    perform 1 from private.household_sharing s where s.household_id = target for update;

    select * into cfg from private.pro_config c where c.id;

    select count(*) into members
    from public.household_members m where m.household_id = target;

    select m.created_at into since
    from public.household_members m where m.household_id = target
    order by m.created_at, m.id
    offset 1 limit 1;

    select max(private.pro_until(m.user_id)) into best
    from public.household_members m where m.household_id = target;

    if members > 1 then
        until := greatest(
            best + coalesce(cfg.grace, interval '7 days'),
            greatest(since, coalesce(cfg.enforced_since, '-infinity'))
                + coalesce(cfg.grace, interval '7 days'));
    end if;

    update private.household_sharing s set
        shared = members > 1,
        shared_since = case when members > 1 then since end,
        pro_until = best,
        open_until = until,
        refreshed_at = now()
    where s.household_id = target;
end;
$$;

-- Wie oben, aber ein Fehler bricht nie den Schreibvorgang ab, der das
-- Ereignis ausgelöst hat. Was hier ausfällt, holt der nächtliche Lauf nach.
create or replace function private.try_refresh_sharing(target uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
    perform private.refresh_sharing(target);
exception when others then
    raise warning 'refresh_sharing(%) failed: % (%)', target, sqlerrm, sqlstate;
end;
$$;

-- Alle Bereiche eines Nutzers (nach Kauf, Ausnahme, Tester).
create or replace function private.try_refresh_sharing_of(person uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare h uuid;
begin
    if person is null then
        return;
    end if;
    for h in
        select m.household_id from public.household_members m
        where m.user_id = person order by m.household_id
    loop
        perform private.try_refresh_sharing(h);
    end loop;
exception when others then
    raise warning 'refresh_sharing_of(%) failed: % (%)', person, sqlerrm, sqlstate;
end;
$$;

-- Nächtlicher Lauf und nach Änderungen an pro_config. Gibt die Zahl der
-- Bereiche zurück.
create or replace function private.refresh_all_sharing() returns integer
language plpgsql security definer set search_path = '' as $$
declare
    h uuid;
    n integer := 0;
begin
    for h in select x.id from public.households x order by x.id loop
        perform private.try_refresh_sharing(h);
        n := n + 1;
    end loop;
    return n;
end;
$$;

-- Ereignisse ----------------------------------------------------------------

-- Mitglied tritt bei oder geht, Bereich wird angelegt (der Besitzer wird per
-- Trigger Mitglied), Konto oder Bereich wird gelöscht (Mitgliedschaften gehen
-- per Kaskade). Rollenwechsel ändern open_until nicht.
create or replace function private.on_member_change() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
    begin
        if tg_op in ('UPDATE', 'DELETE') then
            perform private.try_refresh_sharing(old.household_id);
        end if;
        if tg_op in ('INSERT', 'UPDATE')
           and (tg_op = 'INSERT' or new.household_id is distinct from old.household_id
                or new.user_id is distinct from old.user_id) then
            perform private.try_refresh_sharing(new.household_id);
        end if;
    exception when others then
        raise warning 'on_member_change failed: % (%)', sqlerrm, sqlstate;
    end;
    return null;
end;
$$;

drop trigger if exists pro_sharing_refresh on public.household_members;
create trigger pro_sharing_refresh
after insert or delete or update of household_id, user_id on public.household_members
for each row execute function private.on_member_change();

-- Kauf verknüpft, geändert, einem anderen Konto zugeordnet oder beim
-- Konto-Löschen gelöst; Ausnahme oder Tester geändert.
create or replace function private.on_pro_change() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
    begin
        if tg_op in ('UPDATE', 'DELETE') then
            perform private.try_refresh_sharing_of(old.user_id);
        end if;
        if tg_op in ('INSERT', 'UPDATE')
           and (tg_op = 'INSERT' or new.user_id is distinct from old.user_id) then
            perform private.try_refresh_sharing_of(new.user_id);
        end if;
    exception when others then
        raise warning 'on_pro_change failed: % (%)', sqlerrm, sqlstate;
    end;
    return null;
end;
$$;

do $$
declare t text;
begin
    foreach t in array array['pro_purchases', 'pro_overrides', 'pro_testers'] loop
        execute format('drop trigger if exists pro_sharing_refresh on private.%I', t);
        execute format(
            'create trigger pro_sharing_refresh after insert or update or delete on private.%I
             for each row execute function private.on_pro_change()', t);
    end loop;
end;
$$;

create or replace function private.touch_pro_purchase() returns trigger
language plpgsql set search_path = '' as $$
begin
    new.updated_at := now();
    return new;
end;
$$;

drop trigger if exists touch_updated_at on private.pro_purchases;
create trigger touch_updated_at before update on private.pro_purchases
for each row execute function private.touch_pro_purchase();

-- Schalter: Beim ersten Einschalten beginnt die Übergangsfrist. Ein erneutes
-- Einschalten nach dem Notschalter behält das erste Datum.
create or replace function private.stamp_pro_config() returns trigger
language plpgsql set search_path = '' as $$
begin
    if new.enforce and new.enforced_since is null then
        new.enforced_since := now();
    end if;
    new.updated_at := now();
    return new;
end;
$$;

drop trigger if exists stamp_pro_config on private.pro_config;
create trigger stamp_pro_config before insert or update on private.pro_config
for each row execute function private.stamp_pro_config();

-- Kulanz oder Scharfschalten geändert: alle Bereiche neu.
create or replace function private.on_pro_config_change() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
    perform private.refresh_all_sharing();
    return null;
end;
$$;

drop trigger if exists pro_sharing_refresh on private.pro_config;
create trigger pro_sharing_refresh after insert or update on private.pro_config
for each statement execute function private.on_pro_config_change();

-- Für die Regeln (erst mit pro-pruefung-scharf.sql benutzt) -------------------

-- Darf der Aufrufer mit diesem Bereich abgleichen? true, solange nicht
-- scharf geschaltet ist, der Bereich nicht geteilt ist, die Frist läuft, der
-- Aufrufer Besitzer ist (Entscheidung 1) oder für den Bereich (noch) keine
-- Zeile besteht. Im Zweifel offen: lieber kurz zu viel abgleichen als einen
-- Zahler sperren.
create or replace function private.sharing_open(target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
    select not coalesce((select c.enforce from private.pro_config c where c.id), false)
        or coalesce(
               (select not s.shared or s.open_until is null or s.open_until > now()
                from private.household_sharing s where s.household_id = target),
               true)
        or private.is_owner(target);
$$;

-- Darf der Aufrufer neue Einladungen anlegen (Entscheidung 6)? Erst mit
-- enforce = true wirksam.
create or replace function private.may_invite() returns boolean
language sql stable security definer set search_path = '' as $$
    select not coalesce((select c.enforce from private.pro_config c where c.id), false)
        or private.has_pro(auth.uid());
$$;

-- Für die App ---------------------------------------------------------------

-- Status eines Bereichs für alle Mitglieder. Für Nicht-Mitglieder: keine Zeile.
--   state      active (Pro läuft oder nicht geteilt), grace (Kulanz), paused
--   shared     mehr als ein Mitglied
--   enforced   ob die Sperre überhaupt scharf ist (Schattenphase: false)
--   can_sync   ob der Aufrufer gerade abgleichen darf (Besitzer immer)
--   open_until bis wann geteilt abgeglichen wird; 'infinity' bei Lifetime
--   days_left  angefangene Tage bis open_until, null ohne Frist
--   pro_until  spätestes "Pro bis" aller Mitglieder (wer zahlt, bleibt offen)
--   my_pro_until  "Pro bis" des Aufrufers laut Server (für Einladen)
create or replace function public.sharing_status(household uuid)
returns table (
    state text,
    shared boolean,
    enforced boolean,
    can_sync boolean,
    open_until timestamptz,
    days_left integer,
    pro_until timestamptz,
    my_pro_until timestamptz
)
language sql stable security definer set search_path = '' as $$
    select
        case
            when not coalesce(s.shared, false) or s.open_until is null then 'active'
            when s.pro_until > now() then 'active'
            when s.open_until > now() then 'grace'
            else 'paused'
        end,
        coalesce(s.shared, false),
        coalesce((select c.enforce from private.pro_config c where c.id), false),
        private.sharing_open(household),
        s.open_until,
        case
            when s.open_until is null or s.open_until = 'infinity' then null
            else greatest(0, ceil(extract(epoch from s.open_until - now()) / 86400))::integer
        end,
        s.pro_until,
        private.pro_until(auth.uid())
    from (select household as id) x
    left join private.household_sharing s on s.household_id = x.id
    where private.is_member(household);
$$;

-- Rechte --------------------------------------------------------------------
-- Funktionen sind ohne revoke für alle ausführbar. Nur was die App oder die
-- Regeln brauchen, bekommt authenticated. Das Schema private ist nicht über die
-- API erreichbar; trotzdem ausdrücklich.
revoke all on function private.pro_until(uuid) from public, anon, authenticated;
revoke all on function private.has_pro(uuid) from public, anon, authenticated;
revoke all on function private.refresh_sharing(uuid) from public, anon, authenticated;
revoke all on function private.try_refresh_sharing(uuid) from public, anon, authenticated;
revoke all on function private.try_refresh_sharing_of(uuid) from public, anon, authenticated;
revoke all on function private.refresh_all_sharing() from public, anon, authenticated;
revoke all on function private.on_member_change() from public, anon, authenticated;
revoke all on function private.on_pro_change() from public, anon, authenticated;
revoke all on function private.on_pro_config_change() from public, anon, authenticated;
revoke all on function private.touch_pro_purchase() from public, anon, authenticated;
revoke all on function private.stamp_pro_config() from public, anon, authenticated;

-- Regeln laufen mit den Rechten des Aufrufers, brauchen also execute. Beide
-- geben nur einen Wahrheitswert zurück und verraten keine Käufe.
revoke all on function private.sharing_open(uuid) from public, anon;
revoke all on function private.may_invite() from public, anon;
grant execute on function private.sharing_open(uuid) to authenticated;
grant execute on function private.may_invite() to authenticated;

revoke all on function public.sharing_status(uuid) from public, anon;
grant execute on function public.sharing_status(uuid) to authenticated;

-- Bestand ---------------------------------------------------------------------
-- Einmal alle Bereiche rechnen. Wiederholen schadet nicht.
select private.refresh_all_sharing();

-- Jede Nacht um 3:29 Uhr (UTC), nach purge-deleted und purge-unconfirmed. Ein
-- Name, also ersetzt ein erneuter Lauf den Auftrag statt einen zweiten
-- anzulegen. Weil open_until ein festes Datum ist, läuft eine Frist auch dann
-- richtig ab, wenn der Auftrag einmal ausfällt.
create extension if not exists pg_cron;
select cron.schedule('refresh-household-sharing', '29 3 * * *',
                     'select private.refresh_all_sharing()');

commit;
