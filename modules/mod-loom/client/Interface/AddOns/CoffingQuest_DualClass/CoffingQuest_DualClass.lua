--[[ CoffingQuest_DualClass.lua — the client half mod-dualclass has always expected.

     mod-dualclass/src/DualClassAddonComm.cpp:9 names THIS FILE as its client-side
     listener, but it was never written — so the server's whole display layer has been
     unreachable (dualclass_character = 0 rows).

     PROTOCOL (server: DualClassAddonComm.cpp)
       server -> client : addon msg, prefix "CQDualClass", body "STATE|1|<comboName>"
                          or "STATE|0|NONE".  Delivered as a LANG_ADDON whisper-to-self,
                          which the client surfaces as CHAT_MSG_ADDON(prefix, body).
       client -> server : a whisper whose body is EXACTLY "REQUEST_STATE".

     ⚠ WHY WE SEND A PLAIN WHISPER AND NOT SendAddonMessage
     DualClassAddonComm hooks OnPlayerBeforeSendChatMessage and tests `msg != "REQUEST_STATE"`
     with an EXACT compare. But AC hands that hook the RAW wire, which for a real addon
     message is "<PREFIX>\t<body>" — mod-loom's own LoomComm proves it: it matches with
     `msg.compare(0, kPrefixTab.size(), kPrefixTab)` and then strips via
     `substr(kPrefixTab.size())` (LoomComm.cpp:185-188, 341). So SendAddonMessage("CQDualClass",
     "REQUEST_STATE", ...) arrives as "CQDualClass\tREQUEST_STATE" and the server's compare can
     NEVER match — it would never reply.

     A plain whisper to self DOES arrive as bare "REQUEST_STATE" and matches. Self-whispers
     reach the hook (that's the same path LoomComm uses). The server does not clear the message,
     so the whisper would be visible — we filter it out of chat below.

     This workaround is deliberate and TEMPORARY: a server-side fix (parse the prefix like
     LoomComm and consume the frame) is staged for the next compile, after which SEND_MODE can
     flip to "addon" and the filter can go.
]]

local PREFIX   = "CQDualClass"
-- "addon" once the server-side DualClassAddonComm prefix-parse fix is compiled (2026-07-17): the
-- request goes as a proper SendAddonMessage. "whisper" was the pre-fix workaround (a plain self-
-- whisper) for the build where the server's exact-compare could never match an addon frame.
local SEND_MODE = "addon"

-- slot: 0 none / 1 A / 2 B. buffA/buffB: the two proximity-buff names for the combo (nil if unknown).
local state = { known = false, enabled = false, combo = "NONE", slot = 0, buffA = nil, buffB = nil }

-- Creation-time dual-class picker (defined at the end of the file). Forward-declared so
-- the STATE handler can trigger the auto-popup once the server confirms no dual-class.
local ShowDualClassPickerIfEligible
local CREATION_MAX_LEVEL = 10   -- client mirror of DualClass.Creation.MaxLevel (display gate)

-- ── UnitClass() shadow ──────────────────────────────────────────────────────────
-- Merged from the module's original mod-dualclass\data\CoffingQuest_DualClass.lua
-- (written 2026-07-01, never deployed, and its SendAddonMessage request could never
-- be answered — see the SEND_MODE note above). That file is superseded by THIS one;
-- both declared /dualclass, so shipping both would collide.
--
-- Shadow UnitClass so every FrameXML surface that queries it (character panel,
-- tooltips, party/raid frames) shows the combo name instead of the base class.
--
-- SCOPE LIMIT (stated, not glossed): this only catches callers that go through the
-- Lua API. It does NOT cover combat-log text, /who results (server-generated), or
-- addons that cache UnitClass() once at login. UNVERIFIED in-client.
--
-- The English class TOKEN (2nd return) is deliberately left untouched — addons branch
-- on it to pick spell icons/colours, and rewriting it would break them far beyond display.
local _origUnitClass = UnitClass
UnitClass = function(unit)
    local localizedClass, classToken = _origUnitClass(unit)
    if state.enabled and state.combo and state.combo ~= "NONE"
       and (unit == "player" or (UnitIsUnit and UnitIsUnit(unit, "player"))) then
        return state.combo, classToken
    end
    return localizedClass, classToken
end

-- ── chat plumbing ───────────────────────────────────────────────────────────────
-- Hide our own sentinel whisper. The server matches on the bare body and does not
-- consume it, so without this the player sees "To <self>: REQUEST_STATE" on every refresh.
local function hideSentinel(_, _, msg)
    if msg == "REQUEST_STATE" then return true end
    return false
end
if ChatFrame_AddMessageEventFilter then
    ChatFrame_AddMessageEventFilter("CHAT_MSG_WHISPER_INFORM", hideSentinel)
    ChatFrame_AddMessageEventFilter("CHAT_MSG_WHISPER", hideSentinel)
end

local function RequestState()
    local me = UnitName("player")
    if not me then return end
    if SEND_MODE == "addon" then
        SendAddonMessage(PREFIX, "REQUEST_STATE", "WHISPER", me)
    else
        SendChatMessage("REQUEST_STATE", "WHISPER", nil, me)
    end
end

-- `.dualclass toggle <a|b|off>` is SEC_PLAYER (DualClassCommandScript.cpp:36), so the
-- client may drive it directly; AC intercepts the dot-command before it is broadcast.
local function SendToggle(slot)
    SendChatMessage(".dualclass toggle " .. slot, "SAY")
end

-- ── UI ──────────────────────────────────────────────────────────────────────────
local f = CreateFrame("Frame", "CoffingQuestDualClassFrame", UIParent)
f:SetSize(520, 300)
f:SetPoint("CENTER")
f:SetFrameStrata("HIGH")
f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
f:SetScript("OnDragStart", f.StartMoving)
f:SetScript("OnDragStop", f.StopMovingOrSizing)
f:Hide()

f:SetBackdrop({
    bgFile = "Interface\\FrameGeneral\\UI-Background-Marble",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 16,
    insets = { left = 4, right = 4, top = 4, bottom = 4 },
})

local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("TOP", f, "TOP", 0, -14)
title:SetText("|cffc94affDual-Class|r")

-- combo card
local comboLabel = f:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
comboLabel:SetPoint("TOP", title, "BOTTOM", 0, -14)
comboLabel:SetText("Your combination")

local comboName = f:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
comboName:SetPoint("TOP", comboLabel, "BOTTOM", 0, -6)
comboName:SetText("|cff808080—|r")

local comboHint = f:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
comboHint:SetPoint("TOP", comboName, "BOTTOM", 0, -6)
comboHint:SetWidth(460); comboHint:SetJustifyH("CENTER")
comboHint:SetText("")

-- proximity buff controls
local buffLabel = f:CreateFontString(nil, "ARTWORK", "GameFontNormal")
buffLabel:SetPoint("TOP", comboHint, "BOTTOM", 0, -18)
buffLabel:SetText("Proximity Buff")

local buffHint = f:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
buffHint:SetPoint("TOP", buffLabel, "BOTTOM", 0, -4)
buffHint:SetWidth(460); buffHint:SetJustifyH("CENTER")
buffHint:SetText("Applies to allies within 500 yards. The server confirms your choice in chat.")

local btns = {}
local function MakeButton(text, slot, xOff)
    local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    b:SetSize(120, 26)
    b:SetPoint("TOP", buffHint, "BOTTOM", xOff, -14)
    b:SetText(text)
    b.loomSlot = slot          -- "a" | "b" | "off"
    b.loomDefault = text
    b:SetScript("OnClick", function()
        if not state.enabled then
            DEFAULT_CHAT_FRAME:AddMessage("|cffc94aff[Dual-Class]|r You have no dual-class assigned yet.")
            return
        end
        SendToggle(slot)
        -- the server answers over chat; re-ping so the panel reflects any state change
        RequestState()
    end)
    btns[#btns + 1] = b
    return b
end
MakeButton("Buff A", "a", -130)
MakeButton("Buff B", "b", 0)
MakeButton("Deactivate", "off", 130)

local refresh = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
refresh:SetSize(100, 22)
refresh:SetPoint("BOTTOM", f, "BOTTOM", 0, 14)
refresh:SetText("Refresh")
refresh:SetScript("OnClick", RequestState)

f.close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
f.close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -4, -4)
f.close:SetScript("OnClick", function() f:Hide() end)

local ACTIVE_SLOT_KEY = { [1] = "a", [2] = "b" }   -- state.slot -> button key

-- "Choose Dual-Class" button — the permanent Loom Hub entry into the creation picker,
-- shown on this panel only while the character has NO dual-class yet (Render toggles it).
local chooseBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
chooseBtn:SetSize(200, 26)
chooseBtn:SetPoint("TOP", comboHint, "BOTTOM", 0, -14)
chooseBtn:SetText("Choose Your Dual-Class")
chooseBtn:SetScript("OnClick", function()
    if CoffingQuest_OpenDualClassPicker then CoffingQuest_OpenDualClassPicker() end
end)
chooseBtn:Hide()

local function Render()
    if not state.known then
        comboName:SetText("|cff808080…|r")
        comboHint:SetText("Asking the server…")
        return
    end
    if state.enabled then
        comboName:SetText("|cffffd700" .. state.combo .. "|r")
        if chooseBtn then chooseBtn:Hide() end

        -- Label the A/B buttons with the actual buff names the server sent; mark the active slot.
        local activeKey = ACTIVE_SLOT_KEY[state.slot]   -- "a" | "b" | nil
        for _, b in ipairs(btns) do
            b:Enable()
            if b.loomSlot == "a" then
                b:SetText(state.buffA or "Buff A")
            elseif b.loomSlot == "b" then
                b:SetText(state.buffB or "Buff B")
            else
                b:SetText(b.loomDefault)
            end
            -- LockHighlight keeps the active button visibly lit; others unlit.
            if activeKey and b.loomSlot == activeKey then b:LockHighlight() else b:UnlockHighlight() end
        end

        local activeName = (state.slot == 1 and (state.buffA or "Buff A"))
                        or (state.slot == 2 and (state.buffB or "Buff B"))
        if activeName then
            comboHint:SetText("Broadcasting: |cff00ff00" .. activeName .. "|r (allies within 500 yd). Pick another or deactivate:")
        else
            comboHint:SetText("No proximity buff active. Pick which combo buff you broadcast:")
        end
    else
        comboName:SetText("|cff808080None|r")
        comboHint:SetText("You have no dual-class assigned yet.")
        for _, b in ipairs(btns) do b:Disable(); b:UnlockHighlight() end
        -- Offer the picker while still within the creation level window.
        if chooseBtn then
            if (UnitLevel("player") or 99) <= CREATION_MAX_LEVEL then chooseBtn:Show() else chooseBtn:Hide() end
        end
    end
end

-- ── events ──────────────────────────────────────────────────────────────────────
local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("CHAT_MSG_ADDON")
ev:SetScript("OnEvent", function(_, e, ...)
    if e == "ADDON_LOADED" then
        local name = ...
        -- guarded: RegisterAddonMessagePrefix does not exist on every 3.3.5 build
        if name == "CoffingQuest_DualClass" and RegisterAddonMessagePrefix then
            RegisterAddonMessagePrefix(PREFIX)
        end
    elseif e == "PLAYER_LOGIN" then
        -- Pull state at login so the UnitClass() shadow is correct everywhere from the
        -- start, not only once the Hub panel has been opened.
        RequestState()
    elseif e == "CHAT_MSG_ADDON" then
        local prefix, body = ...
        if prefix ~= PREFIX or not body then return end
        -- Dual-resource HUD rune-state push: "RUNES|type,cd|...". Handled before the STATE parse.
        if string.sub(body, 1, 5) == "RUNES" then
            if CoffingQuest_HandleRunes then CoffingQuest_HandleRunes(body) end
            return
        end
        -- STATE|<enabled>|<combo>|<activeSlot>|<buffA>|<buffB>|<primaryClass>|<secondaryClass>. strsplit
        -- yields empty strings for empty fields and nil for missing trailing fields, so an OLD 3-field
        -- "STATE|0|NONE" (or 6-field) still parses; fields 7-8 (B3) are read when present.
        local kind, on, combo, slot, buffA, buffB, primCls, secCls = strsplit("|", body)
        if kind ~= "STATE" or not on then return end
        state.known   = true
        state.enabled = (on == "1")
        state.combo   = (combo and combo ~= "" and combo) or "NONE"
        state.slot    = tonumber(slot or "0") or 0
        state.buffA   = (buffA and buffA ~= "") and buffA or nil
        state.buffB   = (buffB and buffB ~= "") and buffB or nil
        state.primaryClass   = tonumber(primCls or "0") or 0
        state.secondaryClass = tonumber(secCls or "0") or 0
        -- Expose the combo's two class ids for the Ascendance talent-tree pane (B3).
        -- secondaryClass == 0 when not dual-classed.
        CoffingQuest_DualClassPrimaryClass   = state.primaryClass
        CoffingQuest_DualClassSecondaryClass = state.secondaryClass
        Render()
        -- (Re)configure the dual-resource HUD now that the secondary class is known.
        if CoffingQuest_ConfigureDualResourceHUD then CoffingQuest_ConfigureDualResourceHUD() end
        -- Auto-popup the creation picker once the server confirms this fresh, low-level
        -- character has no dual-class yet (the STATE reply is the reliable "no DC" signal).
        if ShowDualClassPickerIfEligible then ShowDualClassPickerIfEligible() end
        -- The character panel caches the class name when it opens, so nudge it if it's
        -- already up (carried over from the original module addon).
        if CharacterFrame and CharacterFrame:IsShown() and PaperDollFrame_SetLevel then
            pcall(PaperDollFrame_SetLevel)
        end
    end
end)

f:SetScript("OnShow", function() Render(); RequestState() end)

-- ── Loom Hub embed contract ─────────────────────────────────────────────────────
-- Self-contained panel: it owns its own layout, so it must HIDE both host panes —
-- LoomHub_ApplyClickThrough unconditionally raises optionsPane/detailPane 6 levels
-- above the embedded frame, and they would cover us (LoomHub.lua:127-140).
function f:LoomEmbed(host)
    self._loomHost = host
    if not self._loomSaved then
        self._loomSaved = { parent = self:GetParent(), strata = self:GetFrameStrata(),
            w = self:GetWidth(), h = self:GetHeight(), points = {} }
        for i = 1, self:GetNumPoints() do self._loomSaved.points[i] = { self:GetPoint(i) } end
    end
    if host.optionsPane then host.optionsPane:Hide() end
    if host.detailPane then host.detailPane:Hide() end
    self:SetParent(host); self:ClearAllPoints()
    self:SetPoint("TOPLEFT", host, "TOPLEFT", 0, 0)
    self:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 0, 0)
    self:SetMovable(false); if self.SetToplevel then self:SetToplevel(false) end
    self:SetFrameStrata(host:GetFrameStrata())
    self:SetFrameLevel((host:GetFrameLevel() or 0) + 10)
    self.close:Hide()
    self:Show()
