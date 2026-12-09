-- Pro-Status auf dem Server: Löschfristen für Käufe und Apples Meldungen (#229).
-- Setzt pro-pruefung.sql und pro-pruefung-kaeufe.sql voraus. Kann beliebig oft
-- ausgeführt werden. Prüfung: check-pro-pruefung-fristen.sql (bricht absichtlich
-- ab). Die Fristen stehen so auch in der Datenschutzerklärung; wer sie ändert,
-- ändert beides.
--
--   Meldungen von Apple     12 Monate nach Eingang
--   Abo                     12 Monate nach seinem Ende (Ablauf, Zahlungs-Kulanz
--                           oder Widerruf, was zuletzt war)
--   Einmalkauf ohne Konto   12 Monate, nachdem sich zuletzt etwas geändert hat
--                           (auch das Löschen des Kontos ist eine Änderung)
--   Einmalkauf, erstattet   3 Jahre nach der Erstattung, damit alte signierte
--                           Daten ihn so lange nicht wieder gültig machen
--   Einmalkauf mit Konto    bleibt, solange das Konto besteht
--
-- Gelöscht heißt nicht verloren: Wer wieder angemeldet ist, dessen App schickt
-- gültige Käufe erneut, und sie werden neu angelegt.
begin;

create or replace function private.purge_pro_data() returns void
language plpgsql security definer set search_path = '' as $$
declare
    cutoff timestamptz := now() - interval '12 months';
begin
    delete from private.apple_notifications n where n.received_at < cutoff;

    delete from private.pro_purchases p
    where (p.kind = 'subscription'
           and greatest(p.expires_at, p.grace_expires_at, p.revoked_at) < cutoff)
       or (p.kind = 'lifetime' and p.revoked_at is null
           and p.user_id is null and p.updated_at < cutoff)
       or (p.kind = 'lifetime' and p.revoked_at < now() - interval '3 years');
end;
$$;

revoke all on function private.purge_pro_data() from public, anon, authenticated, service_role;

-- Jede Nacht um 3:39 Uhr (UTC), nach der Neuberechnung der Bereiche. Ein Name,
-- also ersetzt ein erneuter Lauf den Auftrag.
select cron.schedule('purge-pro-data', '39 3 * * *', 'select private.purge_pro_data()');

commit;
