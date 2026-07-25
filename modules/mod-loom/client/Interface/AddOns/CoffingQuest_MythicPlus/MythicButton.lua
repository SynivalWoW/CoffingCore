--[[ CoffingQuest — Mythic Mode minimap button

     A self-contained, draggable LibDBIcon-style minimap button that arms /
     disarms "Mythic intent" for the next dungeon or raid you enter (Mythic
     Phase 2 client). No external libraries: the drag-around-the-minimap-edge
     math is replicated inline (math.atan2 angle + cos/sin placement, same as
     LibDBIcon-1.0), and the angle persists in a SavedVariable so the button
     stays where the player drags it across sessions.

     Wire (lockstep with !LoomShim/net.lua + server LoomComm.h):
       CS REQUEST_MYTHIC_MENU_SET   = 2530  -- "<0|1>" arm/disarm
       CS REQUEST_MYTHIC_MENU_STATE = 2531  -- ""  -> SS 2530
       SS SEND_MYTHIC_MENU_STATE    = 2530  -- "<armed>,<available>,<level>"

     LoomNet.on is single-handler-per-opcode; nothing else registers SS 2530,
     so this file owns it. The main Mythic+ panel (2510-2513) is untouched.
]]

if not LoomNet then return end
local CS = LoomNet.CS
local SS = LoomNet.SS

-- ── saved state ──────────────────────────────────────────────────────────────
-- Account-wide button placement (persists across sessions + characters).
local function DB()
    CoffingQuestMythicButtonDB = CoffingQuestMythicButtonDB or {}
    if CoffingQuestMythicButtonDB.minimapPos == nil then
        CoffingQuestMythicButtonDB.minimapPos = 215   -- default angle (lower-left arc)
    end
    if CoffingQuestMythicButtonDB.hide == nil then
        CoffingQuestMythicButtonDB.hide = false
    end
    return CoffingQuestMythicButtonDB
end

-- live state pushed by the server (SS 2530)
local state = { armed = false, available = false, level = 0 }

-- ── the button ───────────────────────────────────────────────────────────────
local btn = CreateFrame("Button", "CoffingQuestMythicButton", Minimap)
btn:SetFrameStrata("MEDIUM")
btn:SetFrameLevel(8)
btn:SetSize(31, 31)
btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
btn:RegisterForDrag("LeftButton")
btn:SetMovable(true)

-- icon ─ render the same way a standard minimap button does:
--   a real Interface\Icons texture cropped of its built-in border, centered and
--   sized ~20, sitting UNDERNEATH the standard round tracking-border ring (~52).
-- (The old UI-Minimap-Background backing rendered as an opaque black box on this
--  client, hiding the icon — drop it; the ring alone frames the icon cleanly.)
local icon = btn:CreateTexture(nil, "ARTWORK")
icon:SetSize(20, 20)
icon:SetPoint("TOPLEFT", btn, "TOPLEFT", 6, -6)
-- An hourglass keystone reads as "Mythic" at a glance; the highlight conveys armed.
icon:SetTexture("Interface\\Icons\\INV_Relics_Hourglass")
icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

-- standard minimap tracking-border ring, drawn OVER the icon (LibDBIcon layout:
-- the ring art sits anchored to TOPLEFT of a 52px texture, framing the icon).
local overlay = btn:CreateTexture(nil, "OVERLAY")
overlay:SetSize(52, 52)
overlay:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
overlay:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, 0)

local hl = btn:CreateTexture(nil, "HIGHLIGHT")
hl:SetTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
hl:SetAllPoints(icon)

-- ── drag-around-the-edge placement (LibDBIcon math, inline) ──────────────────
local function UpdatePosition()
    local angle = math.rad(DB().minimapPos or 215)
    local x, y = math.cos(angle), math.sin(angle)
    -- ROUND minimap (the CoffingQuest client): fixed 80px radius ring.
    local r = 80
    btn:SetPoint("CENTER", Minimap, "CENTER", x * r, y * r)
end

local function OnUpdateDrag()
    local mx, my = Minimap:GetCenter()
    local px, py = GetCursorPosition()
    local scale = Minimap:GetEffectiveScale()
    if not (mx and px and scale and scale > 0) then return end
    px, py = px / scale, py / scale
    DB().minimapPos = math.deg(math.atan2(py - my, px - mx)) % 360
    UpdatePosition()
end

btn:SetScript("OnDragStart", function(self)
    self:LockHighlight()
    self:SetScript("OnUpdate", OnUpdateDrag)
    self.isMoving = true
    GameTooltip:Hide()
end)

