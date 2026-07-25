-- mod-loom — Challenges + Trials per-character / shared state (characters DB).
--
-- character_loom_challenges_active     : the character's currently active challenge set
--   (survives relog — SS 2800 active flags are rebuilt from this on login). Group
--   exclusivity (one active challenge per mod_loom_challenges.group_id != 0) is
--   enforced by LoomChallenges.cpp at start time, not by schema.
-- character_loom_challenge_completions : per challenge — how many times completed
--   (reached Loom.Challenges.CompleteLevel while active) and the best level reached
--   while the challenge was active. Drives SS 2803 "<id>:<count>:<bestLevel>;...".
-- loom_trials                          : player-authored custom trials, shared
--   server-wide. `name` is wire-sanitized (no , ; | tab); `body` is an opaque blob
--   from the client (never echoed into wire list bodies). Drives SS 2810.
-- loom_trial_votes                     : one-vote-per-account dedupe for the
--   toggle-upvote behind CS 2815 (rating column on loom_trials is the running sum).
-- character_loom_trial_active          : the character's active trial (0 = none);
--   feeds the per-requester active flag in SS 2810.
CREATE TABLE IF NOT EXISTS `character_loom_challenges_active` (
  `guid`          INT UNSIGNED  NOT NULL,
  `challenge_id`  INT UNSIGNED  NOT NULL,
  PRIMARY KEY (`guid`, `challenge_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `character_loom_challenge_completions` (
  `guid`          INT UNSIGNED  NOT NULL,
  `challenge_id`  INT UNSIGNED  NOT NULL,
  `count`         INT UNSIGNED  NOT NULL DEFAULT 0,
  `best_level`    INT UNSIGNED  NOT NULL DEFAULT 0,
  PRIMARY KEY (`guid`, `challenge_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `loom_trials` (
  `trial_id`    INT UNSIGNED  NOT NULL AUTO_INCREMENT,
  `owner_guid`  INT UNSIGNED  NOT NULL,
  `name`        VARCHAR(64)   NOT NULL,
  `body`        TEXT          NOT NULL,
  `rating`      INT           NOT NULL DEFAULT 0,
  `created_at`  TIMESTAMP     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at`  TIMESTAMP     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`trial_id`),
  KEY `idx_owner` (`owner_guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `loom_trial_votes` (
  `trial_id`    INT UNSIGNED  NOT NULL,
  `account_id`  INT UNSIGNED  NOT NULL,
  PRIMARY KEY (`trial_id`, `account_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `character_loom_trial_active` (
  `guid`      INT UNSIGNED  NOT NULL,
  `trial_id`  INT UNSIGNED  NOT NULL DEFAULT 0,
  PRIMARY KEY (`guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
