-- mod-loom — Build Library (characters DB).
--
-- loom_builds          : the server-wide shared build library. `body` is the opaque
--   "<entry>:<rank>;..." advancement-node payload published by the build editor
--   (canonicalised server-side to digits/':'/';' only); `name` is sanitised of the
--   wire delimiters (, ; | tab newline) before storage. `rating` mirrors the row
--   count in loom_build_votes (toggle-upvote, one vote per account).
-- loom_build_votes     : one-vote-per-ACCOUNT dedupe behind CS 2903 (rate).
-- loom_build_bookmarks : per-CHARACTER bookmark set behind CS 2905; feeds the
--   `bookmarked` flag in the SS 2900 list.
CREATE TABLE IF NOT EXISTS `loom_builds` (
  `build_id`    INT UNSIGNED  NOT NULL AUTO_INCREMENT,
  `owner_guid`  INT UNSIGNED  NOT NULL,
  `name`        VARCHAR(64)   NOT NULL DEFAULT 'Build',
  `class`       INT UNSIGNED  NOT NULL DEFAULT 0,
  `spec`        INT UNSIGNED  NOT NULL DEFAULT 0,
  `body`        MEDIUMTEXT    NOT NULL,
  `rating`      INT           NOT NULL DEFAULT 0,
  `created`     TIMESTAMP     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`build_id`),
  KEY `idx_owner` (`owner_guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `loom_build_votes` (
  `build_id`  INT UNSIGNED  NOT NULL,
  `account`   INT UNSIGNED  NOT NULL,
  PRIMARY KEY (`build_id`, `account`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `loom_build_bookmarks` (
  `guid`      INT UNSIGNED  NOT NULL,
  `build_id`  INT UNSIGNED  NOT NULL,
  PRIMARY KEY (`guid`, `build_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
