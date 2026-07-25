-- ============================================================================
-- mod-loom — In-game Changelog ("Updates" panel)
-- ----------------------------------------------------------------------------
-- Backing table + seed entries for LoomChangelog.cpp (wire CS 69 / SS 119) and
-- the CoffingQuest_Changelog addon: a Synastria-style "Updates" scroll frame of
-- dated entries with "+ bullet" body lines.
--
-- body is PLAIN TEXT (no markdown/emoji): section header lines ("Perks:") plus
-- "+ " bullet lines; the client renders it verbatim under a gold date header.
-- visible=0 hides an entry without deleting it.
--
-- Seeds distilled from the posted PTR changelogs (out/DISCORD_CHANGELOG*.md):
-- June 14-16, June 16-20 and June 20-24, 2026 — newest served first by the
-- server (ORDER BY release_date DESC, id DESC).
--
-- Idempotent: CREATE IF NOT EXISTS + DELETE+INSERT of the seed ids, safe to
-- re-apply (DB updater re-runs changed base files). MySQL 8.4 / AC MAIN.
-- ============================================================================

CREATE TABLE IF NOT EXISTS `loom_changelog` (
  `id`           INT NOT NULL AUTO_INCREMENT,
  `release_date` DATE NOT NULL,
  `body`         TEXT NOT NULL,
  `visible`      TINYINT NOT NULL DEFAULT 1,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='mod-loom in-game changelog (Updates panel)';

DELETE FROM `loom_changelog` WHERE `id` IN (1, 2, 3);

INSERT INTO `loom_changelog` (`id`, `release_date`, `body`, `visible`) VALUES
(1, '2026-06-16', 'Mystic Enchants:
+ Added a full Mystic Enchant crafting system: every gear slot now has two enchant sockets — a Prefix (offense) and a Suffix (defense/utility) — filled with collected enchants.
+ Mystic Catalysts upgrade a socketed enchant to the next tier, and Mystic Essences re-roll a socket toward a chosen enchant. Crafting is fully deterministic — no gambling.
+ Lock a socket to protect it from re-rolls, or fracture it to free the slot.
+ Fixed custom enchant proc effects that never triggered before — on-crit and on-hit effects now fire correctly.

Wardrobe and Vanity:
+ Added a Vanity collection panel — companions, toys, and mounts tracked account-wide in one place, with earn progress.
+ Added a weapon Illusion vendor — buy enchant illusions for your transmog using Manastorm currency.
+ Save and load named transmog Outfits, stored server-side so they follow you to any character.
+ The Wardrobe now shows your items'' real custom names instead of placeholder text.

Currency:
+ Mystic Catalyst, Mystic Essence, and Souls of CoffingQuest now appear in the in-game Currency tab with live counts.

Guild Levels and Path to Luminant:
+ Guilds now earn experience and level up, unlocking guild-wide perks (production bonuses, expedition success, a daily war-chest stipend, and more).
+ Path to Luminant — once a guild reaches the level cap, it keeps progressing forever through Luminant levels, each one mailing the guild a reward cache.

Guild Strongholds:
+ Added guild strongholds — a unified guild base where your guild spends a shared Ascension currency on upgrades, production, and expeditions. Open it from the Loom Hub.

The Last Vigil:
+ Added The Last Vigil — a guild-named objective-defense survival mode at the gates of the Black Temple. Endless waves besiege your objective from three sides; hold the line as long as you can.
+ A boss every 10th wave that escalates with depth, plus per-wave coin and soul rewards.
+ The Last Vigil replaces the old Tower of Souls. Enter with /vigil enter (the old /tower commands still work).

Loot and Item Tiers:
+ Tiered gear (Heroic, Mythic, Ascended, Luminant and beyond) now shows its bonus stats as clean white "+N Stat" lines inside the item''s stat block.
+ Fixed bonus stats overlapping the Sell Price line on tooltips, and removed the "Loom" prefix on bonus stat lines.', 1),
(2, '2026-06-20', 'The Loom Hub:
+ The Loom Hub now opens as one unified window — navigation moved to category tabs (Progression, Trials, Collections, Account), and every CoffingQuest system opens embedded inside this single window.
+ Added a welcome screen, a built-in Professions page with bulk Disenchant / Prospect / Mill buttons, and a "Loom Hub" button on the Escape menu.
+ The Last Vigil button and title now show your guild''s name (or "Nameless Vigil" if unguilded).

Perks (formerly Worldsoul and Talents):
+ A new Perks panel begins replacing the old Worldsoul/Talents tree — roughly 273 perks across six categories (Offensive, Defensive, Support, Utility, Class, Misc), each ranking 1 to 10 with rank 10 as a capstone.
+ Perks are account-wide and paid for with a new account-wide Perk-XP pool: while the "Siphon 10% XP" toggle is on, 10% of all experience you earn funnels into it.
+ Respec is free and instant — clearing your perks refunds every spent point.
+ The Shattered Reflections card picker has been removed; the effects it powered are kept, so Mystic Enchants keep working.

Death and Resurrection:
+ Dying uses the standard death flow again — Release Spirit, the corpse run, and resurrecting at your body behave like normal WotLK.

Resource Bank:
+ Added an account-wide vault that holds any stackable item, shared by every character — /resourcebank, /vault, or the Loom Hub. Stored items take no bag slots.
+ Deposit All sweeps every eligible stackable from your bags; flexible withdrawals respect your free bag space; a "Recently Looted" section highlights new arrivals.

Auto-Loot and Loot Filter:
+ Added an account-wide Loot Filter — set each item type to Keep, Sell, Destroy, or Bank once, and looted items are sorted for you from then on (/lootfilter).
+ By default junk is auto-sold the instant you loot it and trade goods auto-deposit into your Resource Bank. Safety guards keep no-value items and a "Don''t Destroy" switch protects everything.

Loot Database:
+ Added a Loot Database window — type part of an item''s name and see matching items pulled live from the server, with a "Drops from:" creature list (/lootdb).

Item Tracker:
+ Added an account-wide wishlist of items you''re hunting (/tracker) — when a wishlisted item drops for you, you get a highlighted chat alert and a Raid Warning sound.

Item Attunement:
+ Added Item Attunement — equippable Uncommon-or-better gear attunes just by being worn (full rate) or carried (half rate); attuning is permanent and account-wide.
+ A new panel (/attune) lists your progress with live Equipped/Bag meters, plus "Equip Attunables" and "Vendor Attuned" one-click buttons.', 1),
(3, '2026-06-24', 'Perks:
+ Perks now actually do things — around 270 perks that were previously flavor-only now grant real, working bonuses across every class. Ranks 1-9 scale up and rank 10 is a capstone.
+ Added class hazard perks, mobility and stat perks, PvE-only snare perks, signature procs, Surge cost-reduction perks, resource and cooldown perks, keystone identity perks, big capstones, and form-based perks for Druid hybrid forms and Shaman Ascendance.
+ Many perks are now gated to the spec you''ve actually invested in; this re-checks on respec, dual-spec swap, or learning a talent.
+ Respec remains free and instant and refunds all your spent perk points.

Mythic Mode:
+ Added a new Mythic dungeon mode — a movable minimap button lets you arm a Mythic run; once armed, your next dungeon becomes Mythic.
+ Mythic affixes are live: Sanguine (lingering ground pools), Raging (low-health enemies enrage), and Necrotic (stacking healing-reduction).
+ No more dungeon lockouts — leaving an instance unbinds and resets it when it''s empty.

Item Attunement:
+ Attunement now rewards power — full attunement grants a stat dividend that scales with the item''s forged tier, and that bonus sticks even after you vendor the item.
+ Attunement now builds from completing quests and killing things instead of a passive timer; completing a quest attunes every reward from it.
+ Fixed attunement bonuses applying to gear your class can''t use.

Forged Tiers:
+ The eight forged tiers now have their own gradient colors (Titanforged up through Sylestrial), shown on loot and in the Affixes panel.
+ Fixed the heirloom / scaling-gear stat bug — level-scaled gear now reads the correct stats, so affixes and attunement bonuses land on the right stats.

Wardrobe:
+ The Wardrobe now loads — a proper standalone appearance window via /wardrobe, /xmog, or /collections. Thousands of additional appearances added.

Companions and NPC Creator:
+ Create Your Own Companion — make a personal, owner-locked companion pet that follows you around.
+ The full NPC Creator is now open to all players — design and spawn custom NPCs with in-game commands and a Hub panel. Fixed its dead controls inside the Hub.

Old-World Flying:
+ You can now fly in the Eastern Kingdoms and Kalimdor — use the flying Certificate to unlock open-world flight across the old continents.

The Loom Hub:
+ Full visual redesign into a book/journal-style interface, with one consistent panel layout (controls left, description and 3D preview right) and new minimap buttons.
+ Fixed embedded panels swallowing clicks, and descriptions now wrap fully instead of truncating.

Stronghold:
+ The Stronghold panel now opens as its own movable window, with a minimap button.
+ Added the Echo Surge guild perk — level 23+ guild members gain an extra +5% Perk-XP boost.

Ascendance:
+ The Ascendance tree was reskinned into an organic, branching "Aspects of Ascendance" tree with rank pips.

Quality of Life and Stability:
+ Cleaned up several startup and configuration issues, consolidated Hardcore difficulty settings, and re-laid-out a variety of UI panels to the consistent Hub format.', 1);
