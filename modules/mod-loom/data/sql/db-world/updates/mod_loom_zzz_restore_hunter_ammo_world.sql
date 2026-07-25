-- CoffingQuest: restore original WotLK ammunition behavior for Hunter shots.
--
-- The Loom movement override made Auto Shot and its related Shoot variants
-- ammunition-free and granted spell 46699 ("Requires No Ammo") to every
-- Hunter. AzerothCore correctly refuses to equip ammunition while that aura
-- is known. Removing only these overrides restores the stock client/DBC
-- definitions; item-granted 46699 effects (for example Thori'dal) remain
-- unaffected.

-- Fall back to the stock Spell.dbc definitions, including USES_RANGED_SLOT.
DELETE FROM `spell_dbc` WHERE `Id` IN (75, 74414, 74417, 74762);

-- Do not grant the no-ammo passive to newly created Hunters.
DELETE FROM `playercreateinfo_spell_custom` WHERE `Spell` = 46699;
