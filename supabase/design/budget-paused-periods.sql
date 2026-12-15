-- Zeiträume ohne Budget (#424). Am 15.12.2026 auf dem Produktionsserver
-- eingespielt (Migration budget_paused_periods_hidden) und mit
-- check-budget-paused-periods.sql geprüft.
--
-- Ein beendetes Budget kann zurückkommen. Die Monate dazwischen dürfen sich
-- nicht ändern, deshalb merkt sich das Budget die Lücke als
-- „von:bis;von:bis“ (Monatsnummern, Jahr * 12 + Monat - 1; bis ausgenommen). Ältere Apps kennen die Spalte
-- nicht, schicken sie nicht mit und lassen den Wert beim Upsert stehen.
-- Neue Apps ohne die Spalte am Server schicken sie nicht weiter (die App
-- fängt den fehlenden Spaltennamen ab), die Lücke bleibt dann nur auf dem
-- Gerät, das wiederhergestellt hat.
alter table public.budgets
    add column if not exists paused_periods text not null default '';

-- Gelöschte Budgets, an denen noch Buchungen hängen, bleiben verborgen
-- erhalten (frühere Monate zeigen sie unverändert). Die Zeile ist eine
-- normale lebende Zeile (deleted_at leer), das 30-Tage-Leeren aus
-- purge-deleted.sql trifft sie also nicht.
alter table public.budgets
    add column if not exists is_hidden boolean not null default false;
