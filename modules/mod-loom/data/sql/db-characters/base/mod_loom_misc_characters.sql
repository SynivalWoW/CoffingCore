-- mod-loom — misc systems (characters DB)
-- Intensity: the Ebonhold escalating-danger meter (rises with kill speed,
-- decays out of combat). One row per character; cooldown_end gates the
-- voluntary "accept higher intensity" (Soul Swap) action across relogs.
CREATE TABLE IF NOT EXISTS `character_loom_misc_intensity` (
  `guid`         INT UNSIGNED    NOT NULL,
  `intensity`    INT UNSIGNED    NOT NULL DEFAULT 0,
  `cooldown_end` BIGINT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Generic rate-limited action tracker (only action_id 1 = paid instance reset
-- exists today, but the design stays generic per the client contract).
-- `count` = paid uses this window; `next_reset_time` = unix epoch seconds when
-- the count returns to 0 (the window then advances by the configured period).
CREATE TABLE IF NOT EXISTS `character_loom_misc_actions` (
  `guid`            INT UNSIGNED    NOT NULL,
  `action_id`       INT UNSIGNED    NOT NULL,
  `count`           INT UNSIGNED    NOT NULL DEFAULT 0,
  `next_reset_time` BIGINT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`guid`, `action_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
