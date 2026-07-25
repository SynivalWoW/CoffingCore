--[[ CQAdmin — ServerInfo.lua
     The MINIMAL, ISOLATED live-data scraper. Self-contained so the rest of CQAdmin
     has NO chat-scrape coupling: it hooks ChatFrame AddMessage narrowly, parses ONLY
     the server-info / ticket / who lines, and writes into its own panels overlaid on
     the matching categories. If a live panel can't render cleanly (e.g. no acct-level
     access for WHO), it shows the action buttons (from Data.lua) plus a small
     'live data: type the command' note rather than faking data.

     Scrape patterns are the AzerothAdmin strings.lua regex (catalog liveData notes):
       SERVER : .server info  -> revision / online / max / uptime / diff / mean / median / percentiles
       TICKET : .ticket list  -> per-ticket rows ; .ticket viewid -> message body
       WHO    : .account onlinelist -> bracketed -[acc][char][ip][map][zone][exp][gm] rows
]]

CQAdmin = CQAdmin or {}
local CQAdmin = CQAdmin

local SI = {}
CQAdmin.ServerInfo = SI

-- live buffers
SI.server  = {}            -- { revision, online, maxonline, uptime, diff, mean, median, pct }
SI.tickets = {}            -- list of { id, char, created, updated }
SI.who     = {}            -- list of { acc, char, ip, map, zone, exp, gm }

-- which scrapes are "armed" (only parse when the GM is on a live tab / just sent a request)
SI.want = { server = false, tickets = false, who = false }

-- ── narrow AddMessage hook ────────────────────────────────────────────────────
-- We hook every ChatFrame's AddMessage but DO NOTHING unless one of the want.*
-- flags is set, and we only ever read (never suppress) the line. Returning nothing
-- lets the original hooked function run normally, so chat is unaffected.
local function Scrape(text)
    if type(text) ~= "string" then return end

    -- ----- SERVER (.server info) -----
    if SI.want.server then
        local s = SI.server
        local rev = text:match("AzerothCore rev%. (%S*)")
        if rev then s.revision = rev end
        local online = text:match("Connected players: (%d+)%. Characters in world:")
        if online then s.online = online end
        local maxc = text:match("Connection peak: (%d+)%.")
        if maxc then s.maxonline = maxc end
        local up = text:match("Server uptime: (.+)")
        if up then s.uptime = up end
        local diff = text:match("Update time diff: (%d+)")
        if diff then s.diff = diff end
        local mean = text:match("|%- Mean: (%d+)")
        if mean then s.mean = mean end
        local median = text:match("|%- Median: (%d+)")
        if median then s.median = median end
        local p95, p99, pmax = text:match("|%- Percentiles %(95, 99, max%): (%d+)ms, (%d+)ms, (%d+)ms")
        if p95 then s.pct = p95 .. " / " .. p99 .. " / " .. pmax end
        if rev or online or up or diff or mean then SI:RefreshServerPanel() end
    end

    -- ----- TICKETS (.ticket list / viewid) -----
    if SI.want.tickets then
        local id, char, created, updated =
            text:match(".+Ticket.-:(.*)Created by.-:|cff00ccff (.*)|r.+Created.-:(.*)Last change.-:(.*)")
        if id then
            table.insert(SI.tickets, {
                id = strtrim(id), char = strtrim(char),
                created = strtrim(created), updated = strtrim(updated),
            })
            SI:RefreshTicketPanel()
        end
        local body = text:match("Ticket Message.-:.-%[(.*).-%]")
        if body then
            SI.lastTicketBody = body
            SI:RefreshTicketPanel()
        end
    end

    -- ----- WHO (.account onlinelist) -----
    if SI.want.who then
        local acc, char, ip, map, zone, exp, gm =
            text:match("%-%[(.-)%]%[(.-)%]%[(.-)%]%[(.-)%]%[(.-)%]%[(.-)%]%[(.-)%]")
        if acc and acc ~= "" then
            acc = acc:gsub(" ", "")
            if acc ~= "Account" and acc ~= "" then   -- skip header row
                table.insert(SI.who, {
                    acc = acc, char = (char or ""):gsub(" ", ""),
                    ip = (ip or ""):gsub(" ", ""), map = strtrim(map or ""),
                    zone = strtrim(zone or ""), exp = strtrim(exp or ""),
                    gm = strtrim((gm or ""):gsub("%]%-", "")),
                })
                SI:RefreshWhoPanel()
            end
        end
    end
end

local function InstallHooks()
    if SI._hooked then return end
    SI._hooked = true
    for i = 1, NUM_CHAT_WINDOWS do
        local cf = _G["ChatFrame" .. i]
        if cf and cf.AddMessage and not cf._cqadminHooked then
            cf._cqadminHooked = true
            hooksecurefunc(cf, "AddMessage", function(_, msg) Scrape(msg) end)
        end
    end
end

-- ── live panels (overlaid on the Content scroll child per category) ───────────
-- Each panel is a lightweight Frame parented to the ScrollChild; it is created
-- lazily, shown only on its tab, and either fills with scraped data or shows the
-- 'type the command' note. The action buttons themselves come from Data.lua via
-- the normal renderer; these panels are an ADDITIONAL read-only block at the top.

