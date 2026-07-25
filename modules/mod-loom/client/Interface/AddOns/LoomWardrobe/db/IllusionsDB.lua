--[[ LoomWardrobe/db/IllusionsDB.lua — weapon-illusion catalog (collections AD-14)

     ns.Illusions = ordered array of { id, name, icon }:
       id   = SpellItemEnchantment.dbc id (== the visible weapon-enchant id the
              server writes into PLAYER_VISIBLE_ITEM_*_ENCHANTMENT; its ItemVisual
              drives the on-weapon glow). NOT a spell id, NOT a displayId.
       name = display label for the grid + tooltip.
       icon = Interface\Icons texture for the grid cell. The DBC has NO icon
              column (COLLECTIONS_WAVE_DESIGN open question), so each illusion is
              hand-mapped to a thematic stock icon by its glow family
              (fire / frost / holy / unholy / nature / rune / physical).

     v1 marquee set = 37 ids (COLLECTIONS_WAVE_DESIGN §1.3). All 37 already exist
     in the deployed SpellItemEnchantment.dbc, so no DBC packing is needed. The
     ~188 imbue-family ids can be appended later with no schema change.

     This file is pure data; it registers no handlers and sends nothing. The grid
     in Wardrobe.lua (RenderIllusionsMode) paints icon+name from here and applies
     the selected id via C_Illusion.SetIllusion (CS 2003).
]]

local addonName, ns = ...

ns.Illusions = {
    { id = 803,  name = "Fiery Weapon",                   icon = "Interface\\Icons\\Spell_Fire_FlameBlades" },
    { id = 1894, name = "Icy Weapon",                     icon = "Interface\\Icons\\Spell_Frost_FrostBrand" },
    { id = 1898, name = "Lifestealing",                   icon = "Interface\\Icons\\Spell_Shadow_LifeDrain02" },
    { id = 1899, name = "Unholy Weapon",                  icon = "Interface\\Icons\\Spell_Shadow_UnholyStrength" },
    { id = 1900, name = "Crusader",                       icon = "Interface\\Icons\\Spell_Holy_HolySmite" },
    { id = 2673, name = "Mongoose",                       icon = "Interface\\Icons\\Ability_Hunter_SwiftStrike" },
    { id = 2674, name = "Spellsurge",                     icon = "Interface\\Icons\\Spell_Arcane_Arcane01" },
    { id = 2675, name = "Battlemaster",                   icon = "Interface\\Icons\\Spell_Holy_BlessingOfStrength" },
    { id = 3225, name = "Executioner",                    icon = "Interface\\Icons\\Ability_CriticalStrike" },
    { id = 3239, name = "Icebreaker Weapon",              icon = "Interface\\Icons\\Spell_Frost_FrostArmor02" },
    { id = 3241, name = "Lifeward",                       icon = "Interface\\Icons\\Spell_Holy_SealOfProtection" },
    { id = 3251, name = "Giantslaying",                   icon = "Interface\\Icons\\INV_Sword_28" },
    { id = 3273, name = "Deathfrost",                     icon = "Interface\\Icons\\Spell_Frost_FrostNova" },
    { id = 912,  name = "Demonslaying",                   icon = "Interface\\Icons\\Spell_Shadow_SummonFelHunter" },
    { id = 249,  name = "Beastslaying",                   icon = "Interface\\Icons\\Ability_Hunter_Pet_Bear" },
    { id = 853,  name = "Elemental Slayer",               icon = "Interface\\Icons\\Spell_Nature_ElementalShields" },
    { id = 3247, name = "Righteous Weapon",               icon = "Interface\\Icons\\Spell_Holy_GreaterHeal" },
    { id = 3322, name = "Frozen Rune Weapon",             icon = "Interface\\Icons\\Spell_Frost_FrozenCore" },
    { id = 3364, name = "Empower Rune Weapon",            icon = "Interface\\Icons\\Spell_DeathKnight_Empower_Rune_Blade" },
    { id = 3365, name = "Rune of Swordshattering",        icon = "Interface\\Icons\\INV_Sword_48" },
    { id = 3366, name = "Rune of Lichbane",               icon = "Interface\\Icons\\Spell_Frost_ArcticWinds" },
    { id = 3367, name = "Rune of Spellshattering",        icon = "Interface\\Icons\\Spell_Arcane_PrismaticCloak" },
    { id = 3368, name = "Rune of the Fallen Crusader",    icon = "Interface\\Icons\\Spell_Holy_RetributionAura" },
    { id = 3369, name = "Rune of Cinderglacier",          icon = "Interface\\Icons\\Spell_Frost_FrostShock" },
    { id = 3594, name = "Rune of Swordbreaking",          icon = "Interface\\Icons\\INV_Sword_27" },
    { id = 3595, name = "Rune of Spellbreaking",          icon = "Interface\\Icons\\Spell_Arcane_Arcane02" },
    { id = 3789, name = "Berserking",                     icon = "Interface\\Icons\\Spell_Nature_AncestralGuardian" },
    { id = 3790, name = "Black Magic",                    icon = "Interface\\Icons\\Spell_Shadow_ShadowWordPain" },
    { id = 3847, name = "Rune of the Stoneskin Gargoyle", icon = "Interface\\Icons\\INV_Misc_StoneGargoyle_01" },
    { id = 3869, name = "Blade Ward",                     icon = "Interface\\Icons\\INV_Sword_69" },
    { id = 3870, name = "Blood Draining",                 icon = "Interface\\Icons\\Spell_Shadow_LifeDrain" },
    { id = 3883, name = "Rune of the Nerubian Carapace",  icon = "Interface\\Icons\\INV_Misc_AhnQirajTrinket_01" },
    { id = 3341, name = "Rune of Razorice",              icon = "Interface\\Icons\\Spell_Frost_FrostBlast" },
    { id = 3342, name = "Rune of Razorice II",           icon = "Interface\\Icons\\Spell_Frost_FrostBlast" },
    { id = 3343, name = "Rune of Razorice III",          icon = "Interface\\Icons\\Spell_Frost_FrostBlast" },
    { id = 3344, name = "Rune of Razorice IV",           icon = "Interface\\Icons\\Spell_Frost_FrostBlast" },
    { id = 3370, name = "Rune of Razorice V",            icon = "Interface\\Icons\\Spell_Frost_FrostBlast" },
}

-- ── cross-addon surface (2026-07-05) ────────────────────────────────────────
-- The nuclear-rebuilt Wardrobe (Ascension_AppearanceUI/CQWardrobe.lua) is a SEPARATE
-- addon and can't see this addon-private `ns.Illusions`. Expose the catalog globally so
-- its Illusions tab can paint the same grid the retired LoomWardrobe RenderIllusionsMode did.
LoomWardrobeIllusionsAPI = {
    GetAll = function() return ns.Illusions end,
}
