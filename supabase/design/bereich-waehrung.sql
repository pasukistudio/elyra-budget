-- Währung je Bereich (Entwurf, 09.12.2026). Konzept "Mehrere Währungen",
-- Variante A: Der Bereich (households) hat eine feste Währung, alles darin
-- gilt in ihr, nie umgerechnet. NOCH NICHT AUSGEFÜHRT, Ausführung nur nach
-- Freigabe. Prüfung: check-bereich-waehrung.sql (bricht absichtlich ab).
-- Erklärung: bereich-waehrung.md.
--
-- Additiv und wiederholbar: Ältere Apps (1.6.x) laden Bereiche mit select()
-- und schreiben nur die Spalten, die sie kennen. Ein Upsert ohne die Spalte
-- lässt den Wert stehen. Bestehende Bereiche bekommen EUR; die App setzt beim
-- ersten Start nach dem Update für Bereiche, deren Besitzer sie angelegt hat,
-- die bisherige Nutzerwährung (nur der Besitzer darf sie schreiben).
begin;

alter table public.households add column if not exists currency text not null default 'EUR';

-- Die zwölf Währungen der Konzeptfassung. Eine weitere Währung braucht eine
-- neue Fassung dieser Prüfung (Name bleibt, daher wiederholbar).
alter table public.households drop constraint if exists households_currency_known;
alter table public.households add constraint households_currency_known check (
    currency in ('EUR','USD','GBP','CHF','CAD','AUD','NZD','SEK','NOK','DKK','PLN','CZK')
);

-- Nur der Besitzer darf die Währung ändern; Mitglieder lesen sie. Beim Anlegen
-- ist die Person noch kein Mitglied (der Eintrag entsteht danach), dort gilt
-- der Wert, den die App mitschickt.
create or replace function private.guard_household_currency() returns trigger
language plpgsql set search_path = '' as $$
begin
    if tg_op = 'UPDATE'
       and new.currency is distinct from old.currency
       and not coalesce(private.is_owner(old.id), false) then
        raise exception 'only the owner can change the currency of a household';
    end if;
    return new;
end;
$$;

drop trigger if exists guard_household_currency on public.households;
create trigger guard_household_currency before update on public.households
for each row execute function private.guard_household_currency();

-- Name und Währung einer Einladung ansehen, bevor man beitritt. Gleiche
-- Bedingungen wie accept_invitation (Konto, nicht angenommen, nicht abgelaufen),
-- aber ohne etwas zu ändern.
create or replace function public.invitation_preview(code text)
returns table (name text, currency text)
language plpgsql stable security definer set search_path = '' as $$
begin
    if not private.has_account() then
        raise exception 'account required';
    end if;
    return query
    select h.name, h.currency
    from public.household_invitations i
    join public.households h on h.id = i.household_id
    where i.code_hash = encode(sha256(convert_to(code, 'UTF8')), 'hex')
      and i.accepted_at is null and i.expires_at > now()
      and h.deleted_at is null;
end;
$$;

revoke all on function public.invitation_preview(text) from public, anon;
grant execute on function public.invitation_preview(text) to authenticated;

commit;
