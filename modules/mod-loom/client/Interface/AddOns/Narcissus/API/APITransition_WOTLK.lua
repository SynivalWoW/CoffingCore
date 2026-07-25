--[[ API/APITransition_WOTLK.lua  —  CoffingQuest retroport (Narcissus -> WotLK 3.3.5a)

  The WotLK leg of Narcissus's own version-transition seam (mirrors
  APITransition_DF / _TWW / _MID). Registered LAST in API.xml so, on a 3.3.5
  client, its definitions win over the retail legs; on retail it bails on the
  first line so the retail transitions stay authoritative.

  Two jobs:
    1) Re-point TransitionAPI.* (Narcissus's model / camera / lighting / UI seam)
       at WotLK-native methods. The retail legs use ModelScene + CreateColor +
       C_* tables 3.3.5 lacks.
    2) Attach real WotLK implementations to the paperdoll C_* the kept modules
       read (C_Item / C_Container + GetAverageItemLevel), per the retroport plan
       §2.1. !LoomShim already vivified these as nil-stubs; we override only the
       specific members the paperdoll needs with real data.

  PHASE-1 SEAM — extend against whatever the in-client /reload + pane-open
  surfaces. Camera-space helpers that need the Phase-3 ModelScene shim degrade to
  the closest WotLK op or a documented no-op (no silent fakes).
]]

local _, addon = ...
local TransitionAPI = addon.TransitionAPI

-- Gate: WotLK only. 3.3.5 tocversion = 30300; retail (Cata+) is 40000+. If the
-- 4th return is absent/non-numeric we treat it as WotLK and proceed.
if (tonumber(select(4, GetBuildInfo())) or 0) >= 40000 then return end

local type, select, ipairs = type, select, ipairs
local GetItemInfo = GetItemInfo
local GetInventoryItemLink = GetInventoryItemLink
local GetContainerItemLink = GetContainerItemLink

-- ── 1. TransitionAPI: model / camera / lighting / UI (WotLK-native) ───────────

-- WotLK Texture:SetGradient takes raw r,g,b (retail wraps them in CreateColor).
function TransitionAPI.SetGradient(texture, orientation, minR, minG, minB, maxR, maxG, maxB)
    if texture and texture.SetGradient then
        texture:SetGradient(orientation or "HORIZONTAL", minR, minG, minB, maxR, maxG, maxB)
    end
end

-- WotLK Model:SetLight uses the flat 13-arg signature (retail wraps it in a table).
function TransitionAPI.SetModelLight(model, enabled, omni, dirX, dirY, dirZ, ambIntensity, ambR, ambG, ambB, dirIntensity, dirR, dirG, dirB)
    if type(omni) == "table" then
        local L = omni
        local px, py, pz = 0, 0, 0
        if L.point and L.point.GetXYZ then px, py, pz = L.point:GetXYZ() end
        local aR, aG, aB = 1, 1, 1
        if L.ambientColor and L.ambientColor.GetRGB then aR, aG, aB = L.ambientColor:GetRGB() end
        local dR, dG, dB = 1, 1, 1
        if L.diffuseColor and L.diffuseColor.GetRGB then dR, dG, dB = L.diffuseColor:GetRGB() end
        model:SetLight(enabled, L.omnidirectional, px, py, pz, L.ambientIntensity or 0, aR, aG, aB, L.diffuseIntensity or 0, dR, dG, dB)
    else
        model:SetLight(enabled, omni, dirX or 0, dirY or 0, dirZ or 0, ambIntensity or 0, ambR or 1, ambG or 1, ambB or 1, dirIntensity or 0, dirR or 1, dirG or 1, dirB or 1)
    end
end

function TransitionAPI.GetModelLight(model)
    return model:GetLight()   -- WotLK returns the flat tuple directly
end

function TransitionAPI.SetModelLightFromModel(toModel, fromModel)
    if toModel.SetLight and fromModel.GetLight then
        toModel:SetLight(fromModel:GetLight())
    end
end

function TransitionAPI.SetModelByUnit(model, unit)
    model:SetUnit(unit)        -- WotLK: no altered-form argument
    model.unit = unit
end

function TransitionAPI.SetModelPosition(model, x, y, z)
    if type(x) == "table" then x, y, z = x:GetXYZ() end
    model:SetPosition(x, y, z)
end

function TransitionAPI.IsPlayerInAlteredForm()
    return                      -- 3.3.5 has no altered-form mechanic
end

-- Hunter pet-tracking toggle is a retail (C_Minimap + spell 122026) feature with
-- no 3.3.5 analogue; no-op so callers don't error.
function TransitionAPI.SetTrackingPets(_state) return end

-- Camera-space helpers are ModelScene methods 3.3.5 DressUpModel lacks. Full
-- parity arrives with the Phase-3 ModelScene shim (NarciModelSceneShim); until
-- then degrade to the closest available op (the shim may add these methods).
function TransitionAPI.SetCameraPosition(model, x, y, z)
    if type(x) == "table" then x, y, z = x:GetXYZ() end
    if model.SetCameraPosition then model:SetCameraPosition(x, y, z) end
end
function TransitionAPI.SetCameraTarget(model, x, y, z)
    if type(x) == "table" then x, y, z = x:GetXYZ() end
    if model.SetCameraTarget then model:SetCameraTarget(x, y, z) end
