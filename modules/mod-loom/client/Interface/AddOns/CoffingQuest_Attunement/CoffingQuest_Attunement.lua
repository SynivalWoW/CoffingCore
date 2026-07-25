--[[ CoffingQuest — Item Attunement (equip/carry-to-attune)

     The Synastria attunement system, rebuilt on LoomPanel against LoomAttunement.cpp. Attunable gear
     accrues progress while EQUIPPED (full) or CARRIED (50%); at 100% the item entry is attuned
     account-wide. At 100% it also pays a LIVE stat DIVIDEND (10% of the item's stats), summed per
     ARMOR CATEGORY (Cloth/Leather/Mail/Plate/Weapons/Misc). This panel = the per-category dividend
     browser + the side-rail (Equip Attunables / Vendor Attuned) + the Bag/Equipped attune-% meters.

     Wire (LoomComm.h CS 70-72 / SS 116-118):
       CS 70 STATE     ""                  -> SS 116 (+ SS 117 meters)
       CS 71 ACTION    "equip" | "vendor"
       CS 72 DIVIDEND  ""                  -> SS 118 per-category dividend dump
       SS 116 STATE    "<entry>:<progress>;..."
       SS 117 METERS   "bagPct,bagN,eqPct,eqN,attunablesInBags"
       SS 118 DIVIDEND "<pctInt>|<cat>#<activeN>#<aStats>#<iStats>~...~..." (6 cats, fixed order
                       Cloth/Leather/Mail/Plate/Weapon/Misc; stat token "<key>:<val>"; ARMOR key -1,
                       resistances -2..-7; both active & inactive values ALREADY dividend-scaled).
     3.3.5-safe: no SetShown/C_Timer/CreateLine; real ScrollFrame + a single tall content child
     laid top-down for the collapsible categories. ]]

if not LoomNet or not LoomPanel then
    if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("|cffff5555CoffingQuest Item Attunement|r requires !LoomShim.") end
    return
end
local send, on = LoomNet.send, LoomNet.on
if RegisterAddonMessagePrefix then pcall(RegisterAddonMessagePrefix, "AAM0x9") end

-- opcodes (lockstep w/ LoomComm.h + !LoomShim/net.lua)
local CS_STATE    = LoomNet.CS and LoomNet.CS.REQUEST_ATTUNE_STATE    or 70
local CS_ACTION   = LoomNet.CS and LoomNet.CS.REQUEST_ATTUNE_ACTION   or 71
local CS_DIVIDEND = LoomNet.CS and LoomNet.CS.REQUEST_ATTUNE_DIVIDEND  or 72
local SS_STATE    = LoomNet.SS and LoomNet.SS.SEND_ATTUNE_STATE       or 116
local SS_METERS   = LoomNet.SS and LoomNet.SS.SEND_ATTUNE_METERS      or 117
local SS_DIVIDEND = LoomNet.SS and LoomNet.SS.SEND_ATTUNE_DIVIDEND    or 118

local P = LoomCQ or { hexGold = "ffc94a", hexFrost = "4cc2ff", hexMuted = "7a7280" }
local function Color(hex, txt) return "|cff" .. hex .. txt .. "|r" end

-- ── two-pane parchment palette ──
-- When the collapsible dividend browser is embedded into the Hub's RIGHT detailPane it
-- sits on PARCHMENT, where the standalone light/frost/gold hexes are unreadable. We keep
-- a parallel dark-ink palette and a single `onParchment` flag so Render() can pick the
-- right colors per surface (standalone dark = the LoomCQ hexes; embedded parchment = ink).
local onParchment = false
local INK = {
    header = "5a3a0c",   -- deep gold for category headers
    active = "1b1206",   -- dark ink for active stat values
    label  = "5a3a0c",   -- deep gold for the stat name in active rows
    muted  = "6b5a3a",   -- muted brown for inactive / hints
}
-- pick the active palette per surface; standalone uses the LoomCQ hexes.
local function HdrHex()    return onParchment and INK.header or P.hexGold end
local function ActiveHex() return onParchment and INK.active or "ffffff" end
local function LabelHex()  return onParchment and INK.label  or P.hexFrost end
local function MutedHex()  return onParchment and INK.muted  or P.hexMuted end

-- ── stat-key -> display label ──
-- Keys are the raw server tokens: ITEM_MOD_* numeric ids (string form) plus negative
-- Armor/resistance keys (-1 Armor, -2..-7 Holy/Fire/Nature/Frost/Shadow/Arcane resist).
-- Match the server's AccumulateItemStats / ItemTemplate.h ITEM_MOD_* enum exactly.
local STAT_LABEL = {
    ["-1"] = "Armor",
    ["-2"] = "Holy Resistance",  ["-3"] = "Fire Resistance",   ["-4"] = "Nature Resistance",
    ["-5"] = "Frost Resistance", ["-6"] = "Shadow Resistance",  ["-7"] = "Arcane Resistance",
    ["0"]  = "Mana",             ["1"]  = "Health",
    ["3"]  = "Agility",          ["4"]  = "Strength",           ["5"]  = "Intellect",
    ["6"]  = "Spirit",           ["7"]  = "Stamina",
    ["12"] = "Defense Rating",   ["13"] = "Dodge Rating",       ["14"] = "Parry Rating",
    ["15"] = "Block Rating",
    ["16"] = "Melee Hit Rating", ["17"] = "Ranged Hit Rating",  ["18"] = "Spell Hit Rating",
    ["19"] = "Melee Crit Rating",["20"] = "Ranged Crit Rating", ["21"] = "Spell Crit Rating",
    ["22"] = "Melee Hit Avoid",  ["23"] = "Ranged Hit Avoid",   ["24"] = "Spell Hit Avoid",
    ["25"] = "Melee Crit Avoid", ["26"] = "Ranged Crit Avoid",  ["27"] = "Spell Crit Avoid",
    ["28"] = "Melee Haste",      ["29"] = "Ranged Haste",       ["30"] = "Spell Haste",
    ["31"] = "Hit Rating",       ["32"] = "Crit Rating",        ["33"] = "Hit Avoidance",
    ["34"] = "Crit Avoidance",   ["35"] = "Resilience",         ["36"] = "Haste Rating",
    ["37"] = "Expertise Rating", ["38"] = "Attack Power",       ["39"] = "Ranged Attack Power",
    ["41"] = "Spell Healing",    ["42"] = "Spell Damage",       ["43"] = "Mana Regen",
    ["44"] = "Armor Penetration",["45"] = "Spell Power",        ["46"] = "Health Regen",
    ["47"] = "Spell Penetration",["48"] = "Block Value",
}
local function StatLabel(key) return STAT_LABEL[key] or ("Stat " .. tostring(key)) end
-- deterministic display order for summed bonuses (primary stats first, then ratings, then the rest)
local STAT_ORDER = {
    "7","4","3","5","6","0","1","45","38","39","42","41",
    "32","31","36","37","35","44","12","13","14","15",
    "16","17","18","19","20","21","28","29","30","43","46","47","48",
    "22","23","24","25","26","27","33","34",
    "-1","-2","-3","-4","-5","-6","-7",
}

-- ── category model ──
local CAT_KEYS  = { "Cloth", "Leather", "Mail", "Plate", "Weapon", "Misc" }
local CAT_LABEL = { Cloth = "Cloth", Leather = "Leather", Mail = "Mail", Plate = "Plate", Weapon = "Weapons", Misc = "Misc" }
local cats = {}   -- CAT -> { count, active = {key=val}, inactive = {key=val} }
local function EmptyCat() return { count = 0, active = {}, inactive = {} } end
for _, c in ipairs(CAT_KEYS) do cats[c] = EmptyCat() end
local expanded = { Cloth = true, Leather = false, Mail = false, Plate = false, Weapon = false, Misc = false }
local dividendPct = 0

local prog = {}         -- entry -> progress(0..100)  (kept for the bus / overlay / tooltip)
local searchText = ""

local panel = LoomPanel.Create({ name = "LoomAttunementFrame", title = "Item Attunement", width = 480, height = 480, search = true })
local content = panel:GetContent()

local meters = content:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
meters:SetPoint("TOPLEFT", content, "TOPLEFT", 4, -2)
meters:SetText(Color(P.hexMuted, "Equip or carry attunable gear to attune it."))
-- meters lives in the LEFT (dark) optionsPane on embed, so it keeps the light hexes;
-- when embedded we re-anchor + word-wrap it so the long readout fits the narrow pane.
meters:SetJustifyH("LEFT")
meters:SetWordWrap(true)
local metersLast = nil   -- cache the last raw meters payload so re-anchoring keeps the text

-- ── ScrollFrame + a single tall content child (cleanest host for top-down collapsibles) ──
local scroll = CreateFrame("ScrollFrame", "LoomAttunementScroll", content, "UIPanelScrollFrameTemplate")
scroll:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -20)
scroll:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", -26, 2)
scroll:EnableMouseWheel(true)