end

function f:LoomRestore()
    self.close:Show()
    if self._loomHost then
        if self._loomHost.optionsPane then self._loomHost.optionsPane:Show() end
        if self._loomHost.detailPane then self._loomHost.detailPane:Show() end
    end
    local s = self._loomSaved
    self:SetParent((s and s.parent) or UIParent); self:ClearAllPoints()
    if s and s.points and s.points[1] then
        for _, p in ipairs(s.points) do self:SetPoint(unpack(p)) end
    else
        self:SetPoint("CENTER")
    end
    if s then
        self:SetWidth(s.w); self:SetHeight(s.h)
        self:SetFrameStrata(s.strata or "HIGH")
        self:SetMovable(true); if self.SetToplevel then self:SetToplevel(true) end
    end
    self:Hide()
end

-- ── opener + slash ──────────────────────────────────────────────────────────────
function CoffingQuest_ToggleDualClass()
    if f:IsShown() then f:Hide() else f:Show() end
end

SLASH_COFFDUALCLASS1 = "/dualclass"
SLASH_COFFDUALCLASS2 = "/dc"
SlashCmdList["COFFDUALCLASS"] = CoffingQuest_ToggleDualClass

-- ═══════════════════════════════════════════════════════════════════════════════
--  CREATION-TIME DUAL-CLASS PICKER (auto-popup at low level + Loom Hub entry)
--  The glue creation screen can't reach the server in 3.3.5, so the "dual-class from
--  level 1" choice is made in-world: this picker auto-opens the first time a fresh,
--  low-level character with no dual-class enters the world, and is also reachable any
--  time (up to the creation level cap) from the Loom Hub. Confirm sends "PICK:<n>" to
--  the server (DualClassAddonComm), which assigns the dual-class for free and grants
--  the level-appropriate abilities immediately.
-- ═══════════════════════════════════════════════════════════════════════════════