btn:SetScript("OnDragStop", function(self)
    self:SetScript("OnUpdate", nil)
    self:UnlockHighlight()
    self.isMoving = false
    UpdatePosition()   -- snap to the final persisted angle
end)

-- ── armed visual + tooltip ───────────────────────────────────────────────────
local function ApplyVisual()
    if not state.available then
        -- not max level (or otherwise unavailable): grey out
        icon:SetVertexColor(0.45, 0.45, 0.45)
        icon:SetDesaturated(true)
        btn:UnlockHighlight()
    elseif state.armed then
        icon:SetVertexColor(1, 1, 1)
        icon:SetDesaturated(false)
        btn:LockHighlight()
    else
        icon:SetVertexColor(1, 1, 1)
        icon:SetDesaturated(false)
        if not btn.isMoving then btn:UnlockHighlight() end
    end
end

local function BuildTooltip()
    GameTooltip:SetOwner(btn, "ANCHOR_LEFT")
    GameTooltip:AddLine("|cffc94affMythic Mode|r")
    if not state.available then
        GameTooltip:AddLine("Unavailable \226\128\148 reach max level to use Mythic Mode.", 1, 0.3, 0.3, true)
    else
        if state.armed then
            GameTooltip:AddLine("|cff33ff99Armed.|r", 1, 1, 1)
        else
            GameTooltip:AddLine("|cffaaaaaaDisarmed.|r", 1, 1, 1)
        end
        GameTooltip:AddLine("Mythic Mode \226\128\148 click to arm. The next dungeon or raid you enter becomes a Mythic run (resets on leave).", 0.9, 0.85, 1, true)
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("|cff7a7280Drag to move around the minimap.|r")
    GameTooltip:Show()
end

btn:SetScript("OnEnter", function(self)
    if self.isMoving then return end
    BuildTooltip()
end)
btn:SetScript("OnLeave", function() GameTooltip:Hide() end)

-- ── click toggles Mythic intent ──────────────────────────────────────────────
btn:SetScript("OnClick", function(_, mouseBtn)
    if mouseBtn == "RightButton" then
        -- refresh state from the server
        LoomNet.send(CS.REQUEST_MYTHIC_MENU_STATE, "")
        return
    end
    if not state.available then
        DEFAULT_CHAT_FRAME:AddMessage("|cffc94affMythic Mode|r is unavailable until you reach max level.")
        LoomNet.send(CS.REQUEST_MYTHIC_MENU_STATE, "")
        return
    end
    -- optimistic flip; server SS 2530 confirms
    local want = state.armed and "0" or "1"
    LoomNet.send(CS.REQUEST_MYTHIC_MENU_SET, want)
    -- nudge for an authoritative echo in case the SET reply is state-only
    LoomNet.send(CS.REQUEST_MYTHIC_MENU_STATE, "")
end)

-- ── SS 2530 handler: "<armed>,<available>,<level>" ───────────────────────────
LoomNet.on(SS.SEND_MYTHIC_MENU_STATE, function(body)
    local armed, available, level = string.match(body or "", "^(%-?%d+),(%-?%d+),(%-?%d+)")
    if not armed then return end
    state.armed     = (tonumber(armed) or 0) ~= 0
    state.available = (tonumber(available) or 0) ~= 0
    state.level     = tonumber(level) or 0
    ApplyVisual()
    if GameTooltip:IsOwned(btn) and not btn.isMoving then BuildTooltip() end
end)

-- ── boot ─────────────────────────────────────────────────────────────────────
local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:RegisterEvent("PLAYER_ENTERING_WORLD")
boot:SetScript("OnEvent", function(_, evt)
    UpdatePosition()
    if DB().hide then btn:Hide() else btn:Show() end
    ApplyVisual()
    -- ask the server for current arm/available/level
    LoomNet.send(CS.REQUEST_MYTHIC_MENU_STATE, "")
end)

-- ── slash: show/hide the button ──────────────────────────────────────────────
SLASH_COFFMYTHICBTN1 = "/mythicbutton"
SLASH_COFFMYTHICBTN2 = "/mythicbtn"
SlashCmdList["COFFMYTHICBTN"] = function()
    DB().hide = not DB().hide
    if DB().hide then
        btn:Hide()
        DEFAULT_CHAT_FRAME:AddMessage("|cffc94affMythic|r minimap button hidden (/mythicbutton to show).")
    else
        btn:Show(); UpdatePosition(); ApplyVisual()
        DEFAULT_CHAT_FRAME:AddMessage("|cffc94affMythic|r minimap button shown.")
    end
end
