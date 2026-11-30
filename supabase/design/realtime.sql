-- Meldet Änderungen live an die App. Am 30.11.2026 im Dashboard unter
-- Database > Publications eingeschaltet. Die Zugriffsregeln gelten auch für
-- diese Meldungen.
alter publication supabase_realtime add table
    public.households, public.monthly_allocations, public.budgets,
    public.fixed_costs, public.savings_goals, public.savings_contributions,
    public.transactions;