-- class id -> English token (for the built-in class-circle icons + names). Class 10 is
-- unused in 3.3.5; Druid is class 11.
local DC_CLASS_TOKEN = {
    [1]="WARRIOR", [2]="PALADIN", [3]="HUNTER", [4]="ROGUE", [5]="PRIEST",
    [6]="DEATHKNIGHT", [7]="SHAMAN", [8]="MAGE", [9]="WARLOCK", [11]="DRUID",
}
local DC_TOKEN_TO_ID = {}
for id, tok in pairs(DC_CLASS_TOKEN) do DC_TOKEN_TO_ID[tok] = id end
local DC_ORDER = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 11 }

-- Combo-name mirror of dualclass_combo_names (keyed by the normalized pair a<b).
local DC_COMBOS = {
    [1]={[2]="Templar",[3]="Outrider",[4]="Duelist",[5]="Battlepriest",[6]="Deathblade",[7]="Stormblade",[8]="Battlemage",[9]="Direblade",[11]="Wildblade"},
    [2]={[3]="Lightstalker",[4]="Vindicator",[5]="Lightweaver",[6]="Fallen Templar",[7]="Earthwarden",[8]="Spellblade",[9]="Heretic",[11]="Dawnward"},
    [3]={[4]="Shadowstalker",[5]="Soulhunter",[6]="Frostranger",[7]="Beastcaller",[8]="Spellranger",[9]="Felstalker",[11]="Beastlord"},
    [4]={[5]="Shadowblade",[6]="Deathstalker",[7]="Tempest Blade",[8]="Arcane Blade",[9]="Voidblade",[11]="Nightstalker"},
    [5]={[6]="Runepriest",[7]="Spiritwarden",[8]="Mindweaver",[9]="Soulrender",[11]="Dreamweaver"},
    [6]={[7]="Runecaller",[8]="Runemage",[9]="Deathcaller",[11]="Plaguewarden"},
    [7]={[8]="Stormweaver",[9]="Voidcaller",[11]="Wildtotem"},
    [8]={[9]="Fellbinder",[11]="Moonweaver"},
    [9]={[11]="Felgrove"},
}
local function DC_ComboName(c1, c2)
    local a, b = c1, c2
    if a > b then a, b = b, a end
    return DC_COMBOS[a] and DC_COMBOS[a][b]
