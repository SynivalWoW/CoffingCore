--[[ ===========================================================================
  LoomStronghold.lua  —  CoffingQuest guild-stronghold UI
  ---------------------------------------------------------------------------
  Registry hook (already in LoomHub — DO NOT edit LoomHub.lua):
     { cat="Account", label="Stronghold", tip="Guild stronghold",
       fn="LoomStronghold_Open", standalone=true, cmd="LOOMSTRONGHOLD" }
  LoomHub's standalone branch calls LoomStronghold_Open() then hides itself.

  DOCKED-PANEL MODE (user-approved redesign)
  ---------------------------------------------------------------------------
  This panel now DOCKS onto the WotLK 3.3.5a guild roster (FriendsFrame tab 3,
  the `GuildFrame` subframe) exactly the way Blizzard's own GuildMemberDetailFrame
  docks — anchored to GuildFrame's TOPRIGHT. Because the dock is a child of
  GuildFrame it auto-hides whenever the Guild tab is left or the social window
  closes (reinforced by the FriendsFrame_ShowSubFrame / FriendsFrame OnHide hooks
  below).

  ENTRY POINTS: a draggable MINIMAP BUTTON (CoffingQuestStrongholdButton — the
  same inline LibDBIcon-style edge math as CoffingQuest_MythicPlus/MythicButton),
  the LoomHub "Stronghold" tile, and /stronghold all funnel through
  LoomStronghold_Open() (docks in a guild, standalone fallback otherwise). The old
  "Stronghold" button parented to GuildFrame was REMOVED in favour of the minimap
  button.

  GROUND TRUTH (verified 3.3.5a FrameXML, FriendsFrame.xml):
    - FriendsFrame  : toplevel, 384x512, parent=UIParent, the social window.
    - GuildFrame    : subframe of FriendsFrame, setAllPoints (so 384x512), the
                      guild roster page; base UI, always loaded (exists at addon
                      load) — but is shown only on tab 3.
    - GuildMemberDetailFrame (the dock exemplar): toplevel, enableMouse, 212x270,
                      SetPoint("TOPLEFT", GuildFrame, "TOPRIGHT", -33, -28) with the
                      UI-DialogBox backdrop. We MIRROR this anchor.
    - Bottom button row is FULL — right-to-left chain:
        GuildFrameControlButton (BOTTOMRIGHT -39,82)
          <- GuildFrameAddMemberButton
            <- GuildFrameGuildInformationButton
      so the new Stronghold button is parked at the guild roster's TOP-RIGHT
      (above the roster list) where there is clean empty space, NOT in that row.
    - Tab routing: FriendsFrame_ShowSubFrame(name); whole window: FriendsFrame OnHide.
    - Guild tab opener: ToggleFriendsFrame(3)  (early-returns if not IsInGuild()).

  NO-GUILD FALLBACK
  ---------------------------------------------------------------------------
  If the player is NOT in a guild, ToggleFriendsFrame(3) is a no-op, so there is
  no GuildFrame page to dock onto. LoomStronghold_Open() then builds/show a
  STANDALONE centered floating window (movable, ESC-closable) so the Hub tile and
  the /stronghold command still work. The /stronghold slash ALWAYS force-shows the
  standalone window (testing / no-guild path).

  SERVER CONTRACT  (mod-loom LoomStronghold.cpp; rides the shared AAM0x9 / LoomNet
  transport, which auto-chunks large payloads. CS ops 2420 state / 2421 deposit /
  2422 action; the SS reply on 2420 is the whole line protocol below, newline-
  joined into ONE payload — the client splits on '\n' and parses each line).

    Client -> Server
      "REQ"                      request full stronghold + guild-level state
      "DEP|<cur>|<amt>"          deposit to treasury  (cur: 1=Coins, 2=Souls)
      "UPG|<key>"                buy upgrade (gv_upgrade_catalog.expansion_key)
      "PROD|<id>"                buy production upgrade (gv_production_catalog.id)
      "EXP|<slot>"               start expedition (gv_expedition_catalog.slot)

    Server -> Client
      "HDR|<guild>|<level>|<xp>|<xpMax>|<coins>|<souls>|<today>|<week>|<luminant>"
            past L25 the server sends level=25, luminant=N, and xp/xpMax as the
            progress into the next Luminant level.
      "BEG|<section>"                              section: upg|prod|exp|perk
      "ROW|<section>|<id>|<name>|<cost>|<state>"   one entry
            upg/prod/exp : cost="<currency cost>", state="owned"|""
            perk         : cost="Lv <n> · <effect>", state="unlocked"|"locked"
      "END|<section>"
      "MSG|<text>"
  ===========================================================================]]

