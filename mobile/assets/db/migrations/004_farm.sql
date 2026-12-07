-- Version 4: the farmer account.
--   farm_profile: the farmer and the farm (one row per account; it syncs through the cloud account, so the
--                 phone and the PC show the same farm). The app asks for it once (farm setup).
--   plants.archived_at: plants from before the farm was set up (and their scans, treatments, progress) are
--                 kept in an archive instead of the farm. NULL = a plant of the farm.
ALTER TABLE plants ADD COLUMN archived_at TEXT;

CREATE TABLE farm_profile (
  profile_id TEXT PRIMARY KEY NOT NULL,
  farmer_name TEXT NOT NULL CHECK (length(trim(farmer_name)) > 0),
  farm_name TEXT,
  setup_done_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

CREATE TRIGGER trg_farm_profile_deleted AFTER DELETE ON farm_profile BEGIN
  INSERT OR REPLACE INTO deleted_records VALUES ('farm_profile', OLD.profile_id, strftime('%Y-%m-%dT%H:%M:%fZ', 'now'));
END;
CREATE TRIGGER trg_farm_profile_added AFTER INSERT ON farm_profile BEGIN
  DELETE FROM deleted_records WHERE table_name = 'farm_profile' AND record_id = NEW.profile_id;
END;
CREATE TRIGGER trg_farm_profile_sync_insert AFTER INSERT ON farm_profile WHEN (SELECT value FROM meta WHERE key = 'sync_applying') IS NOT NEW.profile_id BEGIN
  INSERT INTO sync_queue (table_name, record_id, op, queued_at) VALUES ('farm_profile', NEW.profile_id, 'upsert', strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
    ON CONFLICT (table_name, record_id) DO UPDATE SET op = excluded.op, queued_at = excluded.queued_at,
    attempts = 0, next_attempt_at = NULL, last_error = NULL;
END;
CREATE TRIGGER trg_farm_profile_sync_update AFTER UPDATE ON farm_profile WHEN (SELECT value FROM meta WHERE key = 'sync_applying') IS NOT NEW.profile_id BEGIN
  INSERT INTO sync_queue (table_name, record_id, op, queued_at) VALUES ('farm_profile', NEW.profile_id, 'upsert', strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
    ON CONFLICT (table_name, record_id) DO UPDATE SET op = excluded.op, queued_at = excluded.queued_at,
    attempts = 0, next_attempt_at = NULL, last_error = NULL;
END;
CREATE TRIGGER trg_farm_profile_sync_delete AFTER DELETE ON farm_profile WHEN (SELECT value FROM meta WHERE key = 'sync_applying') IS NOT OLD.profile_id BEGIN
  INSERT INTO sync_queue (table_name, record_id, op, queued_at) VALUES ('farm_profile', OLD.profile_id, 'delete', strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
    ON CONFLICT (table_name, record_id) DO UPDATE SET op = excluded.op, queued_at = excluded.queued_at,
    attempts = 0, next_attempt_at = NULL, last_error = NULL;
END;
