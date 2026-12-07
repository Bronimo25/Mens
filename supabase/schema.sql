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

-- ---------------------------------------------------------------------------
-- Push-påmindelser (migration "cyklus_push"). Se også supabase/functions/cyklus-push (verify_jwt = false;
-- funktionen tjekker selv cron-nøgle eller brugerens JWT).
create table public.cycle_push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  endpoint text not null unique,
  p256dh text not null,
  auth text not null,
  user_agent text,
  created_at timestamptz not null default now()
);
create index cycle_push_subscriptions_user_idx on public.cycle_push_subscriptions(user_id);
alter table public.cycle_push_subscriptions enable row level security;
create policy "own rows cycle_push_subscriptions" on public.cycle_push_subscriptions for all to authenticated
  using (user_id = (select auth.uid()) and public.is_allowed_user())
  with check (user_id = (select auth.uid()) and public.is_allowed_user());

alter table public.cycle_settings
  add column remind_days_before smallint not null default 2 check (remind_days_before between 0 and 7), -- 0 = fra
  add column remind_on_day boolean not null default true,
  add column remind_late boolean not null default true,
  add column remind_fertile boolean not null default false,
  add column remind_discreet boolean not null default false;

-- Sendte påmindelser (hver sendes kun én gang). Kun service role.
create table public.cycle_push_log (
  user_id uuid not null references auth.users(id) on delete cascade,
  kind text not null,
  ref_date date not null,
  sent_at timestamptz not null default now(),
  primary key (user_id, kind, ref_date)
);
alter table public.cycle_push_log enable row level security;

-- Hemmelig nøgle som cron sender med. Kun service role.
create table public.cycle_push_cron (id int primary key check (id = 1), key text not null);
alter table public.cycle_push_cron enable row level security;
insert into public.cycle_push_cron values (1, encode(extensions.gen_random_bytes(24), 'hex'));

revoke all on public.cycle_push_log, public.cycle_push_cron from anon, authenticated;
revoke all on public.cycle_push_subscriptions from anon;

select cron.schedule('cyklus-push-daily', '5 7 * * *', $$
  select net.http_post(
    url := 'https://vydqkefzithnugprzreo.supabase.co/functions/v1/cyklus-push',
    body := '{"action":"daily"}'::jsonb,
    headers := jsonb_build_object('Content-Type','application/json','x-cron-key',(select key from public.cycle_push_cron where id = 1)),
    timeout_milliseconds := 60000
  );
$$);
select cron.schedule('cyklus-push-log-purge', '29 4 * * *', $$delete from public.cycle_push_log where sent_at < now() - interval '120 days'$$);

-- ---------------------------------------------------------------------------
-- Egne symptomer og humør (migration "cyklus_custom_lists"). null = standardlisten i appen.
-- symptom_list: [{name, icon, hidden?, custom?}]   mood_list: [{key, name, icon, group, hidden?, custom?}]
alter table public.cycle_settings
  add column symptom_list jsonb,
  add column mood_list jsonb;

-- ---------------------------------------------------------------------------
-- Deling (migrationer "cyklus_sharing" + "cyklus_sharing_fix"):
-- ejeren (fx Lærke) giver et familiemedlem (fx Rune) LÆSEADGANG til sin cyklus. Kun ejeren kan slå det til/fra.
create table public.cycle_shares (
  owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  viewer_email text not null,
  created_at timestamptz not null default now(),
  primary key (owner_id, viewer_email)
);
alter table public.cycle_shares enable row level security;
revoke all on public.cycle_shares from anon;

create function public.cycle_is_family_email(e text) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_allowed_user() and exists (select 1 from allowed_users where email = e); -- kun for familien (migration "cyklus_family_email_guard")
$$;
create policy "owner manages cycle_shares" on public.cycle_shares for all to authenticated
  using (owner_id = (select auth.uid()) and public.is_allowed_user())
  with check (owner_id = (select auth.uid()) and public.is_allowed_user()
              and public.cycle_is_family_email(viewer_email)
              and viewer_email <> (select auth.jwt() ->> 'email'));
create policy "viewer sees cycle_shares" on public.cycle_shares for select to authenticated
  using (viewer_email = (select auth.jwt() ->> 'email') and public.is_allowed_user());

create function public.cycle_is_shared_with_me(owner uuid) returns boolean language sql stable security definer set search_path = public as $$
  select public.is_allowed_user() and exists (
    select 1 from cycle_shares s where s.owner_id = owner and s.viewer_email = auth.jwt() ->> 'email');