end

-- The player's REAL class id (UnitClass is shadowed above to return the combo name, but
-- its 2nd return — the English token — is left intact).
local function DC_MyClassId()
    local _, tok = _origUnitClass("player")
    return DC_TOKEN_TO_ID[tok or ""] or 0
end

local function DC_SendPick(sec)
    local me = UnitName("player")
    if not me then return end
    if SEND_MODE == "addon" then
        SendAddonMessage(PREFIX, "PICK:" .. sec, "WHISPER", me)
    else
        SendChatMessage("CQDC PICK:" .. sec, "WHISPER", nil, me)
    end
end

-- ── the picker frame ────────────────────────────────────────────────────────────
local pick = CreateFrame("Frame", "CoffingQuestDualClassPickerFrame", UIParent)
pick:SetSize(480, 460)
pick:SetPoint("CENTER")
pick:SetFrameStrata("FULLSCREEN_DIALOG")
pick:SetMovable(true); pick:EnableMouse(true); pick:RegisterForDrag("LeftButton")
pick:SetScript("OnDragStart", pick.StartMoving)
pick:SetScript("OnDragStop", pick.StopMovingOrSizing)
pick:Hide()
pick:SetBackdrop({
    bgFile = "Interface\\FrameGeneral\\UI-Background-Marble",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 16,
    insets = { left = 4, right = 4, top = 4, bottom = 4 },
})

