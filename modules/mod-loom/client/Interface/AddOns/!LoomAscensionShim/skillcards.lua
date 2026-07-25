--[[ !LoomAscensionShim/skillcards.lua

     Client reconstruction of Ascension's skill-card APIs (C_SkillCard /
     C_SkillCardCollection) as a thin layer over the advancement catalog
     (LoomAdv) + server-held ownership (LoomSkillCards.cpp). A card id == an
     advancement entry id; opening sealed booster packs (bought with gold)
     grants random unowned cards.
]]

local SCC = C_SkillCardCollection
local SC  = C_SkillCard
local CS, SS = LoomNet.CS, LoomNet.SS

local owned    = {}      -- [cardId] = true
local packCost = 50000   -- copper per pack (server-authoritative; updated below)

LoomNet.on(SS.SEND_CARDS_OWNED, function(body)
    local cost, list = body:match("^(%d+)|(.*)$")
    packCost = tonumber(cost) or packCost
    owned = {}
    for id in string.gmatch(list or "", "(%d+)") do owned[tonumber(id)] = true end
end)

LoomNet.on(SS.SEND_BOOSTER_RESULT, function(_body)
    -- "<0|1>|<cardId>;..." — newly granted cards; ownership refreshes via
    -- SEND_CARDS_OWNED which the server pushes right after. (Reveal UI could
    -- read the granted list here later.)
end)

local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function() LoomNet.send(CS.REQUEST_CARDS_OWNED, "") end)

-- ── C_SkillCard (card -> spell/quality via the advancement catalog) ──────────
SC.GetCardSpellID = function(cardID, rank)
    local e = LoomAdv and LoomAdv.GetEntry(cardID)
    if e and e.Spells then return e.Spells[rank or 1] end
    return nil
end
SC.GetSkillCardQuality = function(cardID)
    local e = LoomAdv and LoomAdv.GetEntry(cardID)
    return e and e.Quality or 0
end
SC.GetCardID = function(_itemID) return nil end  -- no item->card map seeded yet
SC.IsCardAtIndexBlocked = function() return false end

-- ── C_SkillCardCollection (ownership + booster purchase) ─────────────────────
SCC.IsCollected = function(cardID) return owned[cardID] == true end

SCC.GetSealedCardBoosterPackCost = function(amount) return packCost * (amount or 1) end
SCC.GetSealedCardCost            = function() return packCost end

SCC.CanPurchaseSealedCardBoosterPack = function(amount)
    return GetMoney() >= packCost * (amount or 1)
end
SCC.CanPurchaseSealedCard = function() return GetMoney() >= packCost end

SCC.PurchaseSealedCardBoosterPack = function(amount)
    LoomNet.send(CS.REQUEST_BUY_BOOSTER, tostring(amount or 1))
end
SCC.PurchaseSealedCard = function() LoomNet.send(CS.REQUEST_BUY_BOOSTER, "1") end

SCC.GetMaxNumPurchasableSealedCardBoosterPacks = function()
    if packCost <= 0 then return 99 end
    return math.floor(GetMoney() / packCost)
end
