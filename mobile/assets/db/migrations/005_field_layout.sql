-- Version 5: the farm layout and the farmer's own diagnosis.
--   block, row_no, position_no: where the tree stands (block B, row 3, tree 12 = "B-03-12"). One tree per spot is
--                 checked by the apps (not by a UNIQUE index, so two devices that placed a tree on the same spot
--                 before syncing do not break the sync; the app shows the clash on the field map).
--   variety:      the cultivar (Golden Delicious, Starking...).
--   confirmed_class, confirmed_at: the diagnosis the farmer confirmed (a class id such as Apple___Apple_scab).
--                 The model can be wrong, so the tree's official state is this one, not the last scan.
ALTER TABLE plants ADD COLUMN block TEXT CHECK (block IS NULL OR length(block) BETWEEN 1 AND 8);
ALTER TABLE plants ADD COLUMN row_no INTEGER CHECK (row_no IS NULL OR row_no >= 1);
ALTER TABLE plants ADD COLUMN position_no INTEGER CHECK (position_no IS NULL OR position_no >= 1);
ALTER TABLE plants ADD COLUMN variety TEXT;
ALTER TABLE plants ADD COLUMN confirmed_class TEXT;
ALTER TABLE plants ADD COLUMN confirmed_at TEXT;
CREATE INDEX idx_plants_field ON plants (block, row_no, position_no);
