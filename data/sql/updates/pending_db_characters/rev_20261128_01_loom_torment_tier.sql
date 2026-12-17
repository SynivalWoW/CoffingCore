ALTER TABLE characters
  ADD COLUMN loom_torment_tier TINYINT UNSIGNED NOT NULL DEFAULT 0 AFTER extraBonusTalentCount;
