-- Plant Doctor shared database, version 1 (phone app + PC app).
-- Columns follow assets/db/entities.json. Never edit a migration that has shipped:
-- add 002_*.sql instead. Each file runs once, in a transaction, and PRAGMA user_version
-- records the last one applied.

CREATE TABLE meta (
  key TEXT PRIMARY KEY NOT NULL,
  value TEXT
);

CREATE TABLE plants (
  plant_id TEXT PRIMARY KEY NOT NULL,
  name TEXT NOT NULL CHECK (length(trim(name)) > 0),
  species TEXT NOT NULL CHECK (length(species) > 0),
  image_path TEXT,
  location TEXT,
  date_added TEXT NOT NULL,
  notes TEXT,
  is_favorite INTEGER NOT NULL DEFAULT 0 CHECK (is_favorite IN (0, 1)),
  updated_at TEXT NOT NULL
);
CREATE INDEX idx_plants_species ON plants (species);

CREATE TABLE scans (
  scan_id TEXT PRIMARY KEY NOT NULL,
  plant_id TEXT NOT NULL REFERENCES plants (plant_id) ON DELETE CASCADE,
  scan_date TEXT NOT NULL,
  image_path TEXT NOT NULL,
  disease_name TEXT NOT NULL CHECK (length(disease_name) > 0),
  confidence_score REAL NOT NULL CHECK (confidence_score BETWEEN 0 AND 1),
  severity TEXT NOT NULL CHECK (severity IN ('none', 'low', 'medium', 'high')),
  symptoms TEXT,
  diagnosis_notes TEXT,
  thermal_image_path TEXT,
  thermal_type TEXT CHECK (thermal_type IN ('actual', 'estimated')),
  status TEXT NOT NULL CHECK (status IN ('healthy', 'active', 'treating', 'resolved', 'uncertain')),
  plant_ratio REAL CHECK (plant_ratio BETWEEN 0 AND 1),
  looks_like_leaf INTEGER NOT NULL DEFAULT 1 CHECK (looks_like_leaf IN (0, 1)),
  photo_count INTEGER NOT NULL DEFAULT 1 CHECK (photo_count >= 1),
  agree_count INTEGER NOT NULL DEFAULT 1 CHECK (agree_count >= 0),
  model_ms REAL CHECK (model_ms >= 0),
  total_ms REAL CHECK (total_ms >= 0),
  device TEXT,
  image_hash TEXT,
  session_hash TEXT,
  -- set while the scan waits out its Undo time; the scan is hidden and purged afterwards
  deleted_at TEXT,
  updated_at TEXT NOT NULL
);
CREATE INDEX idx_scans_plant_date ON scans (plant_id, scan_date);
CREATE INDEX idx_scans_date ON scans (scan_date);
CREATE INDEX idx_scans_deleted ON scans (deleted_at);

-- the top 3 classes of a scan (rank 1 = disease_name)
CREATE TABLE scan_predictions (
  scan_id TEXT NOT NULL REFERENCES scans (scan_id) ON DELETE CASCADE,
  rank INTEGER NOT NULL CHECK (rank >= 1),
  class_id TEXT NOT NULL CHECK (length(class_id) > 0),
  probability REAL NOT NULL CHECK (probability BETWEEN 0 AND 1),
  PRIMARY KEY (scan_id, rank)
);

CREATE TABLE treatments (
  treatment_id TEXT PRIMARY KEY NOT NULL,
  plant_id TEXT NOT NULL REFERENCES plants (plant_id) ON DELETE CASCADE,
  scan_id TEXT REFERENCES scans (scan_id) ON DELETE SET NULL,
  treatment_name TEXT NOT NULL CHECK (length(trim(treatment_name)) > 0),
  description TEXT,
  start_date TEXT NOT NULL,
  end_date TEXT CHECK (end_date IS NULL OR end_date >= start_date),
  status TEXT NOT NULL CHECK (status IN ('pending', 'in_progress', 'completed', 'cancelled')),
  notes TEXT,
  updated_at TEXT NOT NULL
);
CREATE INDEX idx_treatments_plant ON treatments (plant_id);
CREATE INDEX idx_treatments_scan ON treatments (scan_id);
CREATE INDEX idx_treatments_status ON treatments (status);

CREATE TABLE treatment_tasks (
  task_id TEXT PRIMARY KEY NOT NULL,
  treatment_id TEXT NOT NULL REFERENCES treatments (treatment_id) ON DELETE CASCADE,
  title TEXT NOT NULL CHECK (length(trim(title)) > 0),
  description TEXT,
  due_date TEXT,
  is_completed INTEGER NOT NULL DEFAULT 0 CHECK (is_completed IN (0, 1)),
  completed_at TEXT,
  sort_order INTEGER NOT NULL DEFAULT 0 CHECK (sort_order >= 0),
  updated_at TEXT NOT NULL
);
CREATE INDEX idx_tasks_treatment ON treatment_tasks (treatment_id, sort_order);

