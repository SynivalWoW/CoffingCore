-- ============================================================================
-- mod-loom — resource & currency ITEMS  (world DB: item_template)
-- ============================================================================
-- WHY: the bundled Ascension UIs read every resource/currency count via the
-- stock client API GetItemCount(itemID) / CurrencyBar:AddCurrency(itemID) —
-- i.e. they expect these to be REAL bag items, not virtual counters. Without
-- these item_template rows the bars read 0 and tooltips show "Unknown item".
--
-- The IDs are fixed by the client UIs (do not renumber):
--   1278048  Ability Essence            (advancement spend currency, AE)
--   1278049  Talent Essence             (advancement spend currency, TE)
--   97884    Untarnished Mystic Scroll  (mystic enchant reveal token)
--   97885    Mystic Enchant Booster     (mystic enchant pack)         [verify name]
--   97886    Skill Card Booster         (skill-card sealed pack)      [verify name]
--   1297307  Ser Coffington's Coins     (Realm currency; soulbound)
--   1297308  Soul-Shards                (Tower of Souls currency; soulbound)
--   98462    Souls of CoffingQuest      (premier progression currency; soulbound)
--
-- ICONS: displayid is pulled by sub-query from guaranteed-stock 3.3.5 items so
-- the icons are valid with ZERO client patching today. To use CUSTOM icons from
-- the imported art pack, add ItemDisplayInfo.dbc rows pointing at the chosen
-- Interface\Icons\*.blp and repoint displayid (see client/PATCH_BUILD.md).
--
-- SERVER GRANT/CONSUME (the remaining C++ step — uncompiled, do on build pass):
--   These systems currently track virtual counters; switch them to grant/consume
--   the items above so GetItemCount reflects reality. Minimal edits:
--     • LoomAdvancement.cpp  — on level grant: player->AddItem(1278048, AEPerLevel),
--         AddItem(1278049, TEPerLevel). On Learn: DestroyItemCount(1278048, aeCost)
--         / (1278049, teCost) instead of (or in addition to) the *_earned columns.
--     • LoomEnchants.cpp     — grant 97884 on reveal; consume on extract.
--     • LoomSkillCards.cpp   — booster purchase grants 97886 (or 97885).
--     • LoomManastorm.cpp    — reward: player->AddItem(1297307, coins) /
--         AddItem(1297308, bolts) alongside the character_manastorm_currency ledger.
--   Keep the DB tables as an authoritative ledger if you like; the UI only needs
--   the item counts to match.
-- ============================================================================

DELETE FROM `item_template` WHERE `entry` IN
  (1278048, 1278049, 97884, 97885, 97886, 97887, 97888, 1297307, 1297308, 700000, 90004, 98462);

-- entry, class, subclass, name, displayid(sub-query), Quality, Flags,
-- BuyCount, stackable, MaxCount, bonding, SellPrice, BuyPrice, description
INSERT INTO `item_template`
  (`entry`, `class`, `subclass`, `name`, `displayid`, `Quality`, `Flags`,
   `BuyCount`, `stackable`, `MaxCount`, `bonding`, `Material`, `SellPrice`,
   `BuyPrice`, `description`)