local body = CreateFrame("Frame", "LoomAttunementBody", scroll)
body:SetWidth(440)
body:SetHeight(10)
scroll:SetScrollChild(body)

scroll:SetScript("OnMouseWheel", function(self, delta)
    local cur = self:GetVerticalScroll()
    local maxs = self:GetVerticalScrollRange() or 0
    local nv = cur - delta * 28
    if nv < 0 then nv = 0 elseif nv > maxs then nv = maxs end
    self:SetVerticalScroll(nv)
end)

-- A reusable pool of FontStrings on `body`, re-laid out every Render(). Pure FontStrings
-- (no CreateLine), positioned top-down; the leftover pooled strings are Hidden each pass.
local fsPool, fsCount = {}, 0
local function NextFS(template)
    fsCount = fsCount + 1
    local fs = fsPool[fsCount]
    if not fs then
        fs = body:CreateFontString(nil, "OVERLAY", template or "GameFontHighlightSmall")
        fsPool[fsCount] = fs
    else
        fs:SetFontObject(_G[template or "GameFontHighlightSmall"])
    end
    fs:Show()
    return fs
end
-- READ-ONLY category header FontStrings (pooled / reused). DEFINITIVE FORMAT RULE: the
-- parchment detailPane is read-only — NO interactive widget (button/tab) may sit on it. So
-- the category headers here are plain FontStrings (no OnClick). The expand/collapse of each
-- category is driven by the LEFT optionsPane category-toggle buttons (built below).
local hdrPool, hdrCount = {}, 0
local function NextHeader()
    hdrCount = hdrCount + 1
    local fs = hdrPool[hdrCount]
    if not fs then
        fs = body:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        fs.Label = fs   -- keep the .Label alias so Render() can stay uniform
        hdrPool[hdrCount] = fs
    end
    fs:Show()
    return fs