local function MakePanel(name, noteText)
    local p = CreateFrame("Frame", nil, UIParent)
    p:SetSize(560, 120)
    p:Hide()
    local bg = p:CreateTexture(nil, "BACKGROUND"); bg:SetAllPoints(p)
    bg:SetTexture(0, 0, 0, 0.5)
    local fs = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("TOPLEFT", 8, -8); fs:SetPoint("RIGHT", -8, 0)
    fs:SetJustifyH("LEFT"); fs:SetJustifyV("TOP")
    fs:SetText(noteText or "")
    p._text = fs
    p._note = noteText
    return p
end

function SI:RefreshServerPanel()
    local p = self.serverPanel; if not p then return end
    local s = self.server
    if not (s.revision or s.online or s.uptime) then
        p._text:SetText("|cffd4af37Server Info|r\n\n|cff888888live data: click 'Server Info' (or type .server info) to populate.|r")
        return
    end
    p._text:SetText(table.concat({
        "|cffd4af37Server Info|r",
        "Revision:  |cff8fd5ff" .. (s.revision or "-") .. "|r",
        "Players Online:  |cff8fd5ff" .. (s.online or "-") .. "|r",
        "Maximum Online:  |cff8fd5ff" .. (s.maxonline or "-") .. "|r",
        "Uptime:  |cff8fd5ff" .. (s.uptime or "-") .. "|r",
        "Update diff:  |cff8fd5ff" .. (s.diff or "-") .. " ms|r",
        "Mean / Median:  |cff8fd5ff" .. (s.mean or "-") .. " / " .. (s.median or "-") .. " ms|r",
        "Percentiles (95/99/max):  |cff8fd5ff" .. (s.pct or "-") .. "|r",
    }, "\n"))
end

function SI:RefreshTicketPanel()
    local p = self.ticketPanel; if not p then return end
    if #self.tickets == 0 then
        p._text:SetText("|cffd4af37Ticket Queue|r\n\n|cff888888live data: click 'Load All' (or type .ticket list) to populate.|r")
        return
    end
    local lines = { "|cffd4af37Ticket Queue|r  (" .. #self.tickets .. ")" }
    for i, t in ipairs(self.tickets) do
        if i > 12 then table.insert(lines, "  ... (" .. (#self.tickets - 12) .. " more)"); break end
        table.insert(lines, "|cff8fd5ff#" .. (t.id or "?") .. "|r  " .. (t.char or "?") .. "  |cff888888" .. (t.updated or "") .. "|r")
    end
    if self.lastTicketBody then
        table.insert(lines, "\n|cffd4af37Last opened:|r " .. self.lastTicketBody)
    end
    p._text:SetText(table.concat(lines, "\n"))
end

function SI:RefreshWhoPanel()
    local p = self.whoPanel; if not p then return end
    if #self.who == 0 then
        p._text:SetText("|cffd4af37Online Players|r\n\n|cff888888live data: click 'Refresh' (or type .account onlinelist) to populate.\n(Requires account-level access; may stay empty without it.)|r")
        return
    end
    local lines = { "|cffd4af37Online Players|r  (" .. #self.who .. ")" }
    for i, w in ipairs(self.who) do
        if i > 12 then table.insert(lines, "  ... (" .. (#self.who - 12) .. " more)"); break end
        table.insert(lines, "|cff8fd5ff" .. (w.char or "?") .. "|r  " .. (w.zone or "") ..
            (w.gm ~= "0" and w.gm ~= "" and ("  |cffff5555[GM " .. w.gm .. "]|r") or ""))
    end
    p._text:SetText(table.concat(lines, "\n"))
end

-- ── tab hook: arm/disarm scraping + place the live panel on the active tab ─────
-- Render:ShowCategory calls CQAdmin:OnCategoryShown(id) at the end; we use that as
-- the single integration point so the rest of CQAdmin stays scrape-free.
function CQAdmin:OnCategoryShown(id)
    local si = self.ServerInfo
    si.want.server  = (id == "server")
    si.want.tickets = (id == "ticket")
    si.want.who     = (id == "accounts")   -- the WHO list lives on Accounts & Moderation now

    -- lazily build + position the read-only live panel for this tab, anchored at
    -- the very top of the scroll child, pushing the rendered grid down a bit.
    local child = self.ScrollChild
    if not child then return end

    -- hide all live panels first
    for _, key in ipairs({ "serverPanel", "ticketPanel", "whoPanel" }) do
        if si[key] then si[key]:Hide() end
    end

    local function place(panel)
        panel:SetParent(child)
        panel:ClearAllPoints()
        panel:SetPoint("TOPLEFT", child, "TOPLEFT", 12, -12)
        panel:SetPoint("RIGHT", child, "RIGHT", -12, 0)
        panel:Show()
    end

    if id == "server" then
        si.serverPanel = si.serverPanel or MakePanel("server")
        place(si.serverPanel)
        si:RefreshServerPanel()
        if CQAdmin:IsGM() then CQAdmin:Send(".server info") end    -- auto-request on open (GM only; no chat side-effect for non-GM force-open)
    elseif id == "ticket" then
        si.ticketPanel = si.ticketPanel or MakePanel("ticket")
        place(si.ticketPanel)
        si:RefreshTicketPanel()
    elseif id == "accounts" then
        si.whoPanel = si.whoPanel or MakePanel("who")
        place(si.whoPanel)
        si:RefreshWhoPanel()
    end
end

-- ── install the hooks once the player is in world ─────────────────────────────
local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function()
    InstallHooks()
end)
