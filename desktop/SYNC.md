# Plant Doctor cloud sync

The phone app (APK) and the desktop app (EXE) sync the same account through **Supabase**: Postgres, PostgREST, Auth and Storage. Each device still uses its own local SQLite database (see [SHARED_DATA.md](SHARED_DATA.md)), which stays the source the UI reads. Sync runs in the background and never blocks the UI. A device that is offline keeps working, and its changes upload later.

## What syncs

| Local table | Cloud table | Notes |
|---|---|---|
| plants | `plants` | name, species, location, notes, favorite, … |
| scans (+ scan_predictions) | `scans` | diagnosis, confidence, severity, status, thermal type and metadata; the top predictions are stored as `predictions` jsonb |
| treatment_plans | `treatment_plans` | |
| treatment_tasks | `treatment_tasks` | completion state included |
| progress_records | `progress_records` | |
| reminders | `reminders` | enabled/done state included |
| images (original, thermal, progress) | Storage bucket `plant-images` + `images` table | file stored once per user by content hash, at `<user id>/<sha256>.<ext>` |

Every record keeps the UUID it was created with, so the same record has the same ID on every device.

## When it syncs

- When the app starts, and when the phone app returns from the background.
- About 1.5 s after any create, update or delete (changes are batched).
- Every 30 s, to pull changes from the other device.
- When the connection comes back (phone: `connectivity_plus`; both apps also retry with a 5 s → 60 s backoff).
- From the **Sync now** button.

The status chip shows *Synced / Syncing / Offline / Sync error / Sync off*, plus the last successful sync time, how many changes are waiting, and a count of any conflicts. On the phone it's under the header; tapping it opens the account sheet. On the PC it's under the language selector, with an "☁️ Cloud sync" panel below the tabs.

## How it works

Code: phone `lib/data/cloud.dart`, `lib/data/cloud_sync.dart`, `lib/sync_service.dart`, `lib/sync_widgets.dart`. PC `plant_data/cloud.py`, `plant_data/cloud_sync.py`, `sync_ui.py`. Both implement the same algorithm, and the UI only talks to `SyncService`.

**Local queue (migration `002_sync.sql`).**
- Triggers on the synced tables record every local change in `sync_queue` (one row per record: upsert or delete). The queue is stored in the database, so it survives restarts and crashes.
- `sync_records` remembers the cloud version last seen for each record.
- `sync_images` tracks uploads and their retries.
- `sync_conflicts` keeps the losing side of every conflict.
- `sync_deferred` holds remote rows whose parent hasn't arrived yet.
- A queued change is removed only after the server confirms it.

**Each cycle:** refresh the session, pull, push, then download any missing images.

- **Pull.** Rows changed since the last cursor are pulled in pages of 500, ordered by `server_updated_at`, with a 15 s overlap.
  - A row is applied only if its version is newer than the one this device already has.
  - If the record also has a pending local change, the newer `updated_at` wins and the other side is saved in `sync_conflicts`.
- **Push.** Each record's images are uploaded first, then the rows go up in batches of 100. The server's reply says whether each write won.
- **Deletes.** A delete becomes a *tombstone* (`tombstoned_at`) instead of a hard delete. The tombstone carries the moment the user deleted the record, not the moment it was uploaded. A deletion that is older than the stored edit is refused, and the device that sent it gets the record back (with the records and images deleted along with it). An older copy on another device can't bring a deleted record back; an edit made after the deletion does.
- **Undo.** A scan inside its 5-second Undo window (`deleted_at` set locally) is never uploaded or deleted in the cloud. The delete goes up only after the purge (when the window ends, or when the app reopens after closing during the window). A new scan that's deleted and then restored with Undo stays in the cloud unchanged.
- **Images.**
  - Files are de-duplicated by SHA-256, so two records sharing an image upload it once.
  - A device downloads missing files and keeps them in its local images folder.
  - A local image is deleted only when no record references it anymore.
  - Failed uploads and downloads retry with backoff (5 s doubling, up to 10 min).

**Conflict rule (server trigger `pd_accept_write`).**
1. A write that is older than the stored row is ignored, whether it is an edit (`updated_at`) or a deletion (`tombstoned_at`). The server copy is returned, and the device applies it and records a conflict.
2. A tombstoned row stays tombstoned unless the write is an edit made after the deletion. At exactly the same moment the deletion wins.
3. Otherwise the write is accepted and `version` increases.

The result depends only on when each change was made, not on which device synced first. A record that belongs to a deleted plant is deleted with it, even if that record was edited later; editing the plant itself brings both back. (Until `20261219000000_stale_deletes.sql` deletions skipped the time check, so a stale deletion could remove a newer edit.)

So the latest change wins, and the losing edit is kept locally in `sync_conflicts`, never silently lost.

## Security

