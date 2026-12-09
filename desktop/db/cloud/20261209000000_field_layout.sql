-- Farm layout (block / row / position), variety and the farmer-confirmed diagnosis,
-- same as db/migrations/005_field_layout.sql on the devices.
alter table public.plants add column if not exists block text check (block is null or length(block) between 1 and 8);
alter table public.plants add column if not exists row_no integer check (row_no is null or row_no >= 1);
alter table public.plants add column if not exists position_no integer check (position_no is null or position_no >= 1);
alter table public.plants add column if not exists variety text;
alter table public.plants add column if not exists confirmed_class text;
alter table public.plants add column if not exists confirmed_at timestamptz;