local pTitle = pick:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
pTitle:SetPoint("TOP", pick, "TOP", 0, -16)
pTitle:SetText("|cffc94affChoose Your Dual-Class|r")

local pSub = pick:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
pSub:SetPoint("TOP", pTitle, "BOTTOM", 0, -6); pSub:SetWidth(430); pSub:SetJustifyH("CENTER")

local pCombo = pick:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
pCombo:SetPoint("TOP", pSub, "BOTTOM", 0, -8)
pCombo:SetText("|cff808080Select a second class|r")

-- close (X)
local pClose = CreateFrame("Button", nil, pick, "UIPanelCloseButton")
pClose:SetPoint("TOPRIGHT", pick, "TOPRIGHT", -4, -4)

local pSelected = nil          -- currently-selected secondary class id
local pButtons = {}            -- class-id -> button

local pConfirm = CreateFrame("Button", nil, pick, "UIPanelButtonTemplate")
pConfirm:SetSize(240, 26); pConfirm:SetPoint("BOTTOM", pick, "BOTTOM", 0, 44)
pConfirm:SetText("Select a class"); pConfirm:Disable()

local pLater = CreateFrame("Button", nil, pick, "UIPanelButtonTemplate")
pLater:SetSize(160, 22); pLater:SetPoint("BOTTOM", pick, "BOTTOM", 0, 14)
pLater:SetText("Maybe Later")

local pNote = pick:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
pNote:SetPoint("BOTTOM", pLater, "TOP", 0, 6); pNote:SetWidth(440); pNote:SetJustifyH("CENTER")

