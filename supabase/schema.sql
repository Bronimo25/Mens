-- Cyklus: tabeller i Supabase-projektet "budgetoverblik" (deler login og allowed_users med budget- og indkøbsappen).
-- Anvendt som migration "cyklus_schema". Bruger eksisterende public.is_allowed_user() og public.set_updated_at().
-- VIGTIGT: I modsætning til indkøb er data PRIVAT pr. bruger — RLS kræver user_id = auth.uid().

create table public.cycle_days (
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  day date not null,
  flow smallint not null default 0 check (flow between 0 and 4), -- 0 ingen, 1 pletblødning, 2 let, 3 middel, 4 kraftig
  pain smallint not null default 0 check (pain between 0 and 3),
  mood text not null default '',
  symptoms text[] not null default '{}',
  temperature numeric(4,2),
  note text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id, day)
);

create table public.cycle_settings (
  user_id uuid primary key default auth.uid() references auth.users(id) on delete cascade,
  cycle_length smallint not null default 28 check (cycle_length between 15 and 60),
  period_length smallint not null default 5 check (period_length between 1 and 15),
  luteal_length smallint not null default 14 check (luteal_length between 8 and 18),
  updated_at timestamptz not null default now()
);

create trigger cycle_days_updated before update on public.cycle_days for each row execute function public.set_updated_at();
create trigger cycle_settings_updated before update on public.cycle_settings for each row execute function public.set_updated_at();

alter table public.cycle_days enable row level security;
alter table public.cycle_settings enable row level security;

create policy "own rows cycle_days" on public.cycle_days for all to authenticated
  using (user_id = (select auth.uid()) and public.is_allowed_user())
  with check (user_id = (select auth.uid()) and public.is_allowed_user());
create policy "own rows cycle_settings" on public.cycle_settings for all to authenticated
  using (user_id = (select auth.uid()) and public.is_allowed_user())
  with check (user_id = (select auth.uid()) and public.is_allowed_user());

revoke all on public.cycle_days, public.cycle_settings from anon;
