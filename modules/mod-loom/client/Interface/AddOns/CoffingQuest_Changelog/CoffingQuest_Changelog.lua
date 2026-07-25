--[[ CoffingQuest — Changelog ("Updates" panel)

     The Synastria in-game changelog, rebuilt on LoomPanel: a plain dark scroll frame
     titled "Updates" listing dated release entries with "+ bullet" body lines. The
     server (LoomChangelog.cpp) reads the loom_changelog world table and pushes the
     visible entries newest-first. Requested once on first open, cached for the session.

     Wire (LoomComm.h CS 69 / SS 119):
       CS 69  REQUEST ""            (all entries; "<sinceId>" also supported server-side)
       SS 119 REPLY   newline-joined lines, newest entry first:
                        E|<id>|<yyyy-mm-dd>   starts an entry
                        B|<body line>         one body line of that entry
              (big replies are chunked by the transport; LoomNet reassembles)
     3.3.5-safe: no SetShown/C_Timer; UIPanelScrollFrame + word-wrapped FontStrings
     sized via the OnUpdate fit-pending trick (mirrors CoffingQuest_LootDB's detail pane). ]]

if not LoomNet or not LoomPanel then
    if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("|cffff5555CoffingQuest Changelog|r requires !LoomShim.") end
    return
end
local send, on = LoomNet.send, LoomNet.on
if RegisterAddonMessagePrefix then pcall(RegisterAddonMessagePrefix, "AAM0x9") end

local CS_CHANGELOG, SS_CHANGELOG = 69, 119
local P = LoomCQ or { hexGold = "ffc94a", hexFrost = "4cc2ff", hexMuted = "7a7280" }
local function Color(hex, txt) return "|cff" .. hex .. txt .. "|r" end

local MONTHS = { "January", "February", "March", "April", "May", "June",
                 "July", "August", "September", "October", "November", "December" }
local function PrettyDate(iso)
    local y, m, d = string.match(iso or "", "^(%d+)-(%d+)-(%d+)$")
    if not y then return iso or "" end
    return (MONTHS[tonumber(m)] or m) .. " " .. tonumber(d) .. ", " .. y
end

local entries   = {}       -- { {id, date, body}, ... } newest first (session cache)
local requested = false
local received  = false

local panel = LoomPanel.Create({ name = "LoomChangelogFrame", title = "Updates", width = 520, height = 520 })
local content = panel:GetContent()

local status = content:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
status:SetPoint("TOP", content, "TOP", 0, -4)
status:SetText(Color(P.hexMuted, "Open to load the latest updates."))

local PAD = 6
local scroll = CreateFrame("ScrollFrame", "LoomChangelogScroll", content, "UIPanelScrollFrameTemplate")
scroll:SetPoint("TOPLEFT", content, "TOPLEFT", PAD, -20)
scroll:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", -26, PAD)
local list = CreateFrame("Frame", nil, scroll)
list:SetSize(1, 1)
scroll:SetScrollChild(list)

local function listWidth()
    local w = list:GetWidth()
    if not w or w < 1 then w = scroll:GetWidth() or 440 end
    return math.max(w, 1)
end

-- widget pool: one { date, body } FontString pair per entry, reused across refreshes
local blocks = {}
local function GetBlock(i)
    local b = blocks[i]
    if not b then
        b = {}
        b.date = list:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        b.date:SetJustifyH("LEFT")
        b.date:SetTextColor(1.0, 0.79, 0.29)                 -- gold-ish date header
        b.body = list:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        b.body:SetJustifyH("LEFT"); b.body:SetWordWrap(true)
        b.body:SetTextColor(0.85, 0.85, 0.85)
        b.body:SetSpacing(2)
        blocks[i] = b
    end
    return b
end

-- Body lines render verbatim; section header lines (ending with ':') get a frost
-- tint inline so they stand apart from the light-gray "+" bullet lines.
local function DecorateBody(body)
    local out = {}
    for line in string.gmatch(body or "", "([^\n]*)\n?") do
        if line ~= "" then
            if string.match(line, ":%s*$") and not string.match(line, "^%+") then
                out[#out + 1] = Color(P.hexFrost, line)
            else
                out[#out + 1] = line
            end
        elseif #out > 0 then
            out[#out + 1] = ""                               -- keep paragraph gaps
        end
    end
    -- trim trailing blank lines
    while #out > 0 and out[#out] == "" do table.remove(out) end
    return table.concat(out, "\n")
end

-- stack the blocks and grow the scroll child to fit (GetTop/GetBottom are only
-- valid after layout, so the height fit runs on the next OnUpdate tick)
local function fitListHeight()
    local top = list:GetTop()
    local h = 1
    for i = 1, #entries do
        local b = blocks[i]
        if b and b.body:IsShown() then
            local bottom = b.body:GetBottom()
            if top and bottom then h = math.max(h, (top - bottom) + 12) end
        end
    end
    list:SetHeight(math.max(h, 1))
end
list:SetScript("OnUpdate", function(self)
    if self._fitPending then self._fitPending = nil; fitListHeight() end
end)

local function Refresh()
    local w = listWidth()
    local prev
    for i, e in ipairs(entries) do
        local b = GetBlock(i)
        b.date:ClearAllPoints()
        if prev then b.date:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -18)
        else b.date:SetPoint("TOPLEFT", list, "TOPLEFT", 0, 0) end
        b.date:SetWidth(w)
        b.date:SetText(PrettyDate(e.date))
        b.body:ClearAllPoints()
        b.body:SetPoint("TOPLEFT", b.date, "BOTTOMLEFT", 0, -6)
        b.body:SetWidth(w)
        b.body:SetText(DecorateBody(e.body))
        b.date:Show(); b.body:Show()
        prev = b.body
    end
    for i = #entries + 1, #blocks do blocks[i].date:Hide(); blocks[i].body:Hide() end
    if received then
        status:SetText(#entries > 0 and Color(P.hexMuted, #entries .. " update entr" .. (#entries == 1 and "y" or "ies") .. ".")
                                    or  Color(P.hexMuted, "No updates posted yet."))
    end
    list._fitPending = true
end

scroll:SetScript("OnSizeChanged", function(self, w)
    if w and w > 1 then list:SetWidth(w) end
    Refresh()
end)
if scroll:GetWidth() and scroll:GetWidth() > 1 then list:SetWidth(scroll:GetWidth()) end

-- SS 119: rebuild the session cache from the line protocol (newest-first from the server)
on(SS_CHANGELOG, function(body)
    received = true
    entries = {}
    local cur
    for line in string.gmatch(body or "", "([^\n]+)") do
        local id, date = string.match(line, "^E|(%d+)|(%S+)")
        if id then
            cur = { id = tonumber(id), date = date, body = "" }
            entries[#entries + 1] = cur
        elseif cur then
            local text = string.match(line, "^B|(.*)$")
            if text then cur.body = (cur.body == "" and text) or (cur.body .. "\n" .. text) end
        end
    end
    Refresh()
end)

-- request once on first open; the reply is cached for the session
panel:HookScript("OnShow", function()
    if not requested then
        requested = true
        status:SetText(Color(P.hexMuted, "Requesting updates from the server..."))
        send(CS_CHANGELOG, "")
    end
end)

function CoffingQuest_ToggleChangelog() if panel:IsShown() then panel:Hide() else panel:Show() end end
function CoffingQuest_OpenChangelog() if not panel:IsShown() then panel:Show() end end

SLASH_COFFCHANGELOG1 = "/changelog"
SLASH_COFFCHANGELOG2 = "/updates"
SlashCmdList["COFFCHANGELOG"] = CoffingQuest_ToggleChangelog

DEFAULT_CHAT_FRAME:AddMessage(Color(P.hexGold, "CoffingQuest Changelog") .. " loaded \226\128\148 /changelog")
