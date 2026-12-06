-- Plant numbers inside each type (Apple #1, Apple #2...), same as db/migrations/003_plant_no.sql on the devices.
alter table public.plants add column if not exists plant_no integer check (plant_no is null or plant_no >= 1);
