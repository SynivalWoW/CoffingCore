--[[ !LoomAscensionShim/extras.lua
     Gap-fillers for namespaces the Draft / Inspect / misc UIs read but that the
     core system shims don't fully cover. Every method is GUARDED (`= X or fn`)
     so it never overrides a real implementation from collections/skillcards/
     enchants.lua — it only fills holes. Answers from the advancement cache or
     safe defaults. Loaded after the system shims.
]]
local CA = C_CharacterAdvancement
local function entries() return (LoomAdv and LoomAdv.Entries()) or {} end

-- ── C_SkillCard (cards == advancement entries) ───────────────────────────────
local SC = C_SkillCard
local function cardList()
    local t = {}
    for id in pairs(entries()) do t[#t+1] = id end
    table.sort(t); return t
end
SC.GetMaxCardCount      = SC.GetMaxCardCount      or function() return #cardList() end
SC.GetCardAtIndex       = SC.GetCardAtIndex       or function(i) return cardList()[i] end
SC.GetCardID            = SC.GetCardID            or function(i) return cardList()[i] end
SC.GetCardSpellID       = SC.GetCardSpellID       or function(id) local e = entries()[id]; return e and e.Spells and e.Spells[1] or 0 end
SC.GetSkillCardQuality  = SC.GetSkillCardQuality  or function(id) local e = entries()[id]; return e and e.Quality or 0 end
SC.IsCardAtIndexBlocked = SC.IsCardAtIndexBlocked or function() return false end

-- ── C_VanityCollection (cosmetic store ownership) ────────────────────────────
local VC = C_VanityCollection
VC.IsCollectionItemOwned  = VC.IsCollectionItemOwned  or function(_id) return false end
VC.GetDPPrice             = VC.GetDPPrice             or function(_id) return 0 end
VC.IsPurchaseInProgress   = VC.IsPurchaseInProgress   or function() return false end
VC.PurchaseCollectionItem = VC.PurchaseCollectionItem or function() end
VC.PurchaseWebShopItem     = VC.PurchaseWebShopItem    or function() end

-- ── C_MysticEnchant (fill methods the enchant shim didn't cover) ─────────────
local ME = C_MysticEnchant
ME.GetEnchantInfoBySpell   = ME.GetEnchantInfoBySpell   or function(spell) return { spellID = spell, name = "", description = "", quality = 0, icon = "Interface\\Icons\\INV_Misc_QuestionMark" } end
ME.GetEnchantInfoByItem    = ME.GetEnchantInfoByItem    or function() return nil end
ME.CanEquipSlot            = ME.CanEquipSlot            or function() return true end
ME.GetMysticScrollCost     = ME.GetMysticScrollCost     or function() return 0 end
ME.GetMysticScrolls        = ME.GetMysticScrolls        or function() return 0 end
ME.GetProgress             = ME.GetProgress             or function() return 0, 0 end
ME.QueryEnchants           = ME.QueryEnchants           or function() end
ME.CanPurchaseMysticExtract= ME.CanPurchaseMysticExtract or function() return true end
ME.PurchaseMysticExtract   = ME.PurchaseMysticExtract   or function() end

-- ── C_CustomStore (Challenges store tab) ─────────────────────────────────────
local CST = C_CustomStore
CST.GetCustomStoreTypeInfo = CST.GetCustomStoreTypeInfo or function() return { name = "Store", enabled = false } end

-- ── C_AccountInfo / C_ClassInfo small gaps used by BuildCreator/CoATalents ───
local AI = C_AccountInfo
AI.GetGMLevel = AI.GetGMLevel or function() return 0 end
local CI = C_ClassInfo
CI.GetAllSpecs    = CI.GetAllSpecs    or function() return {} end
CI.GetSpecInfoByID = CI.GetSpecInfoByID or function(id) return { ID = id, Name = "Spec", Icon = "Interface\\Icons\\INV_Misc_QuestionMark" } end
