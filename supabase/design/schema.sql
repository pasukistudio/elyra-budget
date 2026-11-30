-- Datenmodell des Projekts "elyra-budget". Am 30.11.2026 einmalig ausgeführt.
-- Nicht erneut ausführen; Änderungen kommen als neue Migrationen dazu.

begin;

create schema if not exists private;

-- Konten ----------------------------------------------------------------

create table public.profiles (
    id uuid primary key references auth.users(id) on delete cascade,
    display_name text not null default '',
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

-- Nur Einstellungen, die auf allen Geräten gelten sollen. App-Sperre,
-- Ruhezeiten und Mitteilungen bleiben auf dem Gerät.
create table public.user_settings (
    id uuid primary key references auth.users(id) on delete cascade,
    currency text not null default 'EUR',
    appearance text not null default 'system',
    accent_color text not null default 'blue',
    custom_accent_hex text not null default '#007AFF',
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

-- Haushalte (in der App: Budgetbereiche) --------------------------------

create table public.households (
    id uuid primary key,
    name text not null,
    icon_name text not null default 'person.2.fill',
    icon_color_hex text not null default '#007AFF',
    sort_order integer not null default 0,
    is_archived boolean not null default false,
    standard_monthly_budget numeric(14,2) not null default 0,
    green_budget_threshold integer not null default 70,
    orange_budget_threshold integer not null default 100,
    round_up_enabled boolean not null default false,
    round_up_reserve_id uuid,
    created_by uuid default auth.uid() references auth.users(id) on delete set null,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table public.household_members (
    id uuid primary key default gen_random_uuid(),
    household_id uuid not null references public.households(id) on delete cascade,
    user_id uuid not null references auth.users(id) on delete cascade,
    role text not null default 'member' check (role in ('owner', 'member')),
    created_at timestamptz not null default now(),
    unique (household_id, user_id)
);
create index on public.household_members (user_id);

create table public.household_invitations (
    id uuid primary key default gen_random_uuid(),
    household_id uuid not null references public.households(id) on delete cascade,
    -- Nur der Hash des Einladungscodes wird gespeichert.
    code_hash text not null unique,
    created_by uuid not null default auth.uid() references auth.users(id) on delete cascade,
    expires_at timestamptz not null default now() + interval '7 days',
    accepted_by uuid references auth.users(id) on delete set null,
    accepted_at timestamptz,
    created_at timestamptz not null default now()
);

-- Finanzdaten -----------------------------------------------------------
-- Jede Tabelle trägt household_id, auch dort, wo sie ableitbar wäre: Die
-- Zugriffsregeln und die Sync-Regeln filtern danach. Zusammengesetzte
-- Fremdschlüssel verhindern Verweise in einen fremden Haushalt.

create table public.monthly_allocations (
    -- Die App leitet die ID aus Haushalt und Monat ab, damit zwei Geräte
    -- offline denselben Datensatz erzeugen.
    id uuid primary key,
    household_id uuid not null references public.households(id) on delete cascade,
    month date not null check (extract(day from month) = 1),
    amount numeric(14,2) not null default 0,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table public.budgets (
    id uuid primary key,
    household_id uuid not null references public.households(id) on delete cascade,
    name text not null,
    icon_name text not null default 'cart.fill',
    icon_color_hex text not null default '#FF9500',
    spending_limit numeric(14,2) not null default 0,  -- 0 = ohne Limit
    includes_fixed_costs boolean not null default true,
    sort_order integer not null default 0,
    is_archived boolean not null default false,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    unique (id, household_id)
);

create table public.fixed_costs (
    id uuid primary key,
    household_id uuid not null references public.households(id) on delete cascade,
    budget_id uuid,
    title text not null,
    amount numeric(14,2) not null default 0,
    frequency text not null default 'monthly'
        check (frequency in ('daily','weekly','monthly','quarterly','halfYearly','yearly')),
    schedule text not null default 'fixedDay'
        check (schedule in ('fixedDay','firstDayOfMonth','middleOfMonth','lastDayOfMonth')),
    anchor_date date not null,
    configuration_effective_date date,
    day_of_month integer not null default 1 check (day_of_month between 1 and 31),
    automatic_booking boolean not null default true,
    reminder_enabled boolean not null default true,
    is_paused boolean not null default false,
    pause_until date,
    note text not null default '',
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    unique (id, household_id),
    foreign key (budget_id, household_id)
        references public.budgets (id, household_id)
        on delete set null (budget_id) deferrable initially deferred
);

create table public.savings_goals (
    id uuid primary key,
    household_id uuid not null references public.households(id) on delete cascade,
    budget_id uuid,
    fixed_cost_id uuid,
    name text not null,
    type text not null default 'goal' check (type in ('goal','reserve')),
    target_amount numeric(14,2),
    target_date date,
    contribution_amount numeric(14,2) not null default 0,
    frequency text not null default 'monthly'
        check (frequency in ('daily','weekly','monthly','quarterly','halfYearly','yearly')),
    schedule text not null default 'fixedDay'
        check (schedule in ('fixedDay','firstDayOfMonth','middleOfMonth','lastDayOfMonth')),
    anchor_date date not null,
    day_of_month integer not null default 1 check (day_of_month between 1 and 31),
    automatic_booking boolean not null default false,
    note text not null default '',
    icon_name text not null default 'banknote',
    icon_color_hex text not null default '#34C759',
    sort_order integer not null default 0,
    is_archived boolean not null default false,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    unique (id, household_id),
    foreign key (budget_id, household_id)
        references public.budgets (id, household_id)
        on delete set null (budget_id) deferrable initially deferred,
    foreign key (fixed_cost_id, household_id)
        references public.fixed_costs (id, household_id)
        on delete set null (fixed_cost_id) deferrable initially deferred
);

create table public.transactions (
    id uuid primary key,
    household_id uuid not null references public.households(id) on delete cascade,
    budget_id uuid,
    title text not null,
    amount numeric(14,2) not null,
    booked_at timestamptz not null,
    note text not null default '',
    type text not null default 'expense' check (type in ('expense','income','refund')),
    -- Verlaufsverweise ohne Fremdschlüssel: Sie dürfen ihr Ziel überleben,
    -- zum Beispiel nach dem Löschen einer Fixkoste.
    fixed_cost_id uuid,
    fixed_cost_occurrence_date date,
    fixed_cost_booking_automatic boolean,
    savings_goal_id uuid,
    savings_goal_covered_amount numeric(14,2),
    savings_goal_occurrence_date date,
    savings_contribution_id uuid,
    round_up_original_amount numeric(14,2),
    round_up_contribution_id uuid,
    receipt_path text,
    created_by uuid default auth.uid() references auth.users(id) on delete set null,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    foreign key (budget_id, household_id)
        references public.budgets (id, household_id)
        on delete set null (budget_id) deferrable initially deferred
);
create index on public.transactions (household_id, booked_at);

create table public.savings_contributions (
    id uuid primary key,
    household_id uuid not null references public.households(id) on delete cascade,
    savings_goal_id uuid not null,
    amount numeric(14,2) not null,
    booked_at timestamptz not null,
    note text not null default '',
    automatic boolean not null default false,
    occurrence_date date,
    transaction_id uuid,  -- Verlaufsverweis
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    foreign key (savings_goal_id, household_id)
        references public.savings_goals (id, household_id)
        on delete cascade deferrable initially deferred
);

create index on public.monthly_allocations (household_id);
create index on public.budgets (household_id);
create index on public.fixed_costs (household_id);
create index on public.savings_goals (household_id);
create index on public.savings_contributions (household_id);

-- Serverzeit statt Gerätezeit -------------------------------------------

create function private.touch_updated_at() returns trigger
language plpgsql set search_path = '' as $$
begin
    new.updated_at := now();
    return new;
end;
$$;

do $$
declare t text;
begin
    foreach t in array array[
        'profiles','user_settings','households','monthly_allocations','budgets',
        'fixed_costs','savings_goals','savings_contributions','transactions'
    ] loop
        execute format(
            'create trigger touch_updated_at before insert or update on public.%I
             for each row execute function private.touch_updated_at()', t);
    end loop;
end;
$$;

-- Zugriffsregeln --------------------------------------------------------

-- security definer, damit die Regel auf household_members sich nicht selbst
-- aufruft.
create function private.is_member(target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
    select exists (
        select 1 from public.household_members
        where household_id = target and user_id = auth.uid()
    );
$$;

create function private.is_owner(target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
    select exists (
        select 1 from public.household_members
        where household_id = target and user_id = auth.uid() and role = 'owner'
    );
$$;

-- Anonyme Sitzungen (heute fürs Feedback genutzt) dürfen keine
-- Finanzdaten anlegen.
create function private.has_account() returns boolean
language sql stable set search_path = '' as $$
    select auth.uid() is not null
       and not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false);
$$;

create function private.add_creator_as_owner() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
    insert into public.household_members (household_id, user_id, role)
    values (new.id, auth.uid(), 'owner');
    return new;
end;
$$;

create trigger add_creator_as_owner after insert on public.households
for each row execute function private.add_creator_as_owner();

grant usage on schema private to authenticated;

alter table public.profiles enable row level security;
alter table public.user_settings enable row level security;
alter table public.households enable row level security;
alter table public.household_members enable row level security;
alter table public.household_invitations enable row level security;

create policy "own profile" on public.profiles for all to authenticated
using (id = auth.uid()) with check (id = auth.uid() and private.has_account());

create policy "members see each other" on public.profiles for select to authenticated
using (exists (
    select 1 from public.household_members m
    where m.user_id = profiles.id and private.is_member(m.household_id)
));

create policy "own settings" on public.user_settings for all to authenticated
using (id = auth.uid()) with check (id = auth.uid() and private.has_account());

create policy "members read household" on public.households for select to authenticated
using (private.is_member(id));
create policy "accounts create households" on public.households for insert to authenticated
with check (private.has_account() and created_by = auth.uid());
create policy "members update household" on public.households for update to authenticated
using (private.is_member(id)) with check (private.is_member(id));
create policy "owners delete household" on public.households for delete to authenticated
using (private.is_owner(id));

create policy "members read members" on public.household_members for select to authenticated
using (private.is_member(household_id));
-- Beitreten nur über accept_invitation(). Entfernen: der Besitzer andere,
-- jedes Mitglied sich selbst. Der Besitzer löscht stattdessen den Haushalt.
create policy "leave or remove" on public.household_members for delete to authenticated
using (
    role <> 'owner' and (user_id = auth.uid() or private.is_owner(household_id))
);

create policy "owners manage invitations" on public.household_invitations
for all to authenticated
using (private.is_owner(household_id))
with check (private.is_owner(household_id) and created_by = auth.uid());

do $$
declare t text;
begin
    foreach t in array array[
        'monthly_allocations','budgets','fixed_costs','savings_goals',
        'savings_contributions','transactions'
    ] loop
        execute format('alter table public.%I enable row level security', t);
        execute format(
            'create policy "members only" on public.%I for all to authenticated
             using (private.is_member(household_id))
             with check (private.is_member(household_id))', t);
        execute format(
            'grant select, insert, update, delete on public.%I to authenticated', t);
    end loop;
end;
$$;

grant select, insert, update on public.profiles, public.user_settings to authenticated;
grant select, insert, update, delete on public.households to authenticated;
grant select, delete on public.household_members to authenticated;
grant select, insert, delete on public.household_invitations to authenticated;

-- Einladung annehmen ----------------------------------------------------

create function public.accept_invitation(code text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare invitation public.household_invitations;
begin
    if not private.has_account() then
        raise exception 'account required';
    end if;

    select * into invitation from public.household_invitations
    where code_hash = encode(sha256(convert_to(code, 'UTF8')), 'hex')
      and accepted_at is null and expires_at > now()
    for update;

    if not found then
        raise exception 'invitation invalid or expired';
    end if;

    insert into public.household_members (household_id, user_id)
    values (invitation.household_id, auth.uid())
    on conflict (household_id, user_id) do nothing;

    update public.household_invitations
    set accepted_by = auth.uid(), accepted_at = now()
    where id = invitation.id;

    return invitation.household_id;
end;
$$;

revoke all on function public.accept_invitation(text) from public, anon;
grant execute on function public.accept_invitation(text) to authenticated;

-- PowerSync -------------------------------------------------------------

create publication powersync for table
    public.profiles, public.user_settings, public.households,
    public.household_members, public.monthly_allocations, public.budgets,
    public.fixed_costs, public.savings_goals, public.savings_contributions,
    public.transactions;

commit;