VALUES
  (1278048, 7, 0, 'Ability Essence',
     (SELECT displayid FROM (SELECT displayid FROM item_template WHERE entry=34055) x),
     3, 0, 1, 2000000000, 0, 1, 1, 0, 0, 'Spent to learn abilities on the Loom.'),
  (1278049, 7, 0, 'Talent Essence',
     (SELECT displayid FROM (SELECT displayid FROM item_template WHERE entry=34056) x),
     3, 0, 1, 2000000000, 0, 1, 1, 0, 0, 'Spent to learn talents on the Loom.'),
  (97884, 7, 0, 'Untarnished Mystic Scroll',
     (SELECT displayid FROM (SELECT displayid FROM item_template WHERE entry=34057) x),
     4, 0, 1, 2000000000, 0, 1, 1, 0, 0, 'Reveals a Mystic Enchant.'),
  (97885, 7, 0, 'Mystic Enchant Booster',
     (SELECT displayid FROM (SELECT displayid FROM item_template WHERE entry=34052) x),
     4, 0, 1, 2000000000, 0, 1, 1, 0, 0, 'A sealed pack of Mystic Enchants.'),
  (97886, 7, 0, 'Skill Card Booster',
     (SELECT displayid FROM (SELECT displayid FROM item_template WHERE entry=34054) x),
     3, 0, 1, 2000000000, 0, 1, 1, 0, 0, 'A sealed pack of Skill Cards.'),
  -- Mystic Enchant v2 deterministic-crafting currencies (LoomEnchants.cpp Phase 3). These reuse
  -- the two orphaned v1 gamble item ids (the v1 consumers were deleted in Phase 2): 97887 is now
  -- the Mystic Catalyst (tier-up), 97888 the Mystic Essence (target-craft). Awarded from Manastorm
  -- Realm clears + `.mystic grant`. Existing stock relabels in place (same entry/icon). Counted
  -- client-side via GetItemCount (same item-currency pattern as the Realm Coins/Soul-Shards below).
  (97887, 7, 0, 'Mystic Catalyst',
     (SELECT displayid FROM (SELECT displayid FROM item_template WHERE entry=34053) x),
     4, 0, 1, 2000000000, 0, 1, 1, 0, 0, 'A crystallized Mystic surge - spent to raise a known enchant''s tier.'),
  (97888, 7, 0, 'Mystic Essence',
     (SELECT displayid FROM (SELECT displayid FROM item_template WHERE entry=40752) x),
     4, 0, 1, 2000000000, 0, 1, 1, 0, 0, 'Distilled enchant-essence - spent to target-craft a specific Mystic Enchant.'),
  (1297307, 7, 0, 'Ser Coffington''s Coins',
     (SELECT displayid FROM (SELECT displayid FROM item_template WHERE entry=49426) x),
     1, 0, 1, 2000000000, 0, 1, 1, 0, 0, 'Ser Coffington''s Realm currency.'),
  (1297308, 7, 0, 'Soul-Shards',
     (SELECT displayid FROM (SELECT displayid FROM item_template WHERE entry=36913) x),
     1, 0, 1, 2000000000, 0, 1, 1, 0, 0, 'Tower of Souls currency.'),
  -- Souls of CoffingQuest: premier progression currency. ID = Ascension's Mystic
  -- Rune (98462) per the rune-of-ascension mapping; soulbound; soul-shard icon.
  (98462, 7, 0, 'Souls of CoffingQuest',
     (SELECT displayid FROM (SELECT displayid FROM item_template WHERE entry=6265) x),
     5, 0, 1, 2000000000, 0, 1, 1, 0, 0, 'Soul-essence gathered across the realm - the coin of ascension in CoffingQuest.'),
  -- Token of Prestige: granted by LoomPrestige.cpp on each `.loom prestige`.
  -- ID fixed by the bundled AscensionUI PrestigeMode.lua (CURRENCY = 90004).
  (90004, 7, 0, 'Token of Prestige',
     (SELECT displayid FROM (SELECT displayid FROM item_template WHERE entry=47241) x),
     4, 0, 1, 2000000000, 0, 1, 1, 0, 0, 'Earned by prestiging. Spend on prestige rewards.'),
  -- Mythic Keystone: unique, soulbound; its dungeon+level live server-side in
  -- character_loom_mplus_keystone (LoomMythicPlus.cpp). Default Loom.Mplus.KeystoneItem.
  (700000, 12, 0, 'Mythic Keystone',
     (SELECT displayid FROM (SELECT displayid FROM item_template WHERE entry=45724) x),
     4, 0, 1, 1, 1, 1, 1, 0, 0, 'A pulsing keystone. Socket it at the font inside a dungeon to begin a Mythic+ run.');

-- ----------------------------------------------------------------------------
-- IG-6: Ability/Talent Essence become TRUE CURRENCIES (character-sheet Currency
-- tab) instead of bag items, freeing the bag slot.
--
-- In 3.3.5a a "currency" is just an item whose BagFamily carries the
-- BAG_FAMILY_MASK_CURRENCY_TOKENS bit (0x2000 = 8192). The core's
-- ItemTemplate::IsCurrencyToken() tests exactly that bit; when set, the client
-- and PlayerStorage route the item to the hidden currency-token slots (118-150)
-- and the character sheet's Currency tab instead of the bags. A matching
-- CurrencyTypes.dbc row (ItemId = the item entry) makes the tab list it and lets
-- Player::AddKnownCurrency() reveal it at 0. CurrencyTypes 901/902 (category 90,
-- ItemId 1278048/1278049) are already packed into the client MPQ and the server
-- DataDir/dbc. This is the WotLK-correct mechanism; the core has no
-- Cataclysm-style ModifyCurrency(currencyId, amount) API.
--
-- NOTE: the items stay class 7 (Trade Goods); only BagFamily flips them to the
-- currency tab. Grant/spend still use AddItem/DestroyItemCount/GetItemCount on
-- these ids (LoomAdvancement.cpp) — those calls now land in the currency slots.
UPDATE `item_template` SET `BagFamily` = 8192 WHERE `entry` IN (1278048, 1278049);