$$;
-- kun SELECT — modtageren kan aldrig ændre eller slette
create policy "shared read cycle_days" on public.cycle_days for select to authenticated using (public.cycle_is_shared_with_me(user_id));
create policy "shared read cycle_settings" on public.cycle_settings for select to authenticated using (public.cycle_is_shared_with_me(user_id));

-- cycle_family(): familien undtagen mig (til "Del med …")   cycle_shared_with_me(): hvem har delt med mig (id + navn)
-- Begge security definer, kun for allowed users. Se migrationen for fuld definition.
-- Alle funktioner: revoke execute from anon, public; grant execute to authenticated.

-- ---------------------------------------------------------------------------
-- Ventende overflytning (migration "cyklus_pending_transfer"): flyt registreringer fra én konto til en person,
-- der endnu ikke er oprettet. Trigger på auth.users flytter cycle_days (+ cycle_settings, hvis modtageren
-- ikke har nogen) i det øjeblik modtagerens e-mail er bekræftet. Fejl stopper aldrig kontooprettelsen.
-- Brugt til: Runes testregistreringer -> Lærke.
create table public.cycle_pending_transfers (
  id bigint generated always as identity primary key,
  from_user uuid not null references auth.users(id) on delete cascade,
  to_email text not null,
  created_at timestamptz not null default now(),
  done_at timestamptz,
  moved_days int
);
alter table public.cycle_pending_transfers enable row level security;  -- kun service role
-- function public.cycle_apply_transfers() (security definer) + triggers
--   cycle_apply_transfers_ins (after insert on auth.users)
--   cycle_apply_transfers_upd (after update of email_confirmed_at, når den går fra null til en værdi)
-- Se migrationen for fuld definition.

-- ---------------------------------------------------------------------------
-- Påmindelser om en delt cyklus (migration "cyklus_follow_push"): modtageren af en deling (fx Rune)
-- kan selv slå påmindelser til/fra om ejerens cyklus (fx Lærke) og vælge hvornår.
create table public.cycle_follow_prefs (
  viewer_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  owner_id uuid not null references auth.users(id) on delete cascade,
  enabled boolean not null default true,
  remind_days_before smallint not null default 2 check (remind_days_before between 0 and 7),
  remind_on_day boolean not null default true,
  remind_late boolean not null default false,
  remind_fertile boolean not null default false,
  remind_discreet boolean not null default false,
  updated_at timestamptz not null default now(),
  primary key (viewer_id, owner_id)
);
alter table public.cycle_follow_prefs enable row level security;
-- modtageren styrer kun egne rækker, og kun for en cyklus der faktisk er delt med hende/ham
create policy "viewer manages cycle_follow_prefs" on public.cycle_follow_prefs for all to authenticated
  using (viewer_id = (select auth.uid()) and public.is_allowed_user())
  with check (viewer_id = (select auth.uid()) and public.cycle_is_shared_with_me(owner_id));
-- cycle_follow_targets(): aktive følgere hvor delingen stadig findes (kun service role) — bruges af den daglige udsendelse

-- ---------------------------------------------------------------------------
-- "Husk at registrere" (migration "cyklus_daily_reminder"): én påmindelse om dagen, hvis man intet har
-- registreret for i dag, når det valgte klokkeslæt (dansk tid) er nået. pg_cron kalder edge-funktionen hvert
-- kvarter ({action:"tick"}); cycle_push_log (kind 'daily-log') sikrer højst én besked pr. dag.
alter table public.cycle_settings
  add column remind_daily boolean not null default false,
  add column remind_daily_time time not null default '18:00';
select cron.schedule('cyklus-push-tick', '*/15 * * * *', $$
  select net.http_post(
    url := 'https://vydqkefzithnugprzreo.supabase.co/functions/v1/cyklus-push',
    body := '{"action":"tick"}'::jsonb,
    headers := jsonb_build_object('Content-Type','application/json','x-cron-key',(select key from public.cycle_push_cron where id = 1)),
    timeout_milliseconds := 60000
  );
$$);

-- Partner-fanen (migration "cyklus_partner_view_consent"): ejeren bestemmer selv, om den hun deler med
-- også må se partner-fanen (faser + hvornår lysten typisk er højere). Slået fra som standard.
alter table public.cycle_settings add column if not exists share_partner_view boolean not null default false;