-- build the 3x3 class grid (created once; shown/hidden per open based on the primary).
local function DC_BuildGrid()
    if pButtons[999] then return end   -- already built (sentinel)
    pButtons[999] = true
    local i = 0
    for _, cid in ipairs(DC_ORDER) do
        local b = CreateFrame("Button", nil, pick)
        b:SetSize(96, 92)
        local icon = b:CreateTexture(nil, "ARTWORK")
        icon:SetSize(48, 48); icon:SetPoint("TOP", 0, -6)
        icon:SetTexture("Interface\\TargetingFrame\\UI-Classes-Circles")
        local tc = CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[DC_CLASS_TOKEN[cid]]
        if tc then icon:SetTexCoord(tc[1], tc[2], tc[3], tc[4]) end
        b.icon = icon
        local nm = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        nm:SetPoint("TOP", icon, "BOTTOM", 0, -4); nm:SetWidth(92); nm:SetJustifyH("CENTER")
        b.nm = nm
        local hl = b:CreateTexture(nil, "BACKGROUND")
        hl:SetAllPoints(); hl:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
        hl:SetBlendMode("ADD"); hl:Hide(); b.hl = hl
        b.classId = cid
        b:SetScript("OnClick", function(self) DC_Select(self.classId) end)
        b:SetScript("OnEnter", function(self)
            if self:IsEnabled() and self.combo then pCombo:SetText("|cffffd700" .. self.combo .. "|r") end
        end)
        b:SetScript("OnLeave", function()
            if pSelected and pButtons[pSelected] then pCombo:SetText("|cffffd700" .. (pButtons[pSelected].combo or "") .. "|r") end
        end)
        pButtons[cid] = b
    end
end

-- forward-declared so grid OnClick can call it
function DC_Select(cid)
    pSelected = cid
    for _, id in ipairs(DC_ORDER) do
        local b = pButtons[id]
        if b and b ~= true then b.hl:Hide() end
    end
    local b = pButtons[cid]
    if b then
        b.hl:Show()
        pCombo:SetText("|cffffd700" .. (b.combo or "") .. "|r")
        pConfirm:SetText("Become a " .. (b.combo or "Dual-Class"))
        pConfirm:Enable()
    end
end

local function DC_LayoutGrid(myId)
    DC_BuildGrid()
    pSelected = nil
    pConfirm:SetText("Select a class"); pConfirm:Disable()
    local shown = 0
    for _, cid in ipairs(DC_ORDER) do
        local b = pButtons[cid]
        if cid == myId then
            b:Hide()
        else
            b.combo = DC_ComboName(myId, cid)
            b.nm:SetText((LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[DC_CLASS_TOKEN[cid]]) or DC_CLASS_TOKEN[cid])
            b.hl:Hide()
            b:ClearAllPoints()
            local col = shown % 3
            local row = math.floor(shown / 3)
            b:SetPoint("TOPLEFT", pick, "TOPLEFT", 40 + col * 136, -120 - row * 96)
            if b.combo then b:Enable(); b.icon:SetDesaturated(false)
            else b:Disable(); b.icon:SetDesaturated(true) end
            b:Show()
            shown = shown + 1
        end
    end
end

local function OpenPicker()
    local myId = DC_MyClassId()
    local myName = (LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[DC_CLASS_TOKEN[myId]]) or (select(1, _origUnitClass("player")))

    -- state 1: already dual-classed -> informational
    if state.enabled and state.combo and state.combo ~= "NONE" then
        pSub:SetText("You are already dual-classed.")
        pCombo:SetText("|cffffd700" .. state.combo .. "|r")
        DC_BuildGrid()
        for _, cid in ipairs(DC_ORDER) do if pButtons[cid] and pButtons[cid] ~= true then pButtons[cid]:Hide() end end
        pConfirm:Hide(); pLater:Hide()
        pNote:SetText("Dual-class is permanent. It cannot be changed here.")
        pick:Show(); return
    end

    -- state 2: past the creation level cap -> point to the endgame gate
    if (UnitLevel("player") or 99) > CREATION_MAX_LEVEL then
        pSub:SetText("|cffff8080You are past level " .. CREATION_MAX_LEVEL .. ".|r")
        pCombo:SetText("|cff808080Creation dual-class unavailable|r")
        DC_BuildGrid()
        for _, cid in ipairs(DC_ORDER) do if pButtons[cid] and pButtons[cid] ~= true then pButtons[cid]:Hide() end end
        pConfirm:Hide(); pLater:Hide()
        pNote:SetText("Free dual-classing is only available up to level " .. CREATION_MAX_LEVEL ..
                      ". Beyond that, dual-class is earned through the attunement gate.")
        pick:Show(); return
    end

    -- state 3: eligible -> the class grid
    pSub:SetText("You are a |cffffffff" .. (myName or "?") .. "|r. Choose a second class to fuse with \226\128\148 your abilities blend from level 1.")
    pCombo:SetText("|cff808080Select a second class|r")
    pConfirm:Show(); pConfirm:SetText("Select a class"); pConfirm:Disable()
    pLater:Show()
    pNote:SetText("You can also open this later from the Loom Hub, up to level " .. CREATION_MAX_LEVEL .. ".")
    DC_LayoutGrid(myId)
    pick:Show()