CREATE TABLE plant_progress (
  progress_id TEXT PRIMARY KEY NOT NULL,
  plant_id TEXT NOT NULL REFERENCES plants (plant_id) ON DELETE CASCADE,
  scan_id TEXT REFERENCES scans (scan_id) ON DELETE SET NULL,
  image_path TEXT,
  record_date TEXT NOT NULL,
  health_score REAL CHECK (health_score BETWEEN 0 AND 100),
  notes TEXT,
  updated_at TEXT NOT NULL
);
CREATE INDEX idx_progress_plant_date ON plant_progress (plant_id, record_date);
CREATE INDEX idx_progress_scan ON plant_progress (scan_id);

CREATE TABLE reminders (
  reminder_id TEXT PRIMARY KEY NOT NULL,
  -- NULL = a general reminder, not tied to one plant
  plant_id TEXT REFERENCES plants (plant_id) ON DELETE CASCADE,
  treatment_id TEXT REFERENCES treatments (treatment_id) ON DELETE SET NULL,
  title TEXT NOT NULL CHECK (length(trim(title)) > 0),
  description TEXT,
  reminder_type TEXT NOT NULL CHECK (reminder_type IN ('watering', 'fertilizing', 'treatment', 're_scan')),
  scheduled_at TEXT NOT NULL,
  repeat_rule TEXT,
  is_enabled INTEGER NOT NULL DEFAULT 1 CHECK (is_enabled IN (0, 1)),
  last_triggered_at TEXT,
  updated_at TEXT NOT NULL
);
CREATE INDEX idx_reminders_plant ON reminders (plant_id);
CREATE INDEX idx_reminders_treatment ON reminders (treatment_id);
CREATE INDEX idx_reminders_scheduled ON reminders (is_enabled, scheduled_at);

-- Tombstones: which records were deleted and when, so a sync can delete them on the
-- other device too instead of bringing them back. Kept by the triggers below.
CREATE TABLE deleted_records (
  table_name TEXT NOT NULL,
  record_id TEXT NOT NULL,
  deleted_at TEXT NOT NULL,
  PRIMARY KEY (table_name, record_id)
);

CREATE TRIGGER trg_plants_deleted AFTER DELETE ON plants BEGIN
  INSERT OR REPLACE INTO deleted_records VALUES ('plants', OLD.plant_id, strftime('%Y-%m-%dT%H:%M:%fZ', 'now'));
END;
CREATE TRIGGER trg_scans_deleted AFTER DELETE ON scans BEGIN
  INSERT OR REPLACE INTO deleted_records VALUES ('scans', OLD.scan_id, strftime('%Y-%m-%dT%H:%M:%fZ', 'now'));
END;
CREATE TRIGGER trg_treatments_deleted AFTER DELETE ON treatments BEGIN
  INSERT OR REPLACE INTO deleted_records VALUES ('treatments', OLD.treatment_id, strftime('%Y-%m-%dT%H:%M:%fZ', 'now'));
END;
CREATE TRIGGER trg_tasks_deleted AFTER DELETE ON treatment_tasks BEGIN
  INSERT OR REPLACE INTO deleted_records VALUES ('treatment_tasks', OLD.task_id, strftime('%Y-%m-%dT%H:%M:%fZ', 'now'));
END;
CREATE TRIGGER trg_progress_deleted AFTER DELETE ON plant_progress BEGIN
  INSERT OR REPLACE INTO deleted_records VALUES ('plant_progress', OLD.progress_id, strftime('%Y-%m-%dT%H:%M:%fZ', 'now'));
END;
CREATE TRIGGER trg_reminders_deleted AFTER DELETE ON reminders BEGIN
  INSERT OR REPLACE INTO deleted_records VALUES ('reminders', OLD.reminder_id, strftime('%Y-%m-%dT%H:%M:%fZ', 'now'));
END;

-- a record that comes back (restored by a sync) is no longer deleted
CREATE TRIGGER trg_plants_added AFTER INSERT ON plants BEGIN
  DELETE FROM deleted_records WHERE table_name = 'plants' AND record_id = NEW.plant_id;
END;
CREATE TRIGGER trg_scans_added AFTER INSERT ON scans BEGIN
  DELETE FROM deleted_records WHERE table_name = 'scans' AND record_id = NEW.scan_id;
END;
CREATE TRIGGER trg_treatments_added AFTER INSERT ON treatments BEGIN
  DELETE FROM deleted_records WHERE table_name = 'treatments' AND record_id = NEW.treatment_id;
END;
CREATE TRIGGER trg_tasks_added AFTER INSERT ON treatment_tasks BEGIN
  DELETE FROM deleted_records WHERE table_name = 'treatment_tasks' AND record_id = NEW.task_id;
END;
CREATE TRIGGER trg_progress_added AFTER INSERT ON plant_progress BEGIN
  DELETE FROM deleted_records WHERE table_name = 'plant_progress' AND record_id = NEW.progress_id;
END;
CREATE TRIGGER trg_reminders_added AFTER INSERT ON reminders BEGIN
  DELETE FROM deleted_records WHERE table_name = 'reminders' AND record_id = NEW.reminder_id;
END;