end
function TransitionAPI.TransformCameraSpaceToModelSpace(model, x, y, z)
    if model.TransformCameraSpaceToModelSpace then
        return model:TransformCameraSpaceToModelSpace(x, y, z)
    end
    return x, y, z
end

-- ── 1b. Secret-value helpers (TWW "secrets" don't exist on 3.3.5) ────────────
-- Mirrors APITransition_MID's Secret General block with the no-secrets truth:
-- nothing is secret, so these are plain arithmetic / existence checks.
do
    TransitionAPI.Secret_IsSecret = function() return false end

    function TransitionAPI.Secret_Multiply(...)
        if select("#", ...) == 1 then
            return ...
        end
        local v, result
        for i = 1, select("#", ...) do
            v = select(i, ...)
            if i == 1 then
                result = v
            else
                if type(result) ~= "number" or type(v) ~= "number" then return end
                result = result * v
            end
        end
        return result
    end

    function TransitionAPI.Secret_DoesStringExist(obj)
        return obj ~= nil
    end

    function TransitionAPI.Secret_CanAccess(v)
        return v ~= nil
    end
end

-- ── 2. Paperdoll C_* (real WotLK data) — plan §2.1 ───────────────────────────
-- !LoomShim vivified these as nil-stub tables; attach the real members here.

local function ItemLevelFromLink(itemLink)
    if not itemLink then return nil end
    return (select(4, GetItemInfo(itemLink)))
end

-- C_Item: quality + item level helpers the paperdoll reads.
C_Item.GetItemQualityByID       = function(itemID)  return (select(3, GetItemInfo(itemID))) end
C_Item.GetItemQualityByItemLink = function(link)    return (select(3, GetItemInfo(link))) end
C_Item.GetCurrentItemLevel = function(itemLocation)
    -- Best-effort across the shapes WotLK callers pass (refine vs the real call
    -- sites the /reload surfaces): ItemLocation-like table, inventory slot, link.
    if type(itemLocation) == "table" then
        if itemLocation.equipmentSlotIndex then
            return ItemLevelFromLink(GetInventoryItemLink("player", itemLocation.equipmentSlotIndex))
        elseif itemLocation.bagID and itemLocation.slotIndex then
            return ItemLevelFromLink(GetContainerItemLink(itemLocation.bagID, itemLocation.slotIndex))
        end
    elseif type(itemLocation) == "number" then
        return ItemLevelFromLink(GetInventoryItemLink("player", itemLocation))
    elseif type(itemLocation) == "string" then
        return ItemLevelFromLink(itemLocation)
    end
    return nil
end

-- C_PaperDollInfo: real WotLK math/data.
C_PaperDollInfo.GetArmorEffectiveness = function(armor, attackerLevel)
    -- WotLK physical damage reduction vs a level-X attacker (level > 59 form).
    armor = tonumber(armor) or 0
    local lvl = tonumber(attackerLevel) or 80
    local denom
    if lvl > 59 then
        denom = armor + 400 + 85 * (lvl + 4.5 * (lvl - 59))
    else
        denom = armor + 400 + 85 * lvl
    end
    if denom <= 0 then return 0 end
    local dr = armor / denom
    if dr > 0.75 then dr = 0.75 end
    if dr < 0 then dr = 0 end
    return dr
end
C_PaperDollInfo.GetArmorEffectivenessAgainstTarget = function(_armor)
    return nil   -- no target-conditional armor math on 3.3.5; callers nil-guard
end
C_PaperDollInfo.OffhandHasShield = function()
    local link = GetInventoryItemLink("player", 17)
    if not link then return false end
    return (select(9, GetItemInfo(link))) == "INVTYPE_SHIELD"
end
C_PaperDollInfo.OffhandHasWeapon = function()
    return OffhandHasWeapon and OffhandHasWeapon() or false
end

-- C_Container: retail returns a struct; WotLK globals return a tuple — wrap it.
C_Container.GetContainerNumSlots = function(bagID) return GetContainerNumSlots(bagID) end
C_Container.GetContainerItemLink = function(bagID, slotIndex) return GetContainerItemLink(bagID, slotIndex) end
C_Container.GetContainerItemInfo = function(bagID, slotIndex)
    local texture, itemCount, locked, quality, readable, lootable, itemLink = GetContainerItemInfo(bagID, slotIndex)
    if not (texture or itemLink) then return nil end
    return {
        iconFileID = texture, stackCount = itemCount, isLocked = locked, quality = quality,
        isReadable = readable, hasLoot = lootable, hyperlink = itemLink,
    }
end

-- GetAverageItemLevel(): retail global with no WotLK native — average equipped
-- slots' item levels. Only define if absent (don't clobber another provider).
if not GetAverageItemLevel then
    local EQUIP_SLOTS = { 1,2,3,5,6,7,8,9,10,11,12,13,14,15,16,17,18 }  -- skip 4 shirt / 19 tabard
    function GetAverageItemLevel()
        local total, count = 0, 0
        for _, slot in ipairs(EQUIP_SLOTS) do
            local ilvl = ItemLevelFromLink(GetInventoryItemLink("player", slot))
            if ilvl then total = total + ilvl; count = count + 1 end
        end
        local avg = (count > 0) and (total / count) or 0
        return avg, avg, avg   -- retail returns (overall, equipped, pvp)
    end
end
