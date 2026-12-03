-- Merkt gelöschte automatische Buchungen. Am 30.11.2026 ausgeführt, vor der
-- App-Version, die das Feld sendet.
alter table public.fixed_costs
    add column if not exists skipped_occurrences text not null default '';
alter table public.savings_goals
    add column if not exists skipped_occurrences text not null default '';
