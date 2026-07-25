--[[ CQAdmin — CoffingQuest GM command console
     A clean, data-driven, CQ-skinned remake of AzerothAdmin (3.3.5a).

     Dispatch model (reused from AzerothAdmin, AzerothAdmin.lua:1099):
       every GM action is one line -> SendChatMessage(".cmd args", "SAY", nil, nil)
       the server's dot-command parser executes it and authorizes it server-side.

     This file owns: the addon table + namespace, the SavedVariables/style
     (CQ gold/frost palette) defaults, CQAdmin:Send + CQAdmin:Log (in-UI audit),
     the CHAT_MSG_SYSTEM return-capture (~3s per dispatch, OnUpdate-driven - no
     C_Timer in 3.3.5), the suppress-echo chat filter, the target-aware confirm
     popup for destructive commands, the SOFT GM-gate, the /cqadmin slash, the
     first-open splash mount, UISpecialFrames registration, and (0.2.1) the
     [Learn]/[Unlearn] links appended to .lookup spell results + the SetItemRef
     hook that dispatches them.

     Load order (CQAdmin.toc):
       CQAdmin.lua -> Data.lua -> Render.lua -> ParamForm.lua -> Frame.xml
       -> Splash.lua -> ServerInfo.lua
]]

CQAdmin = CQAdmin or {}
local CQAdmin = CQAdmin

-- ── version / constants ───────────────────────────────────────────────────────
CQAdmin.VERSION  = "0.2.1"
CQAdmin.MORPHEUS = "Interface\\AddOns\\CQAdmin\\fonts\\morpheus.ttf"

-- ── CQ gold / frost palette (design doc §2) ───────────────────────────────────
-- Stored as SavedVariables style.color defaults so the whole look is one edit.
-- {r, g, b, a}
local DEFAULT_COLORS = {
    gold      = { 0.83, 0.69, 0.32, 1.00 },  -- titles, headers, selected tab, hover edge
    frost     = { 0.45, 0.78, 0.92, 1.00 },  -- accents, links, slider fills
    frostDeep = { 0.12, 0.20, 0.28, 1.00 },  -- button base fill
    bg        = { 0.05, 0.06, 0.09, 0.92 },  -- window backdrop
    bgPanel   = { 0.08, 0.10, 0.14, 0.85 },  -- content / sidebar panels
    textDim   = { 0.70, 0.74, 0.80, 1.00 },  -- body text
}

-- ── SavedVariables defaults ───────────────────────────────────────────────────
local function ApplyDefaults(dst, src)
    for k, v in pairs(src) do
        if type(v) == "table" then
            if type(dst[k]) ~= "table" then dst[k] = {} end
            ApplyDefaults(dst[k], v)
        elseif dst[k] == nil then
            dst[k] = v
        end
    end
end

function CQAdmin:InitDB()
    CQAdminDB = CQAdminDB or {}
    ApplyDefaults(CQAdminDB, {
        style       = { color = DEFAULT_COLORS },
        splashShown = false,   -- per-account: splash plays once per session anyway (see ShowMainWindow)
        log         = {},      -- last-N audit lines persisted across sessions
        ui          = {
            logOpen      = false,  -- full audit panel open-state (persists; task E)
            suppressEcho = false,  -- hide captured system returns from chat (task D)
        },
    })
    self.db = CQAdminDB
end

-- color accessor: returns r,g,b,a (multi-return) for a palette token
function CQAdmin:Color(token)
    local c = (self.db and self.db.style and self.db.style.color and self.db.style.color[token])
              or DEFAULT_COLORS[token] or DEFAULT_COLORS.textDim
    return c[1], c[2], c[3], c[4] or 1
end

-- ── in-UI audit log (ported from AzerothAdmin:LogAction) ──────────────────────
-- Mirrors every dispatched command to the bottom LogStrip ScrollingMessageFrame
-- and persists the last lines into SavedVariables.
local function LogRaw(entry, tail)
    if CQAdmin.LogFrame then
        CQAdmin.LogFrame:AddMessage(entry)
    end
    if CQAdmin.LogStripText and tail then
        CQAdmin.LogStripText:SetText(tail)
    end
    if CQAdmin.db then
        CQAdmin.db.log = CQAdmin.db.log or {}
        table.insert(CQAdmin.db.log, entry)
        while #CQAdmin.db.log > 200 do table.remove(CQAdmin.db.log, 1) end
    end