-- Transport: the shared AAM0x9 / LoomNet opcodes (mod-loom LoomStronghold.cpp).
local OP_STATE      = 2420      -- CS req ("") / SS full dump (newline-joined lines)
local OP_DEPOSIT    = 2421      -- CS "<cur>|<amt>"
local OP_ACTION     = 2422      -- CS "UPG|<key>" | "PROD|<id>" | "EXP|<slot>"
local CUR_COINS     = 1297307   -- Ser Coffington's Coins  (bulk; model A)
local CUR_SOULS     = 98462     -- Souls of CoffingQuest    (rare unlock material; model A)
local MAX_GLEVEL    = 25
local SECTIONS      = { "upg", "prod", "exp", "perk" }
local SECTION_LABEL = { upg = "Upgrades", prod = "Production", exp = "Expeditions", perk = "Perks" }

-- Docked geometry (mirrors GuildMemberDetailFrame's dock; sized to fit content
-- beside the 384-wide FriendsFrame). All offsets/sizes are tunable in-game.
local DOCK_W, DOCK_H = 420, 460

local incoming = nil
local state    = { guild = "", level = 1, xp = 0, xpMax = 1, coins = 0, souls = 0,
                   today = 0, week = 0, luminant = 0, rows = {} }
for _, s in ipairs(SECTIONS) do state.rows[s] = {} end

local f, activeTab, rowPool = nil, "upg", {}
local docked = nil   -- true if `f` currently points at the docked panel, false if standalone
local dockFrame, standaloneFrame = nil, nil   -- the two cached built frames

-- ---- transport (AAM0x9 / LoomNet — auto-chunks; server-side definitions in
--      mod-loom LoomComm) --------------------------------------------------
local function netSend(op, body)
    if LoomNet and LoomNet.send then LoomNet.send(op, body or "") end
end
local function RequestState() netSend(OP_STATE, "") end

-- ---- helpers --------------------------------------------------------------
-- STATIC icons only. The custom currency item ids (1297307 / 98462) are absent from the
-- client item DB. ANY client-side lookup of them HARD-CRASHES the 3.3.5 client — not just
-- GetItemInfo (name/desc string deref) but GetItemIcon too, which on an uncached id can
-- still fire a CMSG_ITEM_QUERY_SINGLE whose malformed response crashes the client on open.
-- Mapping straight to stock icon paths sidesteps every currency lookup. (This was the
-- "opening the Stronghold panel crashes the client" bug.)
local CURRENCY_ICON = {
    [CUR_COINS] = "Interface\\Icons\\INV_Misc_Coin_02",        -- Ser Coffington's Coins
    [CUR_SOULS] = "Interface\\Icons\\Spell_Shadow_SoulGem",    -- Souls of CoffingQuest
}
local function coinIcon(itemId)
    return CURRENCY_ICON[itemId] or "Interface\\Icons\\INV_Misc_QuestionMark"
end
local function num(n) return BreakUpLargeNumbers and BreakUpLargeNumbers(n) or tostring(n) end
local function split(str, sep)
    local out, i = {}, 1
    for token in string.gmatch(str, "([^" .. sep .. "]+)") do out[i] = token; i = i + 1 end
    return out
end

