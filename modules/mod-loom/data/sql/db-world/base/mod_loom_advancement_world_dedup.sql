-- mod-loom advancement DEDUP transform — NEUTRALIZED 2026-07-12.
-- The master import (mod_loom_advancement_world.sql, 7747-node Bronzebeard superset from the
-- 3-server harvest) is already deduplicated by construction (live GetAllEntries set, PK-enforced).
-- The previous generated dedup targeted old-port entry IDs (1642,1874,1901,2655,34810...) that now
-- collide with legitimate master entries in the 1-7747 range, so it MUST NOT run. Intentionally a no-op.
-- Original preserved at mod_loom_advancement_world_dedup.sql.premaster-bak.
SELECT 1;
