-- Plant Doctor cloud sync, Supabase (Postgres) side. Run once per Supabase project:
--   supabase db push            (Supabase CLI, from this repo), or paste into the SQL editor.
--
-- The tables mirror the local SQLite tables (assets/db/entities.json) with the same column names
-- and UUIDs, plus:
--   user_id            owner; always set by the server from the signed-in user, never by the app
--   version            server version of the record, +1 for every accepted change
--   server_updated_at  when the server accepted the change; apps download changes after this time
--   tombstoned_at      deletion marker. Records are never hard-deleted by the apps, so a deletion
--                      reaches every device and a deleted record can't come back.
--
-- Conflict rules (pd_accept_write below):
--   * a newer edit (updated_at, the time on the device that made it) replaces an older one;
--     an older edit is ignored, and the app that sent it sees the newer row in the reply
--   * a deletion always wins and is final (the losing edit is kept on the device in sync_conflicts)
-- Row level security: each user can read and write only their own rows, and nobody can hard-delete.

-- ------------------------------------------------------------------ shared trigger
create or replace function public.pd_accept_write() returns trigger
language plpgsql security invoker set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    new.user_id := auth.uid();
    new.version := 1;
    new.server_updated_at := clock_timestamp();
    return new;
  end if;
  new.user_id := old.user_id;
  if old.tombstoned_at is not null then
    return old;                                   -- deleted stays deleted
  end if;
  if new.tombstoned_at is null and new.updated_at < old.updated_at then
    return old;                                   -- an older edit loses
  end if;
  new.version := old.version + 1;
  new.server_updated_at := clock_timestamp();
  return new;
end $$;

-- ------------------------------------------------------------------ tables
create table if not exists public.plants (
  plant_id uuid primary key,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  name text not null check (length(trim(name)) > 0),
  species text not null,
  image_path text,
  location text,
  date_added timestamptz not null,
  notes text,
  is_favorite boolean not null default false,
  updated_at timestamptz not null,
  tombstoned_at timestamptz,
  version bigint not null default 1,
  server_updated_at timestamptz not null default clock_timestamp()
);

create table if not exists public.scans (
  scan_id uuid primary key,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  plant_id uuid not null,
  scan_date timestamptz not null,
  image_path text not null,
  disease_name text not null,
  confidence_score double precision not null check (confidence_score between 0 and 1),
  severity text not null check (severity in ('none', 'low', 'medium', 'high')),
  symptoms text,
  diagnosis_notes text,
  thermal_image_path text,
  thermal_type text check (thermal_type in ('actual', 'estimated')),
  status text not null check (status in ('healthy', 'active', 'treating', 'resolved', 'uncertain')),
  plant_ratio double precision,
  looks_like_leaf boolean not null default true,
  photo_count integer not null default 1,
  agree_count integer not null default 1,
  model_ms double precision,
  total_ms double precision,
  device text,
  image_hash text,
  session_hash text,
  -- top 3 classes, [[class_id, probability], ...] (the local scan_predictions table)
  predictions jsonb not null check (jsonb_typeof(predictions) = 'array'),
  updated_at timestamptz not null,
  tombstoned_at timestamptz,
  version bigint not null default 1,
  server_updated_at timestamptz not null default clock_timestamp()
);

create table if not exists public.treatments (
  treatment_id uuid primary key,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  plant_id uuid not null,
  scan_id uuid,
  treatment_name text not null,
  description text,
  start_date timestamptz not null,
  end_date timestamptz,
  status text not null check (status in ('pending', 'in_progress', 'completed', 'cancelled')),
  notes text,
  updated_at timestamptz not null,
  tombstoned_at timestamptz,
  version bigint not null default 1,
  server_updated_at timestamptz not null default clock_timestamp()
);

create table if not exists public.treatment_tasks (
  task_id uuid primary key,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  treatment_id uuid not null,
  title text not null,
  description text,
  due_date timestamptz,
  is_completed boolean not null default false,
  completed_at timestamptz,
  sort_order integer not null default 0,
  updated_at timestamptz not null,
  tombstoned_at timestamptz,
  version bigint not null default 1,
  server_updated_at timestamptz not null default clock_timestamp()
);

create table if not exists public.plant_progress (
  progress_id uuid primary key,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  plant_id uuid not null,
  scan_id uuid,
  image_path text,
  record_date timestamptz not null,
  health_score double precision check (health_score between 0 and 100),
  notes text,
  updated_at timestamptz not null,
  tombstoned_at timestamptz,
  version bigint not null default 1,
  server_updated_at timestamptz not null default clock_timestamp()
);

create table if not exists public.reminders (
  reminder_id uuid primary key,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  plant_id uuid,
  treatment_id uuid,
  title text not null,
  description text,
  reminder_type text not null check (reminder_type in ('watering', 'fertilizing', 'treatment', 're_scan')),
  scheduled_at timestamptz not null,
  repeat_rule text,
  is_enabled boolean not null default true,
  last_triggered_at timestamptz,
  updated_at timestamptz not null,
  tombstoned_at timestamptz,
  version bigint not null default 1,
  server_updated_at timestamptz not null default clock_timestamp()
);

-- which stored file holds each image path used by the records (images/<file> -> <user>/<sha256>.<ext>).
-- Files are stored by content hash, so the same picture is uploaded once.
create table if not exists public.images (
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  path text not null check (path like 'images/%'),
  sha256 text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  size_bytes bigint not null check (size_bytes >= 0),
  content_type text not null,
  storage_path text not null,
  updated_at timestamptz not null,
  tombstoned_at timestamptz,
  version bigint not null default 1,
  server_updated_at timestamptz not null default clock_timestamp(),
  primary key (user_id, path)
);

-- ------------------------------------------------------------------ triggers, indexes, security
do $$
declare t text;
begin
  foreach t in array array['plants', 'scans', 'treatments', 'treatment_tasks', 'plant_progress', 'reminders', 'images']
  loop
    execute format('drop trigger if exists pd_accept_write on public.%I', t);
    execute format('create trigger pd_accept_write before insert or update on public.%I
                    for each row execute function public.pd_accept_write()', t);
    execute format('create index if not exists %I on public.%I (user_id, server_updated_at)', t || '_pull_idx', t);
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists "own rows: read" on public.%I', t);
    execute format('drop policy if exists "own rows: add" on public.%I', t);
    execute format('drop policy if exists "own rows: change" on public.%I', t);
    execute format('create policy "own rows: read" on public.%I for select to authenticated
                    using (user_id = (select auth.uid()))', t);
    execute format('create policy "own rows: add" on public.%I for insert to authenticated
                    with check (user_id = (select auth.uid()))', t);
    execute format('create policy "own rows: change" on public.%I for update to authenticated
                    using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()))', t);
    -- no delete policy and no delete grant: deletions are tombstones
    execute format('revoke all on table public.%I from anon, authenticated', t);
    execute format('grant select, insert, update on table public.%I to authenticated', t);
  end loop;
end $$;

-- ------------------------------------------------------------------ image storage (private bucket)
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('plant-images', 'plant-images', false, 10485760, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;

-- files live under <user id>/..., and a user can only read and add files in their own folder.
-- No update or delete: a file's name is its content hash, so it never changes.
drop policy if exists "plant images: read own" on storage.objects;
drop policy if exists "plant images: add own" on storage.objects;
create policy "plant images: read own" on storage.objects for select to authenticated
  using (bucket_id = 'plant-images' and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy "plant images: add own" on storage.objects for insert to authenticated
  with check (bucket_id = 'plant-images' and (storage.foldername(name))[1] = (select auth.uid())::text);
