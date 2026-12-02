-- Belegspeicher je Haushalt von 1 GB auf 100 MB senken, solange das Projekt im
-- kostenlosen Tarif läuft (dort gilt 1 GB für alle Dateien zusammen). Noch nicht
-- ausgeführt. Bei einem Wechsel auf Pro den Wert 1073741824 wieder einsetzen.
-- Bereits belegter Platz bleibt; es wird nur das Hinzufügen neuer Dateien
-- abgelehnt, die App zeigt dann "Speicher voll" und behält den Beleg lokal.
create or replace function private.has_receipt_room(household uuid) returns boolean
language sql stable security definer set search_path = '' as $$
    select coalesce(sum((metadata ->> 'size')::bigint), 0) < 104857600
    from storage.objects
    where bucket_id = 'receipts' and name like household::text || '/%';
$$;