end

local COL_W = 145   -- 3 columns across the ~440-wide body

-- ── render the 6 collapsible categories top-down ──
local function Render()
    fsCount, hdrCount = 0, 0
    local y = -2

    for _, ckey in ipairs(CAT_KEYS) do
        local cat = cats[ckey]
        local isOpen = expanded[ckey]

        -- header: read-only "Name (activeCount)" (the open/closed arrow mirrors the LEFT-pane toggle)
        local hdr = NextHeader()
        hdr:ClearAllPoints()
        hdr:SetPoint("TOPLEFT", body, "TOPLEFT", 2, y)
        hdr:SetPoint("RIGHT", body, "RIGHT", -2, 0)
        hdr:SetJustifyH("LEFT")
        local arrow = isOpen and "-" or "+"
        hdr:SetText(Color(HdrHex(), "[" .. arrow .. "] " .. CAT_LABEL[ckey] .. " (" .. (cat.count or 0) .. ")"))
        y = y - 20

        if isOpen then
            -- ACTIVE summed bonuses, 3 columns (only non-zero)
            local active = {}
            for _, k in ipairs(STAT_ORDER) do
                local v = cat.active[k]
                if v and v ~= 0 then active[#active + 1] = { k = k, v = v } end
            end
            -- include any unexpected keys not in STAT_ORDER (defensive)
            for k, v in pairs(cat.active) do
                local known = false
                for _, kk in ipairs(STAT_ORDER) do if kk == k then known = true; break end end
                if not known and v ~= 0 then active[#active + 1] = { k = k, v = v } end
            end

            if #active == 0 then
                local fs = NextFS("GameFontDisableSmall")
                fs:ClearAllPoints()
                fs:SetPoint("TOPLEFT", body, "TOPLEFT", 16, y)
                fs:SetWidth(COL_W * 3)
                fs:SetJustifyH("LEFT")
                fs:SetText(Color(MutedHex(), "No active dividend yet (attune gear in this category)."))
                y = y - 16
            else
                local col = 0
                for _, e in ipairs(active) do
                    local fs = NextFS("GameFontHighlightSmall")
                    fs:ClearAllPoints()
                    fs:SetPoint("TOPLEFT", body, "TOPLEFT", 16 + col * COL_W, y)
                    fs:SetWidth(COL_W - 4)
                    fs:SetJustifyH("LEFT")
                    fs:SetText(Color(ActiveHex(), "+" .. e.v .. " ") .. Color(LabelHex(), StatLabel(e.k)))
                    col = col + 1
                    if col >= 3 then col = 0; y = y - 15 end
                end
                if col ~= 0 then y = y - 15 end
            end

            -- INACTIVE sub-group (greyed, display-only preview) — 3 columns
            local inactive = {}
            for _, k in ipairs(STAT_ORDER) do
                local v = cat.inactive[k]
                if v and v ~= 0 then inactive[#inactive + 1] = { k = k, v = v } end
            end
            for k, v in pairs(cat.inactive) do
                local known = false
                for _, kk in ipairs(STAT_ORDER) do if kk == k then known = true; break end end
                if not known and v ~= 0 then inactive[#inactive + 1] = { k = k, v = v } end
            end

            if #inactive > 0 then
                y = y - 2
                local lbl = NextFS("GameFontDisableSmall")
                lbl:ClearAllPoints()
                lbl:SetPoint("TOPLEFT", body, "TOPLEFT", 16, y)
                lbl:SetWidth(COL_W * 3)
                lbl:SetJustifyH("LEFT")
                lbl:SetText(Color(MutedHex(), "Inactive (attune more to unlock):"))
                y = y - 15
                local col = 0
                for _, e in ipairs(inactive) do
                    local fs = NextFS("GameFontDisableSmall")
                    fs:ClearAllPoints()
                    fs:SetPoint("TOPLEFT", body, "TOPLEFT", 24 + col * COL_W, y)
                    fs:SetWidth(COL_W - 4)
                    fs:SetJustifyH("LEFT")
                    fs:SetText(Color(MutedHex(), "+" .. e.v .. " " .. StatLabel(e.k)))
                    col = col + 1
                    if col >= 3 then col = 0; y = y - 14 end
                end
                if col ~= 0 then y = y - 14 end
            end

            y = y - 6
        end
    end

    -- hide leftover pooled widgets
    for i = fsCount + 1, #fsPool do fsPool[i]:Hide() end
    for i = hdrCount + 1, #hdrPool do hdrPool[i]:Hide() end

    local total = -y + 6
    if total < 10 then total = 10 end
    body:SetHeight(total)

    -- keep the LEFT-pane category toggles' arrows/counts in sync with the parchment headers
    if RefreshCatToggles then RefreshCatToggles() end
end
panel.Render = Render

-- header search filters the visible categories' stat labels: when a search is active we
-- only auto-expand categories that contain a matching active stat (light, non-destructive).
if panel.Search then
    panel.Search:HookScript("OnTextChanged", function(self)
        searchText = (self:GetText() or ""):lower()
        if searchText ~= "" then
            for _, ckey in ipairs(CAT_KEYS) do
                local match = false
                for k, v in pairs(cats[ckey].active) do
                    if v ~= 0 and StatLabel(k):lower():find(searchText, 1, true) then match = true; break end
                end
                expanded[ckey] = match
            end
        end
        Render()
    end)
end

-- ── side-rail (Equip Attunables / Vendor Attuned) ──
local function EquipAttunables()
    if InCombatLockdown and InCombatLockdown() then
        DEFAULT_CHAT_FRAME:AddMessage(Color(P.hexMuted, "[Attunement] can't equip in combat.")); return
    end
    local n = 0
    for bag = 0, 4 do
        local slots = GetContainerNumSlots(bag) or 0
        for slot = 1, slots do
            local link = GetContainerItemLink(bag, slot)
            if link then
                local id = tonumber(link:match("item:(%d+)"))
                local _, _, quality, _, _, itemType, _, _, equipSlot = GetItemInfo(link)
                -- Match the server's IsAttunable floor (2026-07-05): ARMOR is attunable from COMMON(1)
                -- up (for its armor value), WEAPONS keep the UNCOMMON(2) floor. Was >=2 for everything,
                -- which hid common armor from the exact button meant to equip-and-grind it.
                local q = quality or 0
                local attunable = equipSlot and equipSlot ~= "" and equipSlot ~= "INVTYPE_BAG"
                    and (q >= 2 or (q >= 1 and itemType == "Armor"))
                if attunable and id and (not prog[id] or prog[id] < 100) then
                    PickupContainerItem(bag, slot)
                    if CursorHasItem() then AutoEquipCursorItem(); ClearCursor(); n = n + 1 end
                end
            end
        end
    end
    DEFAULT_CHAT_FRAME:AddMessage(Color(P.hexFrost, "[Attunement] ") .. "equipped " .. n .. " attunable item(s) to grind attunement.")
    send(CS_STATE, "")
end

panel:AddSideRailButton("Equip Attunables", "Interface\\AddOns\\!LoomShim\\assets\\synastria\\icon_equip_attunables", EquipAttunables)
panel:AddSideRailButton("Vendor Attuned", "Interface\\AddOns\\!LoomShim\\assets\\synastria\\icon_vendor-attuned", function() send(CS_ACTION, "vendor") end)

-- ── LEFT-pane category expand/collapse toggle buttons ──
-- The disclosure interaction that USED to live on the parchment headers (a violation of the
-- read-only-parchment rule) lives here instead: one UIPanelButton per armor category. Clicking
-- toggles expanded[cat] and re-renders the parchment browser. These are parented into the
-- optionsPane (LEFT) on embed and Hide()'d on restore via relocated(). Standalone they stay
-- hidden (the standalone dialog has no optionsPane) and the headers self-document open/closed.
local catToggles = {}
local function RefreshCatToggles()
    for _, ckey in ipairs(CAT_KEYS) do
        local b = catToggles[ckey]
        if b then
            local arrow = expanded[ckey] and "-" or "+"
            b:SetText("[" .. arrow .. "] " .. CAT_LABEL[ckey] .. " (" .. (cats[ckey].count or 0) .. ")")
        end
    end
end
for _, ckey in ipairs(CAT_KEYS) do
    local b = CreateFrame("Button", nil, panel:GetContent(), "UIPanelButtonTemplate")
    b:SetHeight(20)
    b.cat = ckey
    b:SetText(CAT_LABEL[ckey])
    b:SetScript("OnClick", function(self)
        expanded[self.cat] = not expanded[self.cat]
        RefreshCatToggles()
        panel.Render()
    end)
    b:Hide()   -- only shown when embedded into the Hub optionsPane
    catToggles[ckey] = b
end

-- ── server pushes ──
-- Shared progress cache for sibling addons (e.g. CoffingQuest_AttuneOverlay).
-- LoomNet.on is last-wins (one handler per opcode), so the overlay must NOT
-- re-register SS 116. Instead we publish the parsed table here as a global and
-- fire a tiny bus the overlay/tooltip listen for. Absent entry => zero progress.
CoffingQuest_AttuneProgress = CoffingQuest_AttuneProgress or {}
CoffingQuest_AttuneListeners = CoffingQuest_AttuneListeners or {}
function CoffingQuest_AttuneSubscribe(fn)
    if type(fn) ~= "function" then return end
    CoffingQuest_AttuneListeners[#CoffingQuest_AttuneListeners + 1] = fn
    pcall(fn)  -- prime with whatever is already cached
end
local function PublishAttune()
    for _, fn in ipairs(CoffingQuest_AttuneListeners) do pcall(fn) end
end

on(SS_STATE, function(body)
    prog = {}
    for chunk in string.gmatch(body or "", "([^;]+)") do
        local e, p = chunk:match("^(%d+):(%d+)$")
        if e then prog[tonumber(e)] = tonumber(p) end
    end
    -- republish for siblings (replace contents in place so external refs stay valid)
    local shared = CoffingQuest_AttuneProgress
    for k in pairs(shared) do shared[k] = nil end
    for e, p in pairs(prog) do shared[e] = p end
    PublishAttune()
end)

on(SS_METERS, function(body)
    local bagPct, bagN, eqPct, eqN, inBags = body:match("^(%d+),(%d+),(%d+),(%d+),(%d+)$")
    if bagPct then
        -- meters stays on the DARK optionsPane (or the standalone dark content) so the
        -- gold/frost/muted hexes remain readable on both surfaces.
        metersLast =
            Color(P.hexGold, "Equipped Attune: " .. eqPct .. "%") .. Color(P.hexMuted, " (" .. eqN .. ")   ") ..
            Color(P.hexFrost, "Bag Attune: " .. bagPct .. "%") .. Color(P.hexMuted, " (" .. bagN .. ")   ") ..
            Color(P.hexMuted, "Attunables in bags: " .. inBags)
        meters:SetText(metersLast)
    end
end)

-- Parse one "<key>:<val>,<key>:<val>,..." token list into a {key=val} map (values already scaled).
local function ParseStats(s, out)
    for tok in string.gmatch(s or "", "([^,]+)") do
        local k, v = tok:match("^(-?%d+):(-?%d+)$")
        if k then out[k] = (out[k] or 0) + tonumber(v) end
    end
end

-- SS 118 dividend dump:
--   "<pctInt>|<catBlock>~<catBlock>~...~<catBlock>"   (EXACTLY 6 blocks, fixed CAT order)
--   <catBlock> = "<CatName>#<activeCount>#<activeStats>#<inactiveStats>"
on(SS_DIVIDEND, function(body)
    -- reset model
    for _, c in ipairs(CAT_KEYS) do cats[c] = EmptyCat() end
    dividendPct = 0
    if not body or body == "" then Render(); return end

    local header, rest = body:match("^([^|]*)|(.*)$")
    if not header then Render(); return end
    dividendPct = tonumber(header) or 0

    for blk in string.gmatch(rest, "([^~]+)") do
        -- split on '#' keeping empty fields (string.gmatch with [^#]+ would drop empties).
        local name, activeN, aStats, iStats
        -- explicit positional split that tolerates trailing empty fields:
        local p1 = blk:find("#", 1, true)
        if p1 then
            name = blk:sub(1, p1 - 1)
            local p2 = blk:find("#", p1 + 1, true)
            if p2 then
                activeN = blk:sub(p1 + 1, p2 - 1)
                local p3 = blk:find("#", p2 + 1, true)
                if p3 then
                    aStats = blk:sub(p2 + 1, p3 - 1)
                    iStats = blk:sub(p3 + 1)
                else
                    aStats = blk:sub(p2 + 1); iStats = ""
                end
            else
                activeN = blk:sub(p1 + 1); aStats = ""; iStats = ""
            end
        else
            name = blk
        end

        local cat = name and cats[name]
        if cat then
            cat.count = tonumber(activeN) or 0
            ParseStats(aStats, cat.active)
            ParseStats(iStats, cat.inactive)
        end
    end

    -- reflect the live pct in the meters line suffix isn't necessary; keep header concise.
    Render()
end)

local function RequestAll()
    send(CS_STATE, "")
    send(CS_DIVIDEND, "")
end

panel:RegisterEvent("GET_ITEM_INFO_RECEIVED")
panel:HookScript("OnEvent", function(_, e) if e == "GET_ITEM_INFO_RECEIVED" and panel:IsShown() then Render() end end)
panel:HookScript("OnShow", RequestAll)

-- ── two-pane Hub embedding ──────────────────────────────────────────────────────
-- This panel is built on LoomPanel chrome (its own 480x480 dialog) but the Hub journal
-- wants the standard two-pane layout: LEFT optionsPane (dark, ~38%) carries the CONTROLS
-- (the side-rail action buttons + the attune-% meters + the search box); RIGHT detailPane
-- (parchment, ~62%) carries the INFO (the scrolling collapsible per-category dividend
-- browser, full wrapped text, no truncation). We thread the panes through by reparenting
-- the relocated widgets into them on embed and restoring + Hide()-ing every one on restore
-- (mirrors perks2.lua's embed/restore contract so nothing lingers when switching away).
local sideRail = panel._sideRail or {}
local search   = panel.Search

-- The COMPLETE set of widgets we relocate, so LoomRestore can reparent AND Hide() each.
-- Includes the LEFT-pane category-toggle buttons so nothing lingers on restore.
local function relocated()
    local t = { meters, scroll, search }
    for _, b in ipairs(sideRail) do t[#t + 1] = b end
    for _, ckey in ipairs(CAT_KEYS) do if catToggles[ckey] then t[#t + 1] = catToggles[ckey] end end
    return t
end

local _embSaved = nil
local function snapshotEmbed()
    if _embSaved then return end
    _embSaved = {}
    for _, w in ipairs(relocated()) do
        if w then
            local pts = {}
            for i = 1, w:GetNumPoints() do pts[i] = { w:GetPoint(i) } end
            _embSaved[w] = { parent = w:GetParent(), points = pts, shown = w:IsShown() }
        end
    end
    _embSaved.bodyW = body:GetWidth()
end

local function restoreEmbed()
    if not _embSaved then return end
    for _, w in ipairs(relocated()) do
        local s = w and _embSaved[w]
        if w then
            w:SetParent((s and s.parent) or content)
            w:ClearAllPoints()
            if s and s.points and s.points[1] then
                for _, p in ipairs(s.points) do w:SetPoint(unpack(p)) end
            end
            -- Reparent then Hide() unconditionally: the Hub re-:Show()s only the active
            -- panel's widgets, so anything we leave shown would bleed over the next view.
            w:Hide()
        end
    end
    if _embSaved.bodyW then body:SetWidth(_embSaved.bodyW) end
end

local _embedded = false

function panel:LoomEmbed(host)
    -- Strip THIS panel's LoomPanel dialog chrome and fill the host borderlessly, but do NOT
    -- let it cover the panes — we immediately hand its content widgets to optionsPane/detailPane.
    LoomHub_GenericEmbed(self, host, { title = self.TitleText, close = self.CloseButton, extra = { self.TitleBg } })
    self:SetBackdrop(nil)

    local hub = _G.LoomHubContent
    local opt = hub and hub.optionsPane
    local det = hub and hub.detailPane
    if opt and det then
        snapshotEmbed()
        onParchment = true

        -- LEFT (dark) optionsPane — the controls.
        -- 1) side-rail action buttons, stacked top-down full-width.
        local prev = nil
        for _, b in ipairs(sideRail) do
            b:SetParent(opt); b:ClearAllPoints()
            if not prev then b:SetPoint("TOPLEFT", opt, "TOPLEFT", 10, -10)
            else b:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -8) end
            b:SetPoint("RIGHT", opt, "RIGHT", -10, 0)
            b:Show()
            prev = b
        end
        -- 2) the attune-% meters readout (wraps within the narrow pane).
        meters:SetParent(opt); meters:ClearAllPoints()
        if prev then meters:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -14)
        else meters:SetPoint("TOPLEFT", opt, "TOPLEFT", 10, -10) end
        meters:SetPoint("RIGHT", opt, "RIGHT", -10, 0)
        if metersLast then meters:SetText(metersLast) end
        meters:Show()
        -- 2b) the per-category expand/collapse toggle buttons (the disclosure interaction
        --     relocated OFF the read-only parchment headers), stacked under the meters.
        prev = meters
        for _, ckey in ipairs(CAT_KEYS) do
            local b = catToggles[ckey]
            if b then
                b:SetParent(opt); b:ClearAllPoints()
                b:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -6)
                b:SetPoint("RIGHT", opt, "RIGHT", -10, 0)
                b:Show()
                prev = b
            end
        end
        RefreshCatToggles()
        -- 3) the search box, pinned to the bottom of the controls column.
        if search then
            search:SetParent(opt); search:ClearAllPoints()
            search:SetPoint("BOTTOMLEFT", opt, "BOTTOMLEFT", 10, 12)
            search:SetPoint("RIGHT", opt, "RIGHT", -10, 0)
            search:Show()
        end

        -- RIGHT (parchment) detailPane — the scrolling collapsible dividend browser.
        scroll:SetParent(det); scroll:ClearAllPoints()
        scroll:SetPoint("TOPLEFT", det, "TOPLEFT", 8, -8)
        scroll:SetPoint("BOTTOMRIGHT", det, "BOTTOMRIGHT", -26, 8)
        scroll:Show()
        -- size the scroll-child to the parchment viewport so rows wrap to the real width,
        -- with a small frame deferral because the pane width isn't valid until laid out.
        local function fitBody()
            local w = (scroll:GetWidth() or 0) - 6
            if w and w > 60 then body:SetWidth(w) end
            Render()
        end
        det:SetScript("OnSizeChanged", function() fitBody() end)
        fitBody()

        self._embedded = true
        _embedded = true
    end
    RequestAll()
    Render()
end

function panel:LoomRestore()
    if _embedded then
        restoreEmbed()
        onParchment = false
        local det = _G.LoomHubContent and _G.LoomHubContent.detailPane
        if det then det:SetScript("OnSizeChanged", nil) end
        if metersLast then meters:SetText(metersLast) end
        Render()
        self._embedded = false
        _embedded = false
    end
    LoomHub_GenericRestore(self)
end

function CoffingQuest_ToggleAttunement() if panel:IsShown() then panel:Hide() else panel:Show() end end
function CoffingQuest_OpenAttunement() if not panel:IsShown() then panel:Show() end end

SLASH_COFFATTUNE1 = "/attune"
SLASH_COFFATTUNE2 = "/attunement"
SlashCmdList["COFFATTUNE"] = CoffingQuest_ToggleAttunement

Render()
DEFAULT_CHAT_FRAME:AddMessage(Color(P.hexGold, "CoffingQuest Item Attunement") .. " loaded \226\128\148 /attune")
