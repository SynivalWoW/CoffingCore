-- ============================================================================
-- mod-loom-openworld-flying — "Skies of Azeroth" marker spell (spell_dbc)
--
-- Target database: acore_world
-- Portable: no USE statements, no DELIMITER blocks, no procedures. Re-runnable
-- (DELETE + INSERT). `rank`/other reserved words are not used.
--
-- 2026-07-04 FIX: relocated 600300 -> 600350. 600300 collides with mod-loom-
-- loot's "Imbue Affix (Tier 1)" (affix block 600300-600304) — whichever
-- system's auto-apply SQL ran last would silently win that ID, and
-- mod_loom_openworld_flying.h's compiled SPELL_SKIES_OF_AZEROTH constant is
-- 600350, not 600300, so HasSpell(SPELL_SKIES_OF_AZEROTH) could never be true
-- while this file kept writing to 600300 — confirmed live 2026-07-04 (spell
-- 600350 did not exist in acore_world.spell_dbc at all). 600350 is verified
-- free of the loot module's block. The old 600300 row is left in place
-- (unused, harmless) rather than deleted, matching the already-reviewed fix
-- this was based on.
--
-- 600350  Skies of Azeroth
--   A learnable, hidden PASSIVE marker. Owning it (HasSpell) — or carrying its
--   self-cast dummy aura (HasAura) — is what the compiled PlayerScript checks to
--   unlock flight on map 0 (Eastern Kingdoms) and map 1 (Kalimdor). It mirrors
--   the role of Cold Weather Flying (54197) for Northrend, but the actual flight
--   capability is granted by the module's SetCanFly() logic, not by this aura.
--
-- WHY an explicit column INSERT (not a clone-from-template):
--   AzerothCore loads sSpellStore from Spell.dbc and then OVERLAYS this table, so
--   a "SELECT * FROM spell_dbc WHERE ID = <template>" only works if that template
--   row physically exists in this overlay table. On this realm it frequently does
--   not (the table is a sparse curated set), which makes clone-from-template
--   silently insert zero rows. Every spell_dbc column is NOT NULL DEFAULT 0 (text
--   columns default NULL), so a partial-column INSERT is safe and deterministic:
--   we set only the fields that define a valid hidden passive and let the rest
--   default.
--
-- Field meaning:
--   Attributes 192 = SPELL_ATTR0_PASSIVE (0x40) | SPELL_ATTR0_DO_NOT_DISPLAY
--                    (0x80). Passive => auto-self-cast on learn; DoNotDisplay =>
--                    no spellbook entry / aura icon (important: classic clients do
--                    not have 600300 in their Spell.dbc, so it must stay hidden).
--   Effect_1 6      = SPELL_EFFECT_APPLY_AURA
--   EffectAura_1 4  = SPELL_AURA_DUMMY (inert; pure marker)
--   ImplicitTargetA_1 1 = TARGET_UNIT_CASTER
--   EquippedItemClass -1 = no equipped-item requirement
--   DurationIndex 21 = the long/standard index the realm's other passive markers
--                      use (the aura just needs to persist while logged in).
-- ============================================================================

DELETE FROM `spell_dbc` WHERE `ID` = 600350;

INSERT INTO `spell_dbc`
  (`ID`, `Attributes`, `CastingTimeIndex`, `DurationIndex`, `RangeIndex`,
   `EquippedItemClass`,
   `Effect_1`, `EffectAura_1`, `EffectDieSides_1`, `EffectBasePoints_1`,
   `ImplicitTargetA_1`,
   `Name_Lang_enUS`, `Name_Lang_Mask`,
   `Description_Lang_enUS`, `Description_Lang_Mask`)
VALUES
  (600350, 192, 1, 21, 1,
   -1,
   6, 4, 0, 0,
   1,
   'Skies of Azeroth', 16712190,
   'You have learned to fly in Eastern Kingdoms and Kalimdor.', 16712190);