-- ---- window build ---------------------------------------------------------
-- Render is a forward-declared plain local (assigned below), NOT "function f:Render()"
-- at file scope: f is created here in BuildWindow (lazily, on first open), so defining a
-- method on f at file scope indexes a NIL f at load and aborts the addon BEFORE the slash
-- command + LoomStronghold_Open ever register (the bug that made Stronghold "not load").
-- BuildWindow attaches it to f once f exists.
--
-- asDock=true  -> dock onto GuildFrame's TOPRIGHT (the normal in-guild path).
-- asDock=false -> standalone centered floating window (no-guild fallback / slash).
local Render
local function BuildWindow(asDock)
    docked = asDock and true or false

    -- When docking we MUST parent to GuildFrame so we inherit its show/hide and
    -- frame ownership (just like GuildMemberDetailFrame). If GuildFrame is somehow
    -- absent, degrade to a standalone UIParent window.
    local parent = (docked and GuildFrame) and GuildFrame or UIParent
    if docked and not GuildFrame then docked = false; parent = UIParent end

    -- Distinct GLOBAL name per mode. A WoW global frame name is permanent for the
    -- session — CreateFrame with an existing name does NOT make a fresh frame, so
    -- the docked and standalone variants MUST use different names to coexist. We
    -- keep BOTH (one parented to GuildFrame, one to UIParent) and just swap which
    -- one `f` points at; the pool is reparented to the active f.content on switch.
    local fname = docked and "CoffingQuestStrongholdFrame" or "CoffingQuestStrongholdStandalone"
    f = CreateFrame("Frame", fname, parent)
    f.Render = Render   -- attach now that f exists (Render is assigned at file scope below)
    f:SetFrameStrata("HIGH")
    f:SetToplevel(true)
    f:EnableMouse(true)   -- eat mouse so clicks don't fall through to the world / roster

    if docked then
        -- Dock to the guild roster, mirroring GuildMemberDetailFrame's anchor.
        -- Offset (-33,-28) is the verified Blizzard value; tune in-game to taste.
        f:SetSize(DOCK_W, DOCK_H)
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", GuildFrame, "TOPRIGHT", -33, -28)
        -- NO SetMovable / no UISpecialFrames in docked mode: it lives & dies with
        -- the guild page (parented to GuildFrame + the FriendsFrame hooks below).
    else
        -- Standalone fallback: bigger, centered, movable, ESC-closable.
        f:SetSize(720, 540); f:SetPoint("CENTER")
        f:SetMovable(true); f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMovingOrSizing)
        if UISpecialFrames then table.insert(UISpecialFrames, "CoffingQuestStrongholdStandalone") end
    end

    f:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 },
    })
    f:Hide()

    -- Layout metrics differ between docked (narrow) and standalone (wide).
    local W       = docked and DOCK_W or 720
    local barW    = docked and (W - 56) or 460     -- xp bar width
    local treW    = docked and (W - 24) or 688      -- treasury strip width
    local soulsX  = docked and 150 or 190
    local depW    = docked and 96 or 120
    local tabW    = docked and 96 or 120
    local tabGap  = docked and 100 or 130
    local titleY  = docked and -14 or -16
    local barY    = docked and -46 or -56
    local treY    = docked and -70 or -80
    local tabY    = docked and -100 or -112
    local listTop = docked and -130 or -144

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOP", 0, titleY); title:SetText("Guild Stronghold"); f.title = title

    f.sub = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.sub:SetPoint("TOP", title, "BOTTOM", 0, -4)

    CreateFrame("Button", nil, f, "UIPanelCloseButton"):SetPoint("TOPRIGHT", -6, -6)

    -- guild-level XP bar
    local bar = CreateFrame("StatusBar", nil, f)
    bar:SetSize(barW, 16); bar:SetPoint("TOP", 0, barY)
    bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    bar:SetStatusBarColor(0.25, 0.6, 1.0); bar:SetMinMaxValues(0, 1); bar:SetValue(0)
    bar.bg = bar:CreateTexture(nil, "BACKGROUND"); bar.bg:SetAllPoints(); bar.bg:SetTexture(0, 0, 0, 0.5)
    bar.txt = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bar.txt:SetPoint("CENTER")
    f.xpbar = bar

    -- treasury bar
    local tre = CreateFrame("Frame", nil, f); tre:SetSize(treW, 26); tre:SetPoint("TOP", 0, treY)
    f.coinsIcon = tre:CreateTexture(nil, "ARTWORK"); f.coinsIcon:SetSize(20, 20)
    f.coinsIcon:SetPoint("LEFT", 8, 0); f.coinsIcon:SetTexture(coinIcon(CUR_COINS))
    f.coinsTxt = tre:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.coinsTxt:SetPoint("LEFT", f.coinsIcon, "RIGHT", 4, 0)
    f.soulsIcon = tre:CreateTexture(nil, "ARTWORK"); f.soulsIcon:SetSize(20, 20)
    f.soulsIcon:SetPoint("LEFT", soulsX, 0); f.soulsIcon:SetTexture(coinIcon(CUR_SOULS))
    f.soulsTxt = tre:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.soulsTxt:SetPoint("LEFT", f.soulsIcon, "RIGHT", 4, 0)
    local dep = CreateFrame("Button", nil, tre, "UIPanelButtonTemplate")
    dep:SetSize(depW, 20); dep:SetPoint("RIGHT", -6, 0); dep:SetText("Deposit")
    -- server auto-refreshes after a deposit, so no explicit RequestState needed.
    dep:SetScript("OnClick", function() netSend(OP_DEPOSIT, "1|100") end)

    -- tab strip
    f.tabs = {}; local x = 0
    for _, s in ipairs(SECTIONS) do
        local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        b:SetSize(tabW, 22); b:SetPoint("TOPLEFT", 12 + x, tabY); b:SetText(SECTION_LABEL[s])
        b.section = s; b:SetScript("OnClick", function(self) activeTab = self.section; f:Render() end)
        f.tabs[s] = b; x = x + tabGap
    end

    -- Scroll frame name is mode-specific too (global-name collision, same reason as f).
    local sname = docked and "CoffingQuestStrongholdScroll" or "CoffingQuestStrongholdStandaloneScroll"
    local list = CreateFrame("ScrollFrame", sname, f, "UIPanelScrollFrameTemplate")
    list:SetPoint("TOPLEFT", 16, listTop); list:SetPoint("BOTTOMRIGHT", -34, 16)
    f.list = list   -- keep a ref so Render can recompute the scroll range (UpdateScrollChildRect)
    f.content = CreateFrame("Frame", nil, list); f.content:SetSize(W - 60, 360); list:SetScrollChild(f.content)

    f.status = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.status:SetPoint("BOTTOMLEFT", 18, 6)

    if docked then dockFrame = f else standaloneFrame = f end
    return f
