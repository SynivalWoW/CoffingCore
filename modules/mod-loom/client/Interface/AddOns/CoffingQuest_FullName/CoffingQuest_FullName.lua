--[[ CoffingQuest — Full Name (/fullname)

     RPHeaven-style full character name (First / Middle / Last). RPHeaven took the
     entry on a website that no longer exists; CoffingQuest takes it right here.
     The server (LoomFullNames.cpp) stores it in loom_full_names and exports the
     char-select glue cache (fullnames_cache.lua) that CharacterSelect.lua reads,
     so the name you save here shows up under your character at CHARACTER SELECT
     (within ~5s of saving, next glue-cache distribution permitting).

     Wire (LoomComm.h CS 2940-2941 / SS 2940-2941):
       CS 2940 GET  ""                        (own record; "<charName>" also supported)
       CS 2941 SET  "<first>|<middle>|<last>" (middle may be empty)
       SS 2940      "<charName>|<first>|<middle>|<last>" (all-empty = no record)
       SS 2941      "1,<msg>" | "0,<msg>"     (status toast)
     Validation (server-authoritative, mirrored here for instant feedback):
     First + Last required, Middle optional; each part 1-15 letters, ' - allowed.
     3.3.5-safe: no C_Timer/SetShown; follows CoffingQuest_Changelog's structure. ]]

if not LoomNet or not LoomPanel then
    if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("|cffff5555CoffingQuest Full Name|r requires !LoomShim.") end
    return
end
local send, on = LoomNet.send, LoomNet.on
if RegisterAddonMessagePrefix then pcall(RegisterAddonMessagePrefix, "AAM0x9") end

local CS_GET, CS_SET, SS_NAME, SS_RESULT = 2940, 2941, 2940, 2941
local P = LoomCQ or { hexGold = "ffc94a", hexFrost = "4cc2ff", hexMuted = "7a7280" }
local function Color(hex, txt) return "|cff" .. hex .. txt .. "|r" end

-- client-side mirror of the server's validation (instant feedback only; the
-- server re-validates authoritatively)
local function PartOk(s, required)
    if not s or s == "" then return not required end
    if string.len(s) > 15 then return false end
    return string.match(s, "^[A-Za-z'%-]+$") ~= nil
end

local function Compose(first, middle, last)
    if not first or first == "" or not last or last == "" then return nil end
    if middle and middle ~= "" then return first .. " '" .. middle .. "' " .. last end
    return first .. " " .. last
end

local requested = false

local panel = LoomPanel.Create({ name = "LoomFullNameFrame", title = "Full Name", width = 300, height = 300 })
local content = panel:GetContent()

local intro = content:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
intro:SetPoint("TOPLEFT", content, "TOPLEFT", 10, -8)
intro:SetPoint("TOPRIGHT", content, "TOPRIGHT", -10, -8)
intro:SetJustifyH("LEFT"); intro:SetWordWrap(true)
intro:SetTextColor(0.85, 0.85, 0.85)
intro:SetText("Your character's full roleplay name, shown at character select.")

-- three labeled editboxes: First / Middle (optional) / Last
local boxes = {}
local function MakeRow(key, label, anchorTo, required)
    local lbl = content:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    lbl:SetPoint("TOPLEFT", anchorTo, "BOTTOMLEFT", 0, -12)
    lbl:SetText(label .. (required and "" or Color(P.hexMuted, "  (optional)")))
    local box = CreateFrame("EditBox", "LoomFullNameBox" .. key, content, "InputBoxTemplate")
    box:SetSize(180, 20)
    box:SetPoint("TOPLEFT", lbl, "BOTTOMLEFT", 6, -2)
    box:SetAutoFocus(false)
    box:SetMaxLetters(15)
    box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    boxes[key] = box
    return lbl, box
end
local _, firstBox  = MakeRow("First",  "First name",  intro,     true)
local _, middleBox = MakeRow("Middle", "Middle name", firstBox,  false)
local _, lastBox   = MakeRow("Last",   "Last name",   middleBox, true)

local status = content:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
status:SetPoint("BOTTOMLEFT", content, "BOTTOMLEFT", 10, 10)
status:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", -10, 10)
status:SetJustifyH("LEFT"); status:SetWordWrap(true)
local function SetStatus(txt, ok)
    if ok == false then status:SetText(Color("ff5555", txt))
    elseif ok == true then status:SetText(Color("55ff55", txt))
    else status:SetText(Color(P.hexMuted, txt)) end
end
SetStatus("Loading your saved name...")

local saveBtn = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
saveBtn:SetSize(90, 22)
saveBtn:SetPoint("TOPLEFT", lastBox, "BOTTOMLEFT", -6, -10)
saveBtn:SetText("Save")
saveBtn:SetScript("OnClick", function()
    local first  = firstBox:GetText() or ""
    local middle = middleBox:GetText() or ""
    local last   = lastBox:GetText() or ""
    if not (PartOk(first, true) and PartOk(middle, false) and PartOk(last, true)) then
        SetStatus("First and Last are required; each part 1-15 letters (' and - allowed).", false)
        return
    end
    SetStatus("Saving...")
    send(CS_SET, first .. "|" .. middle .. "|" .. last)
end)

-- SS 2940: prefill from the stored record (only when it's OUR record — the
-- same opcode also answers by-name lookups for the phase-2 tooltip path)
on(SS_NAME, function(body)
    local charName, first, middle, last = string.match(body or "", "^([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    if not charName or charName ~= UnitName("player") then return end
    firstBox:SetText(first or "")
    middleBox:SetText(middle or "")
    lastBox:SetText(last or "")
    local full = Compose(first, middle, last)
    if full then
        SetStatus("Current: " .. Color(P.hexGold, full))
    else
        SetStatus("No full name saved yet.")
    end
end)

-- SS 2941: save result toast
on(SS_RESULT, function(body)
    local ok, msg = string.match(body or "", "^([01]),(.*)$")
    if not ok then return end
    SetStatus(msg or "", ok == "1")
end)

-- request the stored record once on first open (server re-pushes after saves)
panel:HookScript("OnShow", function()
    if not requested then
        requested = true
        send(CS_GET, "")
    end
end)

-- ── Loom Hub embedding (2026-07-05) ──────────────────────────────────────────
-- The Hub calls frame:LoomEmbed(host)/LoomRestore() (frame == this panel, resolved
-- by its global name LoomFullNameFrame). We reparent the panel's `content` (which
-- already holds every wired widget) to fill the Hub content host with its own solid
-- background, so the whole form renders cleanly over the two-pane split. Restoring
-- puts content back on the standalone panel for /fullname use.
local _contentPoints
function panel:LoomEmbed(host)
    if not host then return end
    if not _contentPoints then
        _contentPoints = {}
        for i = 1, content:GetNumPoints() do _contentPoints[i] = { content:GetPoint(i) } end
    end
    if not content._loomBg then
        local bg = content:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints(content); bg:SetTexture(0.05, 0.055, 0.08, 0.95)
        content._loomBg = bg
    end
    content._loomBg:Show()
    content:SetParent(host)
    content:ClearAllPoints()
    content:SetPoint("TOPLEFT", host, "TOPLEFT", 6, -6)
    content:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", -6, 6)
    if content.SetFrameLevel then content:SetFrameLevel((host:GetFrameLevel() or 0) + 30) end
    content:Show()
    if not requested then requested = true; send(CS_GET, "") end
end

function panel:LoomRestore()
    if content._loomBg then content._loomBg:Hide() end
    content:SetParent(panel)
    content:ClearAllPoints()
    if _contentPoints and _contentPoints[1] then
        for _, p in ipairs(_contentPoints) do content:SetPoint(unpack(p)) end
    else
        content:SetPoint("TOPLEFT"); content:SetPoint("BOTTOMRIGHT")
    end
end

function CoffingQuest_ToggleFullName() if panel:IsShown() then panel:Hide() else panel:Show() end end

SLASH_COFFFULLNAME1 = "/fullname"
SLASH_COFFFULLNAME2 = "/fullnames"
SlashCmdList["COFFFULLNAME"] = CoffingQuest_ToggleFullName

DEFAULT_CHAT_FRAME:AddMessage(Color(P.hexGold, "CoffingQuest Full Name") .. " loaded \226\128\148 /fullname")
