-- Merkt gelöschte automatische Buchungen. Vor der App-Version ausführen, die
-- das Feld sendet.
alter table public.fixed_costs
    add column if not exists skipped_occurrences text not null default '';
alter table public.savings_goals
    add column if not exists skipped_occurrences text not null default '';
