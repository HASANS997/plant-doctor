-- Version 3: every plant gets its own number inside its type (Apple #1, Apple #2, Apple #3...), so a farmer
-- with several trees of the same type can tell them apart. The name stays (optional nickname).
-- Existing plants are numbered by the order they were added.
ALTER TABLE plants ADD COLUMN plant_no INTEGER CHECK (plant_no IS NULL OR plant_no >= 1);
UPDATE plants SET plant_no = (
  SELECT COUNT(*) FROM plants p2
  WHERE p2.species = plants.species
    AND (p2.date_added < plants.date_added OR (p2.date_added = plants.date_added AND p2.plant_id <= plants.plant_id))
);
CREATE INDEX idx_plants_species_no ON plants (species, plant_no);