end

pConfirm:SetScript("OnClick", function()
    if not pSelected then return end
    DC_SendPick(pSelected)
    pick:Hide()
end)
pLater:SetScript("OnClick", function()
    CoffingQuestDualClassCharDB = CoffingQuestDualClassCharDB or {}
    CoffingQuestDualClassCharDB.declined = true   -- don't auto-popup again on this char
    pick:Hide()
end)

-- Auto-popup gate: once per session, eligible fresh char, not previously declined.
local pickerShownThisSession = false
ShowDualClassPickerIfEligible = function()
    if pickerShownThisSession then return end
    if state.enabled then return end                               -- already dual-classed
    if (UnitLevel("player") or 99) > CREATION_MAX_LEVEL then return end
    CoffingQuestDualClassCharDB = CoffingQuestDualClassCharDB or {}
    if CoffingQuestDualClassCharDB.declined then return end
    pickerShownThisSession = true
    OpenPicker()
end

-- Public opener (Loom Hub entry + slash). Always opens (shows the right state).
function CoffingQuest_OpenDualClassPicker()
    RequestState()      -- refresh, so "already dual-classed" is accurate
    OpenPicker()
end
SLASH_COFFDCPICK1 = "/dcpick"
SlashCmdList["COFFDCPICK"] = CoffingQuest_OpenDualClassPicker

-- ═══════════════════════════════════════════════════════════════════════════════
--  DUAL-RESOURCE HUD — a second resource bar (Runic Power / Energy / Rage / Mana) for
--  the off-class pool, plus a custom 6-pip RUNE widget for a DK-secondary (the native
--  RuneFrame is Death-Knight-only in the client, so we render our own, fed by the server
--  over the CQDualClass channel: "RUNES|type,cd|...").
-- ═══════════════════════════════════════════════════════════════════════════════
-- power-type ids (WotLK): MANA=0 RAGE=1 ENERGY=3 RUNIC_POWER=6
local DR_POWER_COLOR = { [0]={0.20,0.40,1.0}, [1]={0.80,0.20,0.20}, [3]={1.0,0.85,0.10}, [6]={0.20,0.80,0.90} }
local DR_POWER_NAME  = { [0]="Mana", [1]="Rage", [3]="Energy", [6]="Runic Power" }
-- secondary class -> its native scalar power (Warrior->Rage, Rogue->Energy, DK->Runic Power; else Mana)
local DR_SECONDARY_POWER = { [1]=1, [4]=3, [6]=6 }
-- rune type -> colour: BLOOD=0 UNHOLY=1 FROST=2 DEATH=3
local DR_RUNE_COLOR = { [0]={0.80,0.12,0.12}, [1]={0.20,0.72,0.24}, [2]={0.24,0.52,0.92}, [3]={0.62,0.24,0.82} }

local drHud = CreateFrame("Frame", "CoffingQuestDualResourceHUD", UIParent)
drHud:SetSize(150, 40)
drHud:SetPoint("CENTER", UIParent, "CENTER", 0, -190)
drHud:SetMovable(true); drHud:EnableMouse(true); drHud:RegisterForDrag("LeftButton")
drHud:SetScript("OnDragStart", drHud.StartMoving)
drHud:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    CoffingQuestDualClassCharDB = CoffingQuestDualClassCharDB or {}
    local p, _, rp, x, y = self:GetPoint()
    CoffingQuestDualClassCharDB.hud = { p, rp, x, y }
end)
drHud:Hide()