end

function CQAdmin:Log(line)
    if not line then return end
    local stamp = date("%H:%M:%S")
    LogRaw("|cff999999[" .. stamp .. "]|r " .. line, line)
end

-- ── CHAT_MSG_SYSTEM return capture (task D) ───────────────────────────────────
-- After ANY dispatch, system messages are captured for ~3s (OnUpdate elapsed
-- accumulation; the frame is Show()n to run and Hide()n to stop - no C_Timer in
-- 3.3.5) and mirrored into the LogStrip tagged with the command that caused
-- them. With ui.suppressEcho, those lines are ALSO hidden from the chat frame
-- for the capture window (they still land in the log).
local CAPTURE_SECS  = 3.0
local CAPTURE_LIMIT = 30       -- cap runaway multi-line returns (.commands etc)

local capture = CreateFrame("Frame")
capture:Hide()
capture._active = false
capture:RegisterEvent("CHAT_MSG_SYSTEM")
capture:SetScript("OnEvent", function(self, event, msg)
    if not self._active or type(msg) ~= "string" or msg == "" then return end
    self._count = (self._count or 0) + 1
    if self._count == CAPTURE_LIMIT then
        LogRaw("|cff5f9fbf  <" .. (self._tag or "?") .. ">|r |cff7a8794(further response lines not logged)|r")
        return
    elseif self._count > CAPTURE_LIMIT then
        return
    end
    LogRaw("|cff5f9fbf  <" .. (self._tag or "?") .. ">|r |cffbfcbd6" .. msg .. "|r", msg)
end)
capture:SetScript("OnUpdate", function(self, elapsed)
    self._t = (self._t or 0) + (elapsed or 0)
    if self._t >= CAPTURE_SECS then
        self._active = false
        self:Hide()               -- stops OnUpdate
    end
end)

function CQAdmin:StartCapture(cmd)
    -- tag = the command verb (first two words, dot stripped) so log lines read
    -- like:  <tele name> There is no such teleport location.
    local tag = cmd:gsub("^%.", "")
    local a, b = tag:match("^(%S+)%s*(%S*)")
    tag = b ~= "" and (a .. " " .. b) or (a or tag)
    capture._tag    = tag
    capture._t      = 0
    capture._count  = 0
    capture._active = true
    capture:Show()                -- starts OnUpdate
end

function CQAdmin:IsCapturing()
    return capture._active
end

-- suppress-echo: while a capture window is open (and the option is on), hide the
-- system returns from the chat frame - the log has them. Registered once here;
-- returning true from a chat filter blocks the line (3.3.5 API).
if ChatFrame_AddMessageEventFilter then
    ChatFrame_AddMessageEventFilter("CHAT_MSG_SYSTEM", function()
        if capture._active and CQAdmin.db and CQAdmin.db.ui and CQAdmin.db.ui.suppressEcho then
            return true
        end
    end)
end

-- ── command dispatch (ported from AzerothAdmin:ChatMsg) ───────────────────────
-- The single transport. Server authorizes every command; this is just the relay
-- plus the in-UI audit log + the ~3s return capture. Parameter assembly happens
-- BEFORE this point (ParamForm.BuildCommandString) - Send always gets the final
-- string.
function CQAdmin:Send(cmd)
    if not cmd or cmd == "" then return end
    SendChatMessage(cmd, "SAY", nil, nil)
    self:Log(cmd)
    self:StartCapture(cmd)
end

