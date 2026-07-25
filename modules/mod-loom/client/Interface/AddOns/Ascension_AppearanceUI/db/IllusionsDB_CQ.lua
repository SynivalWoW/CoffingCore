--[[ Ascension_AppearanceUI/db/IllusionsDB_CQ.lua — weapon-illusion catalog for the
     nuclear-rebuilt Wardrobe's Illusions tab (2026-07-05).

     Moved HERE (the loading addon) from LoomWardrobe/db/IllusionsDB.lua, which was
     observed NOT loading in-game — so LoomWardrobeIllusionsAPI was never defined and the
     Illusions tab showed 0/0.

     id   = SpellItemEnchantment.dbc id (the visible weapon-enchant id the server writes into
            PLAYER_VISIBLE_ITEM_*_ENCHANTMENT; its ItemVisual drives the on-weapon glow).
            All 37 exist in the deployed SpellItemEnchantment.dbc — no DBC packing needed.
     The actual apply is the EXISTING C_Illusion.SetIllusion (!LoomShim/illusions.lua,
     CS REQUEST_SET_ILLUSION). Every illusion is treated as available-to-apply (no purchase
     model): pick a weapon slot in the tab, click an illusion, it applies to that slot.
]]

local addonName, ns = ...

local ILLUSIONS = {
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
    { id = 3341, name = "Rune of Razorice",               icon = "Interface\\Icons\\Spell_Frost_FrostBlast" },
    { id = 3342, name = "Rune of Razorice II",            icon = "Interface\\Icons\\Spell_Frost_FrostBlast" },
    { id = 3343, name = "Rune of Razorice III",           icon = "Interface\\Icons\\Spell_Frost_FrostBlast" },
    { id = 3344, name = "Rune of Razorice IV",            icon = "Interface\\Icons\\Spell_Frost_FrostBlast" },
    { id = 3370, name = "Rune of Razorice V",             icon = "Interface\\Icons\\Spell_Frost_FrostBlast" },
}

LoomWardrobeIllusionsAPI = LoomWardrobeIllusionsAPI or {}
LoomWardrobeIllusionsAPI.GetAll = function() return ILLUSIONS end

-- All illusions are available to apply (no purchase model on CoffingQuest). The real apply is
-- the EXISTING C_Illusion.SetIllusion (!LoomShim). These C_Appearance shims just make the
-- wardrobe's Illusions tab treat every illusion as owned/applyable and skip the vendor path.
C_Appearance = C_Appearance or {}
if not C_Appearance.IsIllusionOwned then C_Appearance.IsIllusionOwned = function() return true end end
if not C_Appearance.GetIllusionCost then C_Appearance.GetIllusionCost = function() return 0 end end
if not C_Appearance.BuyIllusion   then C_Appearance.BuyIllusion   = function() return false end end
if not C_Appearance.OnIllusionsCollectedUpdate then
    C_Appearance.OnIllusionsCollectedUpdate = function() end  -- nothing to re-fetch; all owned
end
