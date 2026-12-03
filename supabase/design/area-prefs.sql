-- Archivieren und Sortieren eines Bereichs je Mitglied (Entwurf, 03.12.2026).
-- Beides ist die Wahl einer Person, nicht des Bereichs: Wer einen geteilten
-- Bereich archiviert oder verschiebt, ändert nichts bei den anderen, aber auf
-- allen eigenen Geräten. Dafür eine eigene Tabelle statt Spalten an
-- household_members: Dort sehen alle Mitglieder jede Zeile (die Liste der
-- Mitglieder braucht das), diese Werte sollen aber nur die Person selbst sehen.
--
-- Additiv und wiederholbar: bestehende Tabellen und Spalten (auch
-- households.sort_order und is_archived, die Android weiter nutzt) bleiben
-- unverändert. Begründung und Einführung: area-prefs.md. Prüfung:
-- check-area-prefs.sql (bricht absichtlich ab).
begin;

create table if not exists public.user_area_prefs (
    user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
    household_id uuid not null,
    sort_order integer not null default 0,
    is_archived boolean not null default false,
    updated_at timestamptz not null default now(),
    primary key (user_id, household_id),
    -- Wer den Bereich verlässt oder dessen Bereich entfällt, nimmt die Zeile mit.
    foreign key (household_id, user_id)
        references public.household_members (household_id, user_id) on delete cascade
);

-- Serverzeit statt Gerätezeit, und wer die Zeile ist, lässt sich nicht ändern.
create or replace function private.guard_area_prefs() returns trigger
language plpgsql set search_path = '' as $$
begin
    if tg_op = 'UPDATE'
       and (new.user_id is distinct from old.user_id
            or new.household_id is distinct from old.household_id) then
        raise exception 'user and area of a preference cannot change';
    end if;
    new.updated_at := now();
    return new;
end;
$$;

drop trigger if exists guard_area_prefs on public.user_area_prefs;
create trigger guard_area_prefs before insert or update on public.user_area_prefs
for each row execute function private.guard_area_prefs();

alter table public.user_area_prefs enable row level security;

-- Nur die eigene Zeile, und nur für einen Bereich, in dem die Person Mitglied ist.
drop policy if exists "own area prefs read" on public.user_area_prefs;
drop policy if exists "own area prefs add" on public.user_area_prefs;
drop policy if exists "own area prefs change" on public.user_area_prefs;

create policy "own area prefs read" on public.user_area_prefs for select to authenticated
using (user_id = auth.uid() and private.is_member(household_id));

create policy "own area prefs add" on public.user_area_prefs for insert to authenticated
with check (user_id = auth.uid() and private.has_account() and private.is_member(household_id));

create policy "own area prefs change" on public.user_area_prefs for update to authenticated
using (user_id = auth.uid() and private.is_member(household_id))
with check (user_id = auth.uid() and private.is_member(household_id));

-- Kein Löschen durch die App: Die Zeile geht mit der Mitgliedschaft.
revoke all on public.user_area_prefs from public, anon;
grant select, insert, update on public.user_area_prefs to authenticated;

-- Bestehende Werte übernehmen: Bisher standen sie am Bereich. Wer den Bereich
-- angelegt hat, behält seine Wahl; die anderen Mitglieder bekommen keine Zeile
-- und starten mit ihrer lokalen Anordnung (die App lädt sie beim ersten
-- Abgleich hoch). Wiederholen ändert nichts, was schon eine Zeile hat.
insert into public.user_area_prefs (user_id, household_id, sort_order, is_archived)
select m.user_id, h.id, h.sort_order, h.is_archived
from public.households h
join public.household_members m
  on m.household_id = h.id and m.user_id = h.created_by
where h.deleted_at is null
on conflict (user_id, household_id) do nothing;

-- Live-Meldungen an die eigenen Geräte (die Regeln gelten auch dafür).
do $$
begin
    if not exists (
        select 1 from pg_publication_tables
        where pubname = 'supabase_realtime'
          and schemaname = 'public' and tablename = 'user_area_prefs'
    ) then
        alter publication supabase_realtime add table public.user_area_prefs;
    end if;
end;
$$;

commit;