- **Sign-in.** Users sign in with email and password through Supabase Auth. The session (access and refresh token) is stored in the app's data folder (`sync_session.json`, file mode 0600 on the PC).
- **Per-user data.** Every table has Row Level Security. A user can read, insert and update only rows whose `user_id = auth.uid()`, and `user_id` is set by the server, not the client. No one can hard-delete: deletes are revoked and there's no delete policy. The `anon` role has no table access.
- **Images.** Storage is a **private** bucket. Policies allow access only inside the folder named after the user's own ID. Downloads use the user's token, never public URLs.
- **No secrets in the builds.** Neither binary contains a URL, key or secret. The user types the project URL and the **anon (publishable) key** into the app once, and the apps save them in `sync_config.json`. On the PC they can come from the env vars `PLANT_DOCTOR_SUPABASE_URL` / `PLANT_DOCTOR_SUPABASE_ANON_KEY` instead. The anon key is safe to hand out, because RLS is what protects the data. The **service_role key must never be put in either app.**
- **HTTPS only.** Both apps refuse non-HTTPS URLs, except `localhost` / `127.0.0.1` / `10.0.2.2` for local testing. The Android network security config blocks cleartext traffic to any other host.

## Setup (what you need to do)

1. Create a project at <https://supabase.com> (the free tier is enough).
2. Apply the schema. Either paste `supabase/migrations/20261031000000_plant_doctor_sync.sql` into **SQL Editor → Run**, or run:
   ```bash
   supabase link --project-ref <ref>
   ```
   ```bash
   supabase db push
   ```
   This creates the tables, the trigger, the RLS policies, the private `plant-images` bucket and its storage policies.
3. In **Authentication → Providers → Email**, keep email sign-up enabled. If "Confirm email" is on, new users must click the email link before signing in; the apps say so after **Create account**.
4. Copy **Project URL** and the **anon / publishable key** from **Project Settings → API**.
5. Enter the URL and key in the apps:
   - **Phone:** tap the sync chip → enter URL and key → email and password → *Sign in*, or tick *Create account*.
   - **PC:** **☁️ Cloud sync** panel → same fields.
   
   Use the same account on both devices.
6. On first sign-in, everything already on that device is uploaded and merged with what the account already has.

Schema changes later: add a new file in `supabase/migrations/` (never edit the shipped one) and run `supabase db push`. `python sync_phone_texts.py` on the PC copies cloud migrations into `db/cloud/` together with the local ones.

## Testing

`~/plant-disease/tests/supabase_local.py` is a local stand-in for Supabase. It runs a real PostgreSQL 16 (pgserver) and real PostgREST 16.5, with a small gateway on `http://localhost:54321` for `/auth/v1` and `/storage/v1`. It runs the **same** migration file, and storage access is checked by the same RLS policies.

- PC engine tests (20 tests, including two devices, offline queue, conflicts, Undo, stale deletions in both arrival orders, another user can't see data):
  ```bash
  .venv/bin/python -m unittest tests.test_cloud_sync
  ```
- Phone ↔ PC scenarios, run from Git Bash on Windows. It runs the phone's Dart sync code (`test/cloud_interop_test.dart`) and the PC code (`tests/cloud_interop.py`) in turns on one account, and covers 12 scenarios: Android → Windows plant and scan, Windows → Android plant, treatment update, images on both sides, offline edits, simultaneous edits, scan deletion, Undo, restarts, and a deletion older than the other device's edit (both arrival orders).
  ```bash
  bash //wsl.localhost/Ubuntu-24.04/home/owner/plant-disease/tests/run_cloud_interop.sh
  ```
  Add `<URL> <ANON_KEY>` after the script path to run against a real project. With a real project, scenario 6 needs you to cut the network by hand.

## Limitations

- **Not yet run against a real Supabase project.** It was verified only against the local stand-in, which uses the same Postgres/PostgREST and the same SQL, but emulates Auth and Storage. Run the interop script with your project URL and key once it's set up.
- **Polling, not live updates.** Changes from the other device arrive within about 30 s (or right away with *Sync now*). Supabase Realtime isn't used. A page that's already open (for example a plant's detail page) refreshes when it's reopened. The lists and the home screen refresh on their own.
- **Clock-based ordering.** "Latest wins" compares each device's `updated_at` clock. A device with a badly wrong clock can win or lose edits it shouldn't. The losing side is still kept in `sync_conflicts`, but there's no screen yet to review or restore it.
- **Nothing is cleaned up in the cloud.** Tombstones and image files stay in the cloud. Nothing purges them automatically, by design, since a device might be offline for a long time. Cleaning up needs a manual SQL/storage job once all devices have synced.
- **Changing accounts merges data.** Signing in with a different account uploads this device's local data into that account. Signing out doesn't delete local data.
- **Same schema on both apps.** Both apps must have the same schema version. An old app talking to a newer cloud schema isn't handled.
