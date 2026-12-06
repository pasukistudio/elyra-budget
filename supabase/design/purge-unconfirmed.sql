-- Löscht Konten, die nie bestätigt wurden: Wer eine Adresse mit Tippfehler
-- eingibt, bekommt beim Senden des Codes sofort einen Eintrag in auth.users,
-- den nie jemand bestätigt. Gelöscht wird nur, was
--   * nie bestätigt wurde (email_confirmed_at ist leer),
--   * sich nie angemeldet hat (last_sign_in_at ist leer),
--   * älter als 24 Stunden ist (der Code gilt kürzer) und
--   * weder Haushalt noch Profil hat.
-- Noch nicht ausgeführt: erst nach Pascals Wort auf dem Server anwenden.
begin;

create function private.purge_unconfirmed(older interval default interval '24 hours')
returns integer
language plpgsql security definer set search_path = '' as $$
declare
    n integer;
begin
    delete from auth.users u
    where u.email_confirmed_at is null
      and u.last_sign_in_at is null
      and u.created_at <= now() - older
      and not exists (select 1 from public.household_members m where m.user_id = u.id)
      and not exists (select 1 from public.profiles p where p.id = u.id);
    get diagnostics n = row_count;
    return n;
end;
$$;

revoke all on function private.purge_unconfirmed(interval) from public, anon, authenticated;

-- Jede Nacht um 3:23 Uhr (UTC), nach purge-deleted. Pausiert das Projekt, holt
-- der nächste Lauf alles nach.
create extension if not exists pg_cron;
select cron.schedule('purge-unconfirmed', '23 3 * * *', 'select private.purge_unconfirmed()');

commit;