end

-- Point `f` at the requested mode's frame, building it once on first use. On a
-- mode SWITCH the pooled rows belong to the previous f.content, so wipe the pool —
-- AcquireRow rebuilds them under the new content frame on the next Render.
local function SelectFrame(asDock)
    local want = asDock and true or false
    local target = want and dockFrame or standaloneFrame
    if not target then
        BuildWindow(want)          -- sets f, docked, and caches the frame
        return
    end
    if f ~= target then
        rowPool = {}               -- old rows are parented to the other content frame
    end
    f, docked = target, want
end

-- ---- row widgets (pooled) -------------------------------------------------
-- Row widths key off the live content frame so the same pool fits whichever
-- layout (docked/standalone) built it.
--
-- TWO layouts share one pooled frame:
--   * upg/prod/exp  : single-line  [name ........ cost]   [Build] button
--   * perk          : two-line stacked detail block —
--                       line 1  : perk name  (+ "Lv N" requirement)
--                       line 2  : wrapped effect description
--                     with a compact Active/Locked status badge pinned RIGHT.
-- The perk layout was previously cramming the whole "Lv 3 · <effect>" string
-- into a 110px-wide `cost` field that ran straight under the status button —
-- the truncation/overlap the user saw ("Lv 3 · St... product"). Now the perk
-- name + level + a WRAPPED description own a wide left region and the badge is
-- small + out of the way, so everything is readable. Rows also grow taller for
-- perks (Render measures the wrapped description and sizes each row to fit).
local function AcquireRow(i)
    local r = rowPool[i]
    if not r then
        local cw     = (f and f.content and f.content:GetWidth()) or 660
        local rw     = math.max(120, cw - 12)
        local nameW  = docked and math.max(120, rw - 130) or 260
        local costX  = docked and (nameW + 14) or 274
        local costW  = docked and 110 or 250
        r = CreateFrame("Frame", nil, f.content); r:SetSize(rw, 30)
        r.bg = r:CreateTexture(nil, "BACKGROUND"); r.bg:SetAllPoints()
        r.bg:SetTexture(0, 0, 0, (i % 2 == 0) and 0.18 or 0.30)
        r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        r.name:SetPoint("TOPLEFT", 8, -6); r.name:SetWidth(nameW); r.name:SetJustifyH("LEFT")
        -- `cost` doubles as the (single-line) cost for upg/prod/exp AND the
        -- (wrapped, multi-line) effect description for perks. Anchored under the
        -- name so it can grow downward in perk mode without colliding the badge.
        r.cost = r:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        r.cost:SetJustifyH("LEFT"); r.cost:SetJustifyV("TOP")
        r.act = CreateFrame("Button", nil, r, "UIPanelButtonTemplate")
        r.act:SetSize(docked and 70 or 96, 22); r.act:SetPoint("TOPRIGHT", -6, -4)
        -- cache the layout metrics so Render can re-anchor `cost` per mode.
        r._nameW, r._costX, r._costW, r._rw = nameW, costX, costW, rw
        rowPool[i] = r
    end
    return r
