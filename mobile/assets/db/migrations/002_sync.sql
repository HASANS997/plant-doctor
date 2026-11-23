-- Cloud sync bookkeeping (Supabase), version 2. These tables are local to each device and are
-- never uploaded themselves. See SYNC.md.
--
-- (Triggers use ON CONFLICT ... DO UPDATE rather than INSERT OR REPLACE: inside a trigger SQLite applies the
-- outer statement's conflict policy, which would abort the user's change instead of replacing the queue row.)
--
-- sync_queue: every local change waiting to be uploaded, one row per record (the latest change wins).
-- It is persistent, so offline edits survive restarts. Changes that a sync applies from the cloud
-- are not queued again: the sync writes the record id to meta.sync_applying while it applies it.
CREATE TABLE sync_queue (
  table_name TEXT NOT NULL,
  record_id TEXT NOT NULL,
  op TEXT NOT NULL CHECK (op IN ('upsert', 'delete')),
  queued_at TEXT NOT NULL,
  attempts INTEGER NOT NULL DEFAULT 0 CHECK (attempts >= 0),
  next_attempt_at TEXT,
  last_error TEXT,
  PRIMARY KEY (table_name, record_id)
);
CREATE INDEX idx_sync_queue_due ON sync_queue (next_attempt_at);

-- the last cloud version of each record this device has seen (server version number + edit time)
CREATE TABLE sync_records (
  table_name TEXT NOT NULL,
  record_id TEXT NOT NULL,
  version INTEGER NOT NULL CHECK (version >= 1),
  updated_at TEXT NOT NULL,
  PRIMARY KEY (table_name, record_id)
);

-- concurrent edits: both versions are kept here, so the one that lost is never silently lost
CREATE TABLE sync_conflicts (
  conflict_id TEXT PRIMARY KEY NOT NULL,
  table_name TEXT NOT NULL,
  record_id TEXT NOT NULL,
  kept TEXT NOT NULL CHECK (kept IN ('local', 'remote')),
  local_row TEXT,
  remote_row TEXT,
  detected_at TEXT NOT NULL
);
CREATE INDEX idx_sync_conflicts_record ON sync_conflicts (table_name, record_id);

-- image files: content hash, what is already in cloud storage, and retry state for uploads/downloads
CREATE TABLE sync_images (
  path TEXT PRIMARY KEY NOT NULL,
  sha256 TEXT,
  size_bytes INTEGER,
  uploaded_sha256 TEXT,
  remote_sha256 TEXT,
  attempts INTEGER NOT NULL DEFAULT 0 CHECK (attempts >= 0),
  next_attempt_at TEXT,
  last_error TEXT
);

-- cloud records that could not be applied yet (for example, their plant has not arrived)
CREATE TABLE sync_deferred (
  table_name TEXT NOT NULL,
  record_id TEXT NOT NULL,
  row TEXT NOT NULL,
  received_at TEXT NOT NULL,
  PRIMARY KEY (table_name, record_id)
);

