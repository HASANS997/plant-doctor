-- The farmer account (same as db/migrations/004_farm.sql on the devices):
--   farm_profile: the farmer and the farm, one row per account, so the phone and the PC show the same farm
--   plants.archived_at: plants from before the farm was set up, kept in an archive
alter table public.plants add column if not exists archived_at timestamptz;

create table if not exists public.farm_profile (
  profile_id uuid primary key,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  farmer_name text not null check (length(trim(farmer_name)) > 0),
  farm_name text,
  setup_done_at timestamptz not null,
  updated_at timestamptz not null,
  tombstoned_at timestamptz,
  version bigint not null default 1,
  server_updated_at timestamptz not null default clock_timestamp()
);

-- same conflict rule, pull index and row level security as the other tables
drop trigger if exists pd_accept_write on public.farm_profile;
create trigger pd_accept_write before insert or update on public.farm_profile
  for each row execute function public.pd_accept_write();
create index if not exists farm_profile_pull_idx on public.farm_profile (user_id, server_updated_at);
alter table public.farm_profile enable row level security;
drop policy if exists "own rows: read" on public.farm_profile;
drop policy if exists "own rows: add" on public.farm_profile;
drop policy if exists "own rows: change" on public.farm_profile;
create policy "own rows: read" on public.farm_profile for select to authenticated
  using (user_id = (select auth.uid()));
create policy "own rows: add" on public.farm_profile for insert to authenticated
  with check (user_id = (select auth.uid()));
create policy "own rows: change" on public.farm_profile for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
-- no delete policy and no delete grant: deletions are tombstones
revoke all on table public.farm_profile from anon, authenticated;
grant select, insert, update on table public.farm_profile to authenticated;
