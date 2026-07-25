-- ============================================================================
-- mod-loom — Companion CATALOG: curated Emporium-pet -> combat-Guardian tie-in
-- ----------------------------------------------------------------------------
-- This is the data-driven catalog read by LoomCompanions.cpp. It REPLACES the
-- old hardcoded `g_catalog` C++ array: each row is a companion the player can
-- SELECT + SUMMON as a lightweight friendly combat GUARDIAN (follow + assist).
--
-- CURATED, FEATURE-FLAG MODEL (NOT a mass-convert of every vanity pet):
--   * `companion_id`            = the stable wire/DB key. It is what the client
--                                 sends in REQUEST_COMPANION_SELECT (2921) and
--                                 what character_loom_companion.companion_id
--                                 persists. NEVER renumber an existing id.
--   * `emporium_item_entry`     = the GATE.
--                                   0  -> ALWAYS AVAILABLE (no ownership needed;
--                                         this is how the original 5 starter
--                                         guardians behave — see ids 1-5).
--                                   >0 -> the Emporium companion ITEM entry
--                                         (mod_loom_emporium_catalog cat 7
--                                         `cosmetic_id`) the ACCOUNT must OWN in
--                                         account_loom_companions before this
--                                         guardian is offered / summonable.
--   * `guardian_creature_entry` = the creature_template summoned as the guardian
--                                 model. Must exist in creature_template.
--   * `name`                    = display label sent to the client.
--   * `enabled`                 = 0 hides the row entirely (kill switch).
--
-- EXTENDING (no code change): to make another owned Emporium companion become a
-- summonable combat guardian, INSERT one row here with a fresh companion_id, the
-- Emporium item entry in emporium_item_entry, and a guardian_creature_entry that
-- exists in creature_template. Reload the world (or restart) — the server reads
-- this table at startup (LoomCompanionsWorldScript::OnBeforeConfigLoad).
--
-- HOW A PLAYER UNLOCKS + SUMMONS A CURATED GUARDIAN:
--   1. Buy the matching companion in Ser Coffington's Emporium (category 7) —
--      that AddItem-delivers the pet item AND ledgers it into
--      account_loom_companions (account-wide). (Looting/crafting/quest-reward of
--      the same item also ledgers it via LoomVanity's earn-from-loot hooks.)
--   2. Open the Companions panel: REQUEST_COMPANION_STATE (2920) now lists this
--      guardian because the account owns the gating item.
--   3. REQUEST_COMPANION_SELECT (2921) the id, then REQUEST_COMPANION_SUMMON
--      (2922) — the guardian spawns, follows, and assists in combat.
--
-- Idempotent: DELETE + INSERT, safe to re-apply. MySQL 8.4, NO USE, unqualified
-- table names (portable acore_*/acoreptr_*/Acpb_*). Reserved words backticked.
-- ============================================================================

CREATE TABLE IF NOT EXISTS `mod_loom_companion_catalog` (
  `companion_id`            INT UNSIGNED NOT NULL,              -- wire/DB key (REQUEST_COMPANION_SELECT, character_loom_companion.companion_id)
  `emporium_item_entry`     INT UNSIGNED NOT NULL DEFAULT 0,    -- 0 = always available; else the Emporium cat-7 cosmetic_id the account must OWN
  `guardian_creature_entry` INT UNSIGNED NOT NULL,              -- creature_template summoned as the guardian
  `name`                    VARCHAR(64)  NOT NULL DEFAULT 'Companion',
  `enabled`                 TINYINT UNSIGNED NOT NULL DEFAULT 1,
  `sort_order`              INT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (`companion_id`),
  KEY `idx_gate` (`emporium_item_entry`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

DELETE FROM `mod_loom_companion_catalog`;
INSERT INTO `mod_loom_companion_catalog`
  (`companion_id`,`emporium_item_entry`,`guardian_creature_entry`,`name`,`enabled`,`sort_order`) VALUES
-- ── ALWAYS-AVAILABLE STARTERS (emporium_item_entry = 0) ──────────────────────
-- companion_id 1-5 are stable wire/DB keys (never renumber: existing
-- character_loom_companion.companion_id selections must stay valid). Their
-- guardian_creature_entry was re-pointed away from the original silly/boss
-- placeholders (299 Diseased Young Wolf, 2950 Palemane Skinner [humanoid NPC],
-- 16179 Hyakiss the Lurker [rare-elite raid spider], 26125 Risen Ghoul, 29445
-- Thorim [raid boss]) to clean, small, friendly companion-pet-model creatures.
-- All five new entries are stock WotLK vanity-pet creatures (type=12, level 1,
-- rank 0, flags_extra=0, no ScriptName/AIName) verified present in
-- creature_template with a valid creature_template_model displayid.
( 1, 0, 33529, 'Loyal Wolf Pup',    1, 10),   -- Curious Wolvar Pup (33529, disp 25384) — pup-style critter
( 2, 0, 33194, 'Faithful Cub',      1, 20),   -- Dun Morogh Cub      (33194, disp 28489) — bear cub
( 3, 0, 34364, 'Companion Cat',     1, 30),   -- Calico Cat          (34364, disp 11709) — house cat
( 4, 0, 27196, 'Azure Whelp Guard', 1, 40),   -- Tiny Blue Dragon    (27196, disp 24620) — small dragon whelp
( 5, 0, 24968, 'Arcane Sentinel',   1, 50),   -- Clockwork Rocket Bot(24968, disp 22776) — mechanical critter/construct
-- ── CURATED OWNERSHIP-GATED GUARDIANS ────────────────────────────────────────
-- Each requires the account to OWN the matching Emporium companion (cat 7) item.
-- emporium_item_entry = the Emporium cosmetic_id (the pet item entry); the
-- guardian_creature_entry is a thematically-matching stock creature used as the
-- combat model (re-point to a bespoke creature_template when art is ready). All
-- guardian entries below are stock WotLK creatures present in creature_template.
-- guardian_creature_entry values below are VERIFIED present in creature_template
-- and chosen so the summoned model matches the owned vanity pet's theme.
( 6,  49343, 36511, 'Spectral Tiger',     1, 110),  -- owns Spectral Tiger Cub (49343)            -> Spectral Tiger Cub model (36511)
( 7,  34535, 7547,  'Azure Whelp',        1, 120),  -- owns Azure Whelpling (34535)               -> Azure Whelpling (7547)
( 8,  49362, 36607, 'Onyxian Whelp',      1, 130),  -- owns Onyxian Whelpling (49362)             -> Onyxian Whelpling (36607)
( 9,  49646, 36871, 'Core Hound',         1, 140),  -- owns Core Hound Pup (49646)                -> Core Hound Pup (36871)
(10,  44819, 29596, 'Blizzard Bear',      1, 150),  -- owns Baby Blizzard Bear (44819)            -> White Polar Bear (29596)
(11, 113672, 32517, 'Lunar Tracker',      1, 160),  -- owns Beastmaster's: Lunar Tracker (113672) -> Loque'nahak spirit beast (32517)
(12,  54810, 40624, 'Celestial Dragon',   1, 170),  -- owns Celestial Dragon (54810)              -> Celestial Dragon (40624)
(13,  35504, 26119, 'Phoenix Hatchling',  1, 180);  -- owns Phoenix Hatchling (35504)             -> Phoenix Hatchling (26119)