CREATE TRIGGER trg_plants_sync_insert AFTER INSERT ON plants WHEN (SELECT value FROM meta WHERE key = 'sync_applying') IS NOT NEW.plant_id BEGIN
  INSERT INTO sync_queue (table_name, record_id, op, queued_at) VALUES ('plants', NEW.plant_id, 'upsert', strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
    ON CONFLICT (table_name, record_id) DO UPDATE SET op = excluded.op, queued_at = excluded.queued_at,
    attempts = 0, next_attempt_at = NULL, last_error = NULL;
END;
CREATE TRIGGER trg_plants_sync_update AFTER UPDATE ON plants WHEN (SELECT value FROM meta WHERE key = 'sync_applying') IS NOT NEW.plant_id BEGIN
  INSERT INTO sync_queue (table_name, record_id, op, queued_at) VALUES ('plants', NEW.plant_id, 'upsert', strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
    ON CONFLICT (table_name, record_id) DO UPDATE SET op = excluded.op, queued_at = excluded.queued_at,
    attempts = 0, next_attempt_at = NULL, last_error = NULL;
END;
CREATE TRIGGER trg_plants_sync_delete AFTER DELETE ON plants WHEN (SELECT value FROM meta WHERE key = 'sync_applying') IS NOT OLD.plant_id BEGIN
  INSERT INTO sync_queue (table_name, record_id, op, queued_at) VALUES ('plants', OLD.plant_id, 'delete', strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
    ON CONFLICT (table_name, record_id) DO UPDATE SET op = excluded.op, queued_at = excluded.queued_at,
    attempts = 0, next_attempt_at = NULL, last_error = NULL;
END;
CREATE TRIGGER trg_scans_sync_insert AFTER INSERT ON scans WHEN (SELECT value FROM meta WHERE key = 'sync_applying') IS NOT NEW.scan_id BEGIN
  INSERT INTO sync_queue (table_name, record_id, op, queued_at) VALUES ('scans', NEW.scan_id, 'upsert', strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
    ON CONFLICT (table_name, record_id) DO UPDATE SET op = excluded.op, queued_at = excluded.queued_at,
    attempts = 0, next_attempt_at = NULL, last_error = NULL;
END;
CREATE TRIGGER trg_scans_sync_update AFTER UPDATE ON scans WHEN (SELECT value FROM meta WHERE key = 'sync_applying') IS NOT NEW.scan_id BEGIN
  INSERT INTO sync_queue (table_name, record_id, op, queued_at) VALUES ('scans', NEW.scan_id, 'upsert', strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
    ON CONFLICT (table_name, record_id) DO UPDATE SET op = excluded.op, queued_at = excluded.queued_at,
    attempts = 0, next_attempt_at = NULL, last_error = NULL;
END;
CREATE TRIGGER trg_scans_sync_delete AFTER DELETE ON scans WHEN (SELECT value FROM meta WHERE key = 'sync_applying') IS NOT OLD.scan_id BEGIN
  INSERT INTO sync_queue (table_name, record_id, op, queued_at) VALUES ('scans', OLD.scan_id, 'delete', strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
    ON CONFLICT (table_name, record_id) DO UPDATE SET op = excluded.op, queued_at = excluded.queued_at,
    attempts = 0, next_attempt_at = NULL, last_error = NULL;
END;
CREATE TRIGGER trg_treatments_sync_insert AFTER INSERT ON treatments WHEN (SELECT value FROM meta WHERE key = 'sync_applying') IS NOT NEW.treatment_id BEGIN
  INSERT INTO sync_queue (table_name, record_id, op, queued_at) VALUES ('treatments', NEW.treatment_id, 'upsert', strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
    ON CONFLICT (table_name, record_id) DO UPDATE SET op = excluded.op, queued_at = excluded.queued_at,
    attempts = 0, next_attempt_at = NULL, last_error = NULL;
END;
CREATE TRIGGER trg_treatments_sync_update AFTER UPDATE ON treatments WHEN (SELECT value FROM meta WHERE key = 'sync_applying') IS NOT NEW.treatment_id BEGIN
  INSERT INTO sync_queue (table_name, record_id, op, queued_at) VALUES ('treatments', NEW.treatment_id, 'upsert', strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
    ON CONFLICT (table_name, record_id) DO UPDATE SET op = excluded.op, queued_at = excluded.queued_at,
    attempts = 0, next_attempt_at = NULL, last_error = NULL;
END;
CREATE TRIGGER trg_treatments_sync_delete AFTER DELETE ON treatments WHEN (SELECT value FROM meta WHERE key = 'sync_applying') IS NOT OLD.treatment_id BEGIN
  INSERT INTO sync_queue (table_name, record_id, op, queued_at) VALUES ('treatments', OLD.treatment_id, 'delete', strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
    ON CONFLICT (table_name, record_id) DO UPDATE SET op = excluded.op, queued_at = excluded.queued_at,
    attempts = 0, next_attempt_at = NULL, last_error = NULL;
END;
CREATE TRIGGER trg_treatment_tasks_sync_insert AFTER INSERT ON treatment_tasks WHEN (SELECT value FROM meta WHERE key = 'sync_applying') IS NOT NEW.task_id BEGIN
  INSERT INTO sync_queue (table_name, record_id, op, queued_at) VALUES ('treatment_tasks', NEW.task_id, 'upsert', strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
    ON CONFLICT (table_name, record_id) DO UPDATE SET op = excluded.op, queued_at = excluded.queued_at,
    attempts = 0, next_attempt_at = NULL, last_error = NULL;
END;
CREATE TRIGGER trg_treatment_tasks_sync_update AFTER UPDATE ON treatment_tasks WHEN (SELECT value FROM meta WHERE key = 'sync_applying') IS NOT NEW.task_id BEGIN
  INSERT INTO sync_queue (table_name, record_id, op, queued_at) VALUES ('treatment_tasks', NEW.task_id, 'upsert', strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
    ON CONFLICT (table_name, record_id) DO UPDATE SET op = excluded.op, queued_at = excluded.queued_at,
    attempts = 0, next_attempt_at = NULL, last_error = NULL;
END;
CREATE TRIGGER trg_treatment_tasks_sync_delete AFTER DELETE ON treatment_tasks WHEN (SELECT value FROM meta WHERE key = 'sync_applying') IS NOT OLD.task_id BEGIN
  INSERT INTO sync_queue (table_name, record_id, op, queued_at) VALUES ('treatment_tasks', OLD.task_id, 'delete', strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
    ON CONFLICT (table_name, record_id) DO UPDATE SET op = excluded.op, queued_at = excluded.queued_at,
    attempts = 0, next_attempt_at = NULL, last_error = NULL;
END;
CREATE TRIGGER trg_plant_progress_sync_insert AFTER INSERT ON plant_progress WHEN (SELECT value FROM meta WHERE key = 'sync_applying') IS NOT NEW.progress_id BEGIN
  INSERT INTO sync_queue (table_name, record_id, op, queued_at) VALUES ('plant_progress', NEW.progress_id, 'upsert', strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
    ON CONFLICT (table_name, record_id) DO UPDATE SET op = excluded.op, queued_at = excluded.queued_at,
    attempts = 0, next_attempt_at = NULL, last_error = NULL;
END;
CREATE TRIGGER trg_plant_progress_sync_update AFTER UPDATE ON plant_progress WHEN (SELECT value FROM meta WHERE key = 'sync_applying') IS NOT NEW.progress_id BEGIN
  INSERT INTO sync_queue (table_name, record_id, op, queued_at) VALUES ('plant_progress', NEW.progress_id, 'upsert', strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
    ON CONFLICT (table_name, record_id) DO UPDATE SET op = excluded.op, queued_at = excluded.queued_at,
    attempts = 0, next_attempt_at = NULL, last_error = NULL;
END;
CREATE TRIGGER trg_plant_progress_sync_delete AFTER DELETE ON plant_progress WHEN (SELECT value FROM meta WHERE key = 'sync_applying') IS NOT OLD.progress_id BEGIN
  INSERT INTO sync_queue (table_name, record_id, op, queued_at) VALUES ('plant_progress', OLD.progress_id, 'delete', strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
    ON CONFLICT (table_name, record_id) DO UPDATE SET op = excluded.op, queued_at = excluded.queued_at,
    attempts = 0, next_attempt_at = NULL, last_error = NULL;
END;
CREATE TRIGGER trg_reminders_sync_insert AFTER INSERT ON reminders WHEN (SELECT value FROM meta WHERE key = 'sync_applying') IS NOT NEW.reminder_id BEGIN
  INSERT INTO sync_queue (table_name, record_id, op, queued_at) VALUES ('reminders', NEW.reminder_id, 'upsert', strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
    ON CONFLICT (table_name, record_id) DO UPDATE SET op = excluded.op, queued_at = excluded.queued_at,
    attempts = 0, next_attempt_at = NULL, last_error = NULL;
END;
CREATE TRIGGER trg_reminders_sync_update AFTER UPDATE ON reminders WHEN (SELECT value FROM meta WHERE key = 'sync_applying') IS NOT NEW.reminder_id BEGIN
  INSERT INTO sync_queue (table_name, record_id, op, queued_at) VALUES ('reminders', NEW.reminder_id, 'upsert', strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
    ON CONFLICT (table_name, record_id) DO UPDATE SET op = excluded.op, queued_at = excluded.queued_at,
    attempts = 0, next_attempt_at = NULL, last_error = NULL;
END;
CREATE TRIGGER trg_reminders_sync_delete AFTER DELETE ON reminders WHEN (SELECT value FROM meta WHERE key = 'sync_applying') IS NOT OLD.reminder_id BEGIN
  INSERT INTO sync_queue (table_name, record_id, op, queued_at) VALUES ('reminders', OLD.reminder_id, 'delete', strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
    ON CONFLICT (table_name, record_id) DO UPDATE SET op = excluded.op, queued_at = excluded.queued_at,
    attempts = 0, next_attempt_at = NULL, last_error = NULL;
END;
-- a scan uploads with its predictions, so a change to them queues the scan (if it is still there)
CREATE TRIGGER trg_predictions_sync_insert AFTER INSERT ON scan_predictions
WHEN (SELECT value FROM meta WHERE key = 'sync_applying') IS NOT NEW.scan_id BEGIN
  INSERT INTO sync_queue (table_name, record_id, op, queued_at) VALUES ('scans', NEW.scan_id, 'upsert', strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
    ON CONFLICT (table_name, record_id) DO NOTHING;
END;

-- everything that existed before sync is uploaded on the first sync
INSERT OR IGNORE INTO sync_queue (table_name, record_id, op, queued_at) SELECT 'plants', plant_id, 'upsert', strftime('%Y-%m-%dT%H:%M:%fZ', 'now') FROM plants;
INSERT OR IGNORE INTO sync_queue (table_name, record_id, op, queued_at) SELECT 'scans', scan_id, 'upsert', strftime('%Y-%m-%dT%H:%M:%fZ', 'now') FROM scans;
INSERT OR IGNORE INTO sync_queue (table_name, record_id, op, queued_at) SELECT 'treatments', treatment_id, 'upsert', strftime('%Y-%m-%dT%H:%M:%fZ', 'now') FROM treatments;
INSERT OR IGNORE INTO sync_queue (table_name, record_id, op, queued_at) SELECT 'treatment_tasks', task_id, 'upsert', strftime('%Y-%m-%dT%H:%M:%fZ', 'now') FROM treatment_tasks;
INSERT OR IGNORE INTO sync_queue (table_name, record_id, op, queued_at) SELECT 'plant_progress', progress_id, 'upsert', strftime('%Y-%m-%dT%H:%M:%fZ', 'now') FROM plant_progress;
INSERT OR IGNORE INTO sync_queue (table_name, record_id, op, queued_at) SELECT 'reminders', reminder_id, 'upsert', strftime('%Y-%m-%dT%H:%M:%fZ', 'now') FROM reminders;