-- ── [Learn]/[Unlearn] links on .lookup spell results (0.2.1) ──────────────────
-- For confirmed GMs (the same SOFT GM signal that gates the window auto-open -
-- CQAdmin:IsGM below; resolved at event time, so definition order is fine),
-- EVERY CHAT_MSG_SYSTEM line carrying a native |Hspell:ID| link gains two
-- custom hyperlinks:
--   [Learn] -> ".learn ID"    [Unlearn] -> ".unlearn ID"
-- .lookup spell results are system lines, so this covers lookups typed manually
-- in chat as well as ones dispatched from the CQAdmin window. Ordinary players
-- fail the GM gate and never see the buttons on stray spell-link system lines
-- (and the server authorizes every command regardless). The native |Hspell|
-- link itself is NOT touched: left-clicking it shows the normal spell tooltip
-- (default client behavior - the old AzerothAdmin addon globally replaced
-- SetItemRef and hijacked that click into ".learn"; it has been retired).
local function AppendLearnLinks(msg)
    if type(msg) ~= "string" or not msg:find("|Hspell:", 1, true) then return nil end
    if msg:find("|Hcqadmin:", 1, true) then return nil end  -- already decorated
    local out, n = msg:gsub("(|Hspell:(%d+)|h%[.-%]|h)", function(whole, id)
        return whole
            .. " |cff40c040|Hcqadmin:learn:" .. id .. "|h[Learn]|h|r"
            .. " |cffc04040|Hcqadmin:unlearn:" .. id .. "|h[Unlearn]|h|r"
    end)
    if n > 0 then return out end
end

