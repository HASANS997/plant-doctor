# Plant Doctor shared data model

The phone app (`plant doctor.apk`, Flutter) and the desktop app (`plant doctor.exe`, Python/Gradio in WSL `~/plant-disease`) store data in the same SQLite schema. Each device keeps its own copy. When signed in, cloud sync keeps the copies in step (see [SYNC.md](SYNC.md)).

## Where things live

| What | Phone (this repo) | PC (`~/plant-disease`) |
|---|---|---|
| Field specs (used for validation) | `assets/db/entities.json` | `db/entities.json` (copied) |
| Schema / migrations | `assets/db/migrations/NNN_*.sql` | `db/migrations/` (copied) |
| Dashboard queries | `assets/db/stats_queries.json` | `db/stats_queries.json` (copied) |
| Entities, validation, repositories | `lib/data/` | `plant_data/` |
| Database file | `<app files>/plant_doctor/plant_doctor.db` | `plant_data_store/plant_doctor.db` |
| Images | `<app files>/plant_doctor/images/` | `plant_data_store/images/` |

The phone's `assets/db/` folder is the source of truth. After changing it, run `python sync_phone_texts.py` on the PC; it copies the files into `db/`. It refuses to overwrite a migration that has already shipped. To change the schema, add a new migration (`002_...sql`) instead of editing an old one.

## Entities

- **plants**
- **scans**, plus **scan_predictions** (top 3)
- **treatments** and **treatment_tasks**
- **plant_progress**
- **reminders**

`entities.json` lists every field, its type and whether it can be null. The migration adds UUID primary keys, foreign keys, CHECK constraints and indexes.

Shared rules:

- **IDs:** UUID v4. Records imported from the old history format get a UUID v5, so the same old record always gets the same ID.
- **Timestamps:** UTC ISO-8601 with milliseconds and `Z` (`2026-10-31T14:03:22.123Z`). Every table has `updated_at`.
- **Booleans:** `0` or `1`.
- **Image paths:** relative, in the form `images/<file>`, never absolute.
- **Schema version:** stored in `PRAGMA user_version`. An app refuses a database made by a newer version of itself. A corrupt database file is renamed to `.corrupt-<ms>` and a new database is started.

## Deleting and Undo

- History screens read scan records directly; they never keep their own copies.
- Deleting a scan never deletes its plant.
- Deleting a scan first sets `deleted_at`, which hides it.
- **Undo** (5 seconds) clears `deleted_at`. The scan comes back with the same ID, image and position.
- When the 5 seconds run out, the row is removed for good. Its images are deleted only if no other record (plant, scan, thermal image or progress entry) still uses them.
- Both apps also clear any leftover pending deletions when they start.
- Deleting a plant deletes its scans, treatments, progress and reminders.
- Hard deletes are recorded in `deleted_records`, so a merge can apply them on the other device.

## Moving data between devices without the cloud

Cloud sync is described in [SYNC.md](SYNC.md). Without it, to combine two copies:

1. Copy the other device's data folder (`plant_doctor.db` plus `images/`) to the PC.
2. Run:

   ```
   python -m plant_data merge plant_data_store /path/to/other_folder
   ```

   The phone has the same logic in `mergeFrom()` in `lib/data/sync.dart`.

How a merge works:

- **Same record on both sides:** the one with the newer `updated_at` wins.
- **Deletions:** a tombstone (from `deleted_records`) deletes the matching record on the other side, unless that record was edited after the delete.
- **Images:** images missing on this side are copied over. A record whose image file is missing is still kept; the screens show a placeholder.
- **Orphans:** a row whose parent no longer exists (for example, a scan whose plant was deleted) is skipped and counted in the report. The rest of the merge carries on.
- **Pending Undo:** scans waiting for Undo are not transferred.

A real two-way sync service would also need:

- an account or device identity
- a server copy of the tables and the image files
- uploads of the rows changed since the last sync (using `updated_at`) and of the `deleted_records` entries
- the same conflict rules as above

The schema already has the fields this needs.

## Checks

- Phone tests: `flutter test`. `test/data_layer_test.dart` covers CRUD, integrity, Undo, merge and legacy import.
- PC tests: `python -m unittest tests.test_plant_data`.
- Database check: `python -m plant_data check plant_data_store` runs the integrity checks and looks for missing images.
- Cross-app test (the phone code writes, the PC code edits, the phone code verifies and merges):

  ```
  PD_INTEROP_DIR=<dir> PD_INTEROP_STEP=phone_write flutter test test/interop_test.dart
  python tests/interop_check.py <dir>
  PD_INTEROP_DIR=<dir> PD_INTEROP_STEP=phone_verify flutter test test/interop_test.dart
  ```
