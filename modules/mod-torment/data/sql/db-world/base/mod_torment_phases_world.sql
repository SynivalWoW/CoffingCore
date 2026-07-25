-- mod-torment — per-tier world phasing (Loom.Torment.PhasePerTier)
--
-- Each Torment tier is its own world phase (Ebonhold-style):
--   Tier 1 (Normal)  = phase bit 0  (mask 1, the stock default)
--   Tiers 2-5        = phase bits 5-8 (masks 32 / 64 / 128 / 256)
-- Bits 1-4 are reserved for mod-guild-village (it allocates single-bit village
-- phases from bit 1 upward) and bits 10-31 for mod-tower-of-souls run phases.
--
-- World creatures/gameobjects must be visible in EVERY tier phase so players on
-- different tiers can't see each other but share the same mobs:
--   481 = 1 | 32 | 64 | 128 | 256  (bit 0 + bits 5-8)
--
-- Scope: continents only (0/1/530/571) — the module only phases players there.
-- Only rows currently in the default phase are touched, preserving special
-- phased spawns (quest/DK-zone phasing, guild-village, tower spawns, etc.).
-- Idempotent by construction: once rewritten to 481 the WHERE no longer matches.
UPDATE `creature`   SET `phaseMask` = 481 WHERE `phaseMask` = 1 AND `map` IN (0, 1, 530, 571);
UPDATE `gameobject` SET `phaseMask` = 481 WHERE `phaseMask` = 1 AND `map` IN (0, 1, 530, 571);