end

-- ---- render ---------------------------------------------------------------
-- assigns the forward-declared local 'Render' (see BuildWindow above) — NOT a method
-- on f at file scope, which would index a nil f at load.
function Render(self)
    local lvlText
    if (state.luminant or 0) > 0 then
        lvlText = "Guild Level 25 · |cfffff19eLuminant " .. state.luminant .. "|r"
        self.xpbar:SetStatusBarColor(1.0, 0.84, 0.4)   -- golden Luminant track
    else
        lvlText = "Guild Level " .. (state.level or 1) .. " / " .. MAX_GLEVEL
        self.xpbar:SetStatusBarColor(0.25, 0.6, 1.0)
    end
    self.sub:SetText((state.guild ~= "" and state.guild or "—") .. "   |   " .. lvlText)
    self.xpbar:SetMinMaxValues(0, math.max(1, state.xpMax))
    self.xpbar:SetValue(math.min(state.xp, state.xpMax))
    self.xpbar.txt:SetText(num(state.xp) .. " / " .. num(state.xpMax) .. " XP   (today " .. num(state.today) .. ")")
    self.coinsTxt:SetText(num(state.coins)); self.soulsTxt:SetText(num(state.souls))

    for s, b in pairs(self.tabs) do if s == activeTab then b:LockHighlight() else b:UnlockHighlight() end end
    for _, r in ipairs(rowPool) do r:Hide() end
    if self.bodyMsg then self.bodyMsg:Hide() end   -- a real dump replaces any MSG body text

    local rows = state.rows[activeTab] or {}
    local isPerk = (activeTab == "perk")
    local y = 0
    for i, row in ipairs(rows) do
        local r = AcquireRow(i); r:SetParent(self.content)
        r:ClearAllPoints(); r:SetPoint("TOPLEFT", 0, y)
        r.act:SetScript("OnClick", nil)
        if isPerk then
            -- ── PERK (informational, two-line stacked detail) ─────────────────
            -- The server packs the perk's effect into the `cost` field as
            -- "Lv <n> · <effect>". Split it so we can show the level requirement
            -- ON the name line and the effect as its own WRAPPED description that
            -- never runs under the status badge.
            local reqLevel, effect = string.match(row.cost or "", "^Lv%s*(%d+)%s*·%s*(.+)$")
            if not effect then effect = row.cost or "" end
            local nameLine = row.name or ""
            if reqLevel then nameLine = nameLine .. "  |cff808080(Lv " .. reqLevel .. ")|r" end
            r.name:SetText(nameLine)

            -- Description area: full row width minus the badge column, anchored
            -- below the name line so it wraps freely (no horizontal collision).
            local badgeW = (docked and 70 or 96) + 12
            local descW  = math.max(80, (r._rw or 200) - 16 - badgeW)
            r.cost:ClearAllPoints()
            r.cost:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -3)
            r.cost:SetWidth(descW)
            r.name:SetWidth((r._rw or 200) - 16 - badgeW)
            r.cost:SetText(effect)

            if row.state == "unlocked" then
                r.act:SetText("Active"); r.name:SetTextColor(0.4, 1.0, 0.4); r.cost:SetTextColor(0.7, 0.95, 0.7)
            else
                r.act:SetText("Locked");  r.name:SetTextColor(0.6, 0.6, 0.6); r.cost:SetTextColor(0.55, 0.55, 0.55)
            end
            r.act:Disable()

            -- Height = name line + wrapped description + padding.
            local descH = r.cost:GetStringHeight() or 12
            local rowH  = math.max(34, 22 + descH + 8)
            r:SetHeight(rowH)
            r:Show(); y = y - (rowH + 4)
        else
            -- ── ACTION ROW (single line: name … cost  [Build]) ────────────────
            r.name:SetWidth(r._nameW or 260); r.name:SetTextColor(1, 1, 1)
            r.cost:ClearAllPoints()
            r.cost:SetPoint("TOPLEFT", (r._costX or 274), -8)
            r.cost:SetWidth(r._costW or 250)
            r.name:SetText(row.name or ""); r.cost:SetText(row.cost or ""); r.cost:SetTextColor(1, 1, 1)
            local label = (activeTab == "upg" and "Build") or (activeTab == "prod" and "Upgrade") or "Send"
            if row.state == "owned" then
                r.act:SetText("Owned"); r.act:Disable()
            else
                r.act:SetText(label); r.act:Enable()
                local sect = activeTab
                r.act:SetScript("OnClick", function()
                    if     sect == "upg"  then netSend(OP_ACTION, "UPG|"  .. row.id)
                    elseif sect == "prod" then netSend(OP_ACTION, "PROD|" .. row.id)
                    elseif sect == "exp"  then netSend(OP_ACTION, "EXP|"  .. row.id) end
                    -- server acknowledges + auto-refreshes
                end)
            end
            r:SetHeight(30)
            r:Show(); y = y - 32
        end
    end
    self.content:SetHeight(math.max(360, (-y) + 8))
    -- The content height changed but the ScrollFrame's scroll range is cached; recompute it
    -- so the scrollbar activates/sizes correctly (it stayed inert without this).
    if self.list then
        self.content:SetWidth(self.list:GetWidth())
        self.list:UpdateScrollChildRect()
    end
    self.status:SetText((#rows) .. " " .. (SECTION_LABEL[activeTab] or ""))
end

-- ---- incoming -------------------------------------------------------------
local function HandleMessage(msg)
    local p = split(msg, "|"); local op = p[1]
    if op == "HDR" then
        incoming = { guild = p[2] or "", level = tonumber(p[3]) or 1,
                     xp = tonumber(p[4]) or 0, xpMax = tonumber(p[5]) or 1,
                     coins = tonumber(p[6]) or 0, souls = tonumber(p[7]) or 0,
                     today = tonumber(p[8]) or 0, week = tonumber(p[9]) or 0,
                     luminant = tonumber(p[10]) or 0, rows = {} }
        for _, s in ipairs(SECTIONS) do incoming.rows[s] = {} end
    elseif op == "BEG" then
        if incoming and incoming.rows[p[2]] then incoming._cur = p[2] end
    elseif op == "ROW" then
        local sect = p[2]
        if incoming and incoming.rows[sect] then
            table.insert(incoming.rows[sect], { id = p[3], name = p[4], cost = p[5], state = p[6] })
        end
    elseif op == "END" then
        if p[2] == SECTIONS[#SECTIONS] and incoming then
            state = incoming; incoming = nil
            if f and f:IsShown() then f:Render() end
        end
    elseif op == "MSG" then
        local text = p[2] or ""
        if f then
            f.status:SetText(text)
            -- Surface the reason in the panel BODY, not just the tiny status line —
            -- a no-guild (or any MSG-only) reply must never leave the panel blank.
            if not f.bodyMsg then
                f.bodyMsg = f.content:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
                f.bodyMsg:SetPoint("TOP", f.content, "TOP", 0, -48)
                f.bodyMsg:SetWidth((f.content:GetWidth() or 560) - 40); f.bodyMsg:SetJustifyH("CENTER")
            end
            f.bodyMsg:SetText(text); f.bodyMsg:Show()
            for _, r in ipairs(rowPool) do r:Hide() end
        end
        DEFAULT_CHAT_FRAME:AddMessage("|cff66ccffStronghold:|r " .. text)
    end
end

-- (No prefix registration here: !LoomShim/net.lua already registers "AAM0x9" and
-- owns the transport — we just ride LoomNet.)
-- The server packs the whole HDR/BEG/ROW/END/MSG line protocol into ONE Loom
-- payload (newline-joined); LoomNet reassembles chunks for us, then we split on
-- newlines and feed each line to the existing per-line HandleMessage.
local function onDump(body)
    for line in string.gmatch(body or "", "[^\n]+") do
        HandleMessage(line)
    end
end
if LoomNet and LoomNet.on then
    LoomNet.on(OP_STATE, onDump)
else
    -- !LoomShim not yet loaded (shouldn't happen — '!' loads first). Retry at login.
    local boot = CreateFrame("Frame"); boot:RegisterEvent("PLAYER_LOGIN")
    boot:SetScript("OnEvent", function()
        if LoomNet and LoomNet.on then LoomNet.on(OP_STATE, onDump) end
    end)
end

-- ---- show / hide helpers --------------------------------------------------
local function HideDock()
    -- Only hide the frame if it was actually built as the docked panel. The
    -- standalone fallback window is independent of the guild page and must not
    -- be yanked closed by the guild-tab hooks.
    if f and docked and f:IsShown() then f:Hide() end
end

local function ShowDock()
    if not (f and docked) then return end
    f:Show(); RequestState(); f:Render()
end

-- ---- public opener (fwd-declared so the minimap button can call it) --------
local OpenStronghold   -- assigned at file scope below (== LoomStronghold_Open)

-- ---- stronghold minimap button --------------------------------------------
-- REPLACES the old "Stronghold" button that used to be parented to GuildFrame.
-- A self-contained, draggable minimap button (same inline LibDBIcon-style edge
-- math as CoffingQuest_MythicPlus/MythicButton.lua — no external library, the
-- angle persists in a SavedVariable). Clicking it routes through the SAME opener
-- as the Hub tile / slash: ToggleFriendsFrame(3)+dock when in a guild, else the
-- standalone fallback window.
local function MMDB()
    CoffingQuestStrongholdButtonDB = CoffingQuestStrongholdButtonDB or {}
    if CoffingQuestStrongholdButtonDB.minimapPos == nil then
        CoffingQuestStrongholdButtonDB.minimapPos = 200   -- default angle (lower-left arc)
    end
    if CoffingQuestStrongholdButtonDB.hide == nil then
        CoffingQuestStrongholdButtonDB.hide = false
    end
    return CoffingQuestStrongholdButtonDB
end

local mmbtn
local function MakeMinimapButton()
    if mmbtn or not Minimap then return end

    mmbtn = CreateFrame("Button", "CoffingQuestStrongholdButton", Minimap)
    mmbtn:SetFrameStrata("MEDIUM")
    mmbtn:SetFrameLevel(8)
    mmbtn:SetSize(31, 31)
    mmbtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    mmbtn:RegisterForDrag("LeftButton")
    mmbtn:SetMovable(true)

    local overlay = mmbtn:CreateTexture(nil, "OVERLAY")
    overlay:SetSize(53, 53)
    overlay:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    overlay:SetPoint("TOPLEFT")

    local bg = mmbtn:CreateTexture(nil, "BACKGROUND")
    bg:SetSize(20, 20)
    bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    bg:SetPoint("TOPLEFT", 7, -5)

    local icon = mmbtn:CreateTexture(nil, "ARTWORK")
    icon:SetSize(19, 19)
    icon:SetPoint("TOPLEFT", 7, -6)
    -- A guild-tabard icon reads as "guild Stronghold" at a glance (stock 3.3.5a).
    icon:SetTexture("Interface\\Icons\\INV_Misc_Tabard_GuildTabard")
    icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    mmbtn.icon = icon

    local hl = mmbtn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    hl:SetAllPoints(icon)

    local function UpdatePosition()
        local angle = math.rad(MMDB().minimapPos or 200)
        local x, y = math.cos(angle), math.sin(angle)
        local r = 80   -- ROUND minimap (CoffingQuest client): fixed 80px ring.
        mmbtn:SetPoint("CENTER", Minimap, "CENTER", x * r, y * r)
    end
    mmbtn.UpdatePosition = UpdatePosition

    local function OnUpdateDrag()
        local mx, my = Minimap:GetCenter()
        local px, py = GetCursorPosition()
        local scale = Minimap:GetEffectiveScale()
        if not (mx and px and scale and scale > 0) then return end
        px, py = px / scale, py / scale
        MMDB().minimapPos = math.deg(math.atan2(py - my, px - mx)) % 360
        UpdatePosition()
    end

    mmbtn:SetScript("OnDragStart", function(self)
        self:LockHighlight(); self:SetScript("OnUpdate", OnUpdateDrag)
        self.isMoving = true; GameTooltip:Hide()
    end)
    mmbtn:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil); self:UnlockHighlight()
        self.isMoving = false; UpdatePosition()
    end)

    mmbtn:SetScript("OnEnter", function(self)
        if self.isMoving then return end
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText("|cff8fd4ffGuild Stronghold|r")
        GameTooltip:AddLine("Open the guild stronghold panel.", 1, 1, 1, true)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("|cff7a7280Drag to move around the minimap.|r")
        GameTooltip:Show()
    end)
    mmbtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    mmbtn:SetScript("OnClick", function()
        -- Same path the Hub tile / slash use: docks in a guild, standalone else.
        if OpenStronghold then OpenStronghold() end
    end)

    UpdatePosition()
    if MMDB().hide then mmbtn:Hide() else mmbtn:Show() end
end

-- Install the show/hide lockstep for the docked panel + create the minimap
-- button. GuildFrame/FriendsFrame are base UI (always loaded), but guard anyway
-- and defer via a one-shot PLAYER_ENTERING_WORLD if they are somehow absent.
local function InstallGuildHooks()
    MakeMinimapButton()   -- minimap button is independent of GuildFrame

    if not (GuildFrame and FriendsFrame) then return false end

    -- Leaving the Guild tab for any other social subframe hides the dock.
    if hooksecurefunc then
        hooksecurefunc("FriendsFrame_ShowSubFrame", function(name)
            if name ~= "GuildFrame" then HideDock() end
        end)
    end
    -- Closing the whole social window hides the dock.
    FriendsFrame:HookScript("OnHide", function() HideDock() end)
    return true
end

if not InstallGuildHooks() then
    local boot2 = CreateFrame("Frame"); boot2:RegisterEvent("PLAYER_ENTERING_WORLD")
    boot2:SetScript("OnEvent", function(self)
        if InstallGuildHooks() then
            self:UnregisterEvent("PLAYER_ENTERING_WORLD")
            self:SetScript("OnEvent", nil)
        end
    end)
end

-- ---- public opener + slash ------------------------------------------------
-- Called by the LoomHub Stronghold tile (standalone branch). In a guild: open the
-- Guild tab + show the docked panel. Not in a guild: standalone floating window.
function LoomStronghold_Open()
    if IsInGuild and IsInGuild() and GuildFrame then
        -- In a guild: dock onto the guild roster page.
        SelectFrame(true)
        -- Open the guild roster tab. ToggleFriendsFrame TOGGLES, so calling it when
        -- the guild page is already up would close it. Only open if it isn't already
        -- the visible page.
        if not (FriendsFrame and FriendsFrame:IsShown() and GuildFrame:IsShown()) then
            if ToggleFriendsFrame then ToggleFriendsFrame(3) end
        end
        -- Show the dock only when the guild page is actually up.
        if FriendsFrame and FriendsFrame:IsShown() and GuildFrame:IsShown() then
            ShowDock()
        else
            HideDock()
        end
    else
        -- No guild (or no GuildFrame): standalone centered floating window.
        SelectFrame(false)
        if f:IsShown() then
            f:Hide()
        else
            f:Show(); RequestState(); f:Render()
        end
    end
end
OpenStronghold = LoomStronghold_Open   -- satisfy the minimap button's fwd-decl

-- /stronghold ALWAYS force-shows the standalone floating window (testing / no-guild).
local function SlashStronghold()
    SelectFrame(false)
    f:Show(); RequestState(); f:Render()
end
SLASH_LOOMSTRONGHOLD1 = "/stronghold"; SLASH_LOOMSTRONGHOLD2 = "/strong"
SlashCmdList["LOOMSTRONGHOLD"] = SlashStronghold

-- /strongholdbutton — show/hide the minimap button (mirrors /mythicbutton).
SLASH_LOOMSTRONGHOLDBTN1 = "/strongholdbutton"; SLASH_LOOMSTRONGHOLDBTN2 = "/strongbtn"
SlashCmdList["LOOMSTRONGHOLDBTN"] = function()
    MMDB().hide = not MMDB().hide
    if not mmbtn then MakeMinimapButton() end
    if mmbtn then
        if MMDB().hide then
            mmbtn:Hide()
            DEFAULT_CHAT_FRAME:AddMessage("|cff8fd4ffStronghold|r minimap button hidden (/strongholdbutton to show).")
        else
            mmbtn:Show(); if mmbtn.UpdatePosition then mmbtn:UpdatePosition() end
            DEFAULT_CHAT_FRAME:AddMessage("|cff8fd4ffStronghold|r minimap button shown.")
        end
    end
end