local drBar = CreateFrame("StatusBar", nil, drHud)
drBar:SetSize(150, 14); drBar:SetPoint("TOP", drHud, "TOP", 0, 0)
drBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
drBar:SetMinMaxValues(0, 1); drBar:SetValue(0)
local drBarBg = drBar:CreateTexture(nil, "BACKGROUND"); drBarBg:SetAllPoints()
drBarBg:SetTexture("Interface\\Tooltips\\UI-Tooltip-Background"); drBarBg:SetVertexColor(0, 0, 0, 0.6)
local drBarText = drBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
drBarText:SetPoint("CENTER")

local drRunes = {}
for i = 1, 6 do
    local r = drHud:CreateTexture(nil, "ARTWORK")
    r:SetSize(18, 18); r:SetPoint("BOTTOMLEFT", drHud, "BOTTOMLEFT", (i - 1) * 22, 0)
    r:SetTexture("Interface\\Buttons\\WHITE8X8")
    local cd = drHud:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    cd:SetPoint("CENTER", r, "CENTER")
    drRunes[i] = { tex = r, cd = cd, cool = 0 }
end

local drOffPower, drShowRunes, drShowBar = 0, false, false

function CoffingQuest_ConfigureDualResourceHUD()
    local sec = CoffingQuest_DualClassSecondaryClass or 0
    if sec == 0 or not state.enabled then drHud:Hide(); return end
    drOffPower  = DR_SECONDARY_POWER[sec] or 0
    drShowRunes = (sec == 6)                                   -- DK secondary -> real runes
    drShowBar   = (drOffPower ~= UnitPowerType("player"))      -- only if it differs from your primary bar
    if not drShowBar and not drShowRunes then drHud:Hide(); return end
    local col = DR_POWER_COLOR[drOffPower] or DR_POWER_COLOR[0]
    drBar:SetStatusBarColor(col[1], col[2], col[3])
    drBar:SetShown(drShowBar)
    for i = 1, 6 do drRunes[i].tex:SetShown(drShowRunes) end
    -- restore saved position (SavedVariables are loaded by now)
    if CoffingQuestDualClassCharDB and CoffingQuestDualClassCharDB.hud then
        local h = CoffingQuestDualClassCharDB.hud
        drHud:ClearAllPoints(); drHud:SetPoint(h[1], UIParent, h[2], h[3], h[4])
    end
    drHud:Show()
end

-- server rune push -> update the pips (colour by type; local cooldown countdown between pushes)
function CoffingQuest_HandleRunes(body)
    local i = 1
    for pair in string.gmatch(body, "|([^|]+)") do
        local t, cd = string.match(pair, "(%d+),(%d+)")
        if t and drRunes[i] then
            local col = DR_RUNE_COLOR[tonumber(t)] or { 0.5, 0.5, 0.5 }
            drRunes[i].tex:SetVertexColor(col[1], col[2], col[3])
            drRunes[i].cool = (tonumber(cd) or 0) / 1000
            i = i + 1
        end
    end
end

local drAcc, drReqAcc = 0, 0
drHud:SetScript("OnUpdate", function(_, elapsed)
    drAcc = drAcc + elapsed
    if drAcc >= 0.2 then
        drAcc = 0
        if drShowBar then
            local cur = UnitPower("player", drOffPower) or 0
            local mx  = UnitPowerMax("player", drOffPower) or 1
            if mx < 1 then mx = 1 end
            drBar:SetMinMaxValues(0, mx); drBar:SetValue(cur)
            drBarText:SetText((DR_POWER_NAME[drOffPower] or "") .. "  " .. cur .. " / " .. mx)
        end
        if drShowRunes then
            for i = 1, 6 do
                local rr = drRunes[i]
                if rr.cool > 0.05 then
                    rr.cool = math.max(0, rr.cool - 0.2)
                    rr.tex:SetAlpha(0.30); rr.cd:SetText(string.format("%.0f", rr.cool))
                else
                    rr.tex:SetAlpha(1.0); rr.cd:SetText("")
                end
            end
        end
    end
    -- poll the server for fresh rune cooldowns ~1/s (DK-secondary only)
    if drShowRunes then
        drReqAcc = drReqAcc + elapsed
        if drReqAcc >= 1.0 then
            drReqAcc = 0
            local me = UnitName("player")
            if me then
                if SEND_MODE == "addon" then SendAddonMessage(PREFIX, "REQUEST_RUNES", "WHISPER", me)
                else SendChatMessage("REQUEST_RUNES", "WHISPER", nil, me) end
            end
        end
    end
end)

DEFAULT_CHAT_FRAME:AddMessage("|cffc94affCoffingQuest Dual-Class|r loaded \226\128\148 /dualclass")