-- Stock 3.3.5 FrameXML calls chat filters as (event, msg, ...); some patched
-- FrameXMLs (4.1-style, e.g. Ascension's) pass the chat frame first as
-- (frame, event, msg, ...). Detect by first-arg type so both work. Returning
-- false + new args replaces the message (3.3.5 filter contract).
local function LookupLinkFilter(a, b, c, ...)
    if not CQAdmin:IsGM() then return end
    if type(a) == "table" then
        local new = AppendLearnLinks(c)          -- (frame, event, msg, ...)
        if new then return false, new, ... end
    else
        local new = AppendLearnLinks(b)          -- (event, msg, ...)
        if new then return false, new, c, ... end
    end
end
if ChatFrame_AddMessageEventFilter then
    ChatFrame_AddMessageEventFilter("CHAT_MSG_SYSTEM", LookupLinkFilter)
end

-- SetItemRef hook (3.3.5 signature: link, text, button): dispatch our
-- "cqadmin:verb:id" links through CQAdmin:Send (audit log + capture included)
-- and swallow them; every other link falls through to the original handler
-- untouched. The original is captured once, so there is no recursion.
local Orig_SetItemRef = SetItemRef
function SetItemRef(link, text, button)
    if type(link) == "string" then
        local verb, id = link:match("^cqadmin:(%l+):(%d+)$")
        if verb == "learn" then
            CQAdmin:Send(".learn " .. id)
            return
        elseif verb == "unlearn" then
            CQAdmin:Send(".unlearn " .. id)
            return
        end
    end
    return Orig_SetItemRef(link, text, button)
end

-- ── SOFT GM-gate ──────────────────────────────────────────────────────────────
-- The window auto-shows / fires its launcher ONLY for confirmed GMs. We reuse the
-- existing in-codebase GM signal pushed by the server via SS.SEND_DEV_STATUS and
-- cached by the Loom addon as ProjectEbonhold.IsDevAccount (utils.IsDevRealm()
-- wraps it). If Loom is absent, IsGM() is false and the window stays hidden until
-- /cqadmin is typed. We NEVER hard-block: the slash always opens the window so a
-- GM can force it, and the server still authorizes every command regardless.
function CQAdmin:IsGM()
    -- Preferred: the Loom addon's cached server GM push.
    if type(ProjectEbonhold) == "table" and ProjectEbonhold.IsDevAccount == true then
        return true
    end
    -- Same signal via the utils wrapper, in case the table read is shadowed.
    if type(utils) == "table" and type(utils.IsDevRealm) == "function" then
        local ok, res = pcall(utils.IsDevRealm)
        if ok and res == true then return true end
    end
    return false
end

-- ── confirm-popup for destructive commands (task C) ───────────────────────────
-- Any destructive dispatch routes through this StaticPopup, which shows the
-- EXACT final command string (params already assembled) plus the current target,
-- so there is no ambiguity about what is about to fire and at whom.
StaticPopupDialogs["CQADMIN_CONFIRM"] = {
    text = "|cffff5555Destructive command|r\n\nWill send exactly:\n|cff73c7ea%s|r\n\nCurrent target: |cffd4af37%s|r",
    button1 = ACCEPT or "Run",
    button2 = CANCEL or "Cancel",
    OnAccept = function(self, data)
        if data and data.send then CQAdmin:Send(data.send) end
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    showAlert = true,
    preferredIndex = 3,  -- avoid taint of the default index in 3.3.5
}

-- label = display label (logged), sendStr = the fully-resolved command to fire
function CQAdmin:ConfirmSend(label, sendStr)
    local target = UnitExists("target") and (UnitName("target") or "(unknown)") or "(none)"
    StaticPopup_Show("CQADMIN_CONFIRM", sendStr, target, { send = sendStr })
end

-- ── main window show/hide ─────────────────────────────────────────────────────
-- forced=true means the user typed /cqadmin (always allowed). Otherwise this is a
-- gated auto-open and only proceeds for confirmed GMs.
function CQAdmin:ShowMainWindow(forced)
    if not self.Frame then return end
    if not forced and not self:IsGM() then return end

    self.Frame:Show()

    -- First GM open of the session -> play the 3-logo splash (Splash.lua mounts it).
    if not self._splashShownThisSession and self.ShowSplash then
        self._splashShownThisSession = true
        self:ShowSplash()
    end

    -- Open the default category (CQ-Admins is pinned first).
    if self.ShowCategory and not self._categoryShown then
        self._categoryShown = true
        self:ShowCategory(self.defaultCategory or "cqadmins")
    end
end

function CQAdmin:ToggleMainWindow(forced)
    if self.Frame and self.Frame:IsShown() then
        if self.CloseParamForm then self:CloseParamForm() end
        self.Frame:Hide()
    else
        self:ShowMainWindow(forced)
    end
end

-- ── /cqadmin slash (ALWAYS opens, even for non-GMs) ───────────────────────────
SLASH_CQADMIN1 = "/cqadmin"
SLASH_CQADMIN2 = "/cqa"
SlashCmdList["CQADMIN"] = function(msg)
    msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if msg == "hide" or msg == "close" then
        if CQAdmin.CloseParamForm then CQAdmin:CloseParamForm() end
        if CQAdmin.Frame then CQAdmin.Frame:Hide() end
    elseif msg == "log" then
        if CQAdmin.ToggleLog then CQAdmin:ToggleLog() end
    else
        CQAdmin:ToggleMainWindow(true)   -- forced=true: slash bypasses the GM-gate
    end
end

-- ── login / init driver ───────────────────────────────────────────────────────
local boot = CreateFrame("Frame")
boot:RegisterEvent("ADDON_LOADED")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and arg1 == "CQAdmin" then
        CQAdmin:InitDB()
        -- Frame.xml's OnLoad registers CQAdminFrame in UISpecialFrames and stores
        -- CQAdmin.Frame; Render builds the sidebar/content once the frame exists.
    elseif event == "PLAYER_LOGIN" then
        -- Build the UI once (Render is loaded by now).
        if CQAdmin.BuildUI then CQAdmin:BuildUI() end

        -- Soft GM-gate: auto-open ONLY for confirmed GMs. The server's
        -- SEND_DEV_STATUS push may arrive slightly after login, so poll briefly.
        local tries, ticker = 0, CreateFrame("Frame")
        ticker:SetScript("OnUpdate", function(self, elapsed)
            self._acc = (self._acc or 0) + elapsed
            if self._acc < 0.5 then return end
            self._acc = 0
            tries = tries + 1
            if CQAdmin:IsGM() then
                CQAdmin:ShowMainWindow(false)   -- gated auto-open for GMs
                self:SetScript("OnUpdate", nil)
            elseif tries >= 12 then              -- ~6s; give up auto-open (slash still works)
                self:SetScript("OnUpdate", nil)
            end
        end)
    end
end)
