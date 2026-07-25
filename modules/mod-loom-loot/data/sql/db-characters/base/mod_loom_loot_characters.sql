-- ============================================================================
-- mod-loom-loot — Characters DB schema
--
-- Target database: acore_characters (standard AzerothCore default)
-- Per-instance affix roll storage. One row per item GUID.
-- Cleanup runs through PlayerScript GlobalScript::OnItemDelFromDB hook.
-- ============================================================================

-- LEGACY single prefix+suffix table. Retained for rollback + the one-time
-- migration into loom_loot_item_affix_slots (see LoomLoot_EnsureSchema). New
-- rolls no longer write here.
CREATE TABLE IF NOT EXISTS `loom_loot_item_affixes` (
  `item_guid`         BIGINT UNSIGNED NOT NULL
                      COMMENT 'item_instance.guid (low part)',
  `tier`              TINYINT UNSIGNED NOT NULL DEFAULT 0
                      COMMENT '0=Normal, 1=Heroic, 2=Mythic, 3=Ascended, 4=Luminant, 5=Ramza''s Luminant',
  `prefix_id`         INT UNSIGNED NOT NULL DEFAULT 0,
  `prefix_magnitude`  INT NOT NULL DEFAULT 0,
  `suffix_id`         INT UNSIGNED NOT NULL DEFAULT 0,
  `suffix_magnitude`  INT NOT NULL DEFAULT 0,
  `rolled_at`         TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`item_guid`),
  KEY `idx_tier` (`tier`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Multi-affix storage: one row per affix on an item (rarity governs how many,
-- up to 3). Replaces the fixed prefix/suffix pair above. Cleanup runs through
-- GlobalScript::OnItemDelFromDB; self-heal + migration in LoomLoot_EnsureSchema.
CREATE TABLE IF NOT EXISTS `loom_loot_item_affix_slots` (
  `item_guid`  BIGINT UNSIGNED  NOT NULL COMMENT 'item_instance.guid (low part)',
  `slot_idx`   TINYINT UNSIGNED NOT NULL COMMENT '0..2 affix slot on this item',
  `kind`       TINYINT UNSIGNED NOT NULL DEFAULT 0 COMMENT '0=prefix (leading word), 1=suffix (of X)',
  `affix_id`   INT UNSIGNED     NOT NULL DEFAULT 0 COMMENT 'id in loom_loot_affix_prefix / _suffix',
  `stat_type`  TINYINT UNSIGNED NOT NULL DEFAULT 0 COMMENT 'cached ITEM_MOD_* (0 => recover from pool)',
  `magnitude`  INT              NOT NULL DEFAULT 0,
  `tier`       TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `rank`       TINYINT UNSIGNED NOT NULL DEFAULT 1 COMMENT 'B2 per-instance effect rank 1..8 (start = forged tier)',
  `rolled_at`  TIMESTAMP        NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`item_guid`,`slot_idx`),
  KEY `idx_tier` (`tier`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
