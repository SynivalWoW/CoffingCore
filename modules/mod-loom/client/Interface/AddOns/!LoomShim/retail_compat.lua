--
-- retail_compat.lua
--
-- Compat stubs so PRE-EXISTING CoffingQuest/third-party addons written against later-expansion
-- globals load without erroring on stock 3.3.5. These make the affected addons SILENT (not
-- necessarily functional). Loaded early in !LoomShim (before the other addons, since !LoomShim's
-- "!" prefix sorts first), so the globals exist when those addons' file-scope code runs.
--
-- Targets (from the CA-window /errdump): CoffingQuest_RaidFrames (GroupUtil + FlowContainer + its
-- two mixins), GuildLevels (RegisterAddonMessagePrefix), and the Blizzard error-frame ScrollingEdit
-- nil-cursorOffset recursion (the x1300+ cascade — a symptom of ANY error being displayed).

-- ── GroupUtil (Cataclysm+): CompactRaidFrameContainer.lua indexes GroupUtil.GetUsedGroups /
--    .EnumerateRaidPets / .EnumeratePartyPets at FILE SCOPE (nil-index crash) and captures
--    GroupUtil.IsInRaid into a local it later calls. Provide inert 3.3.5-correct implementations. ──
if type(GroupUtil) ~= "table" then
    GroupUtil = {
        IsInRaid           = function() return (GetNumRaidMembers and GetNumRaidMembers() > 0) or false end,
        IsInGroup          = function() return (GetNumPartyMembers and GetNumPartyMembers() > 0)
                                              or (GetNumRaidMembers and GetNumRaidMembers() > 0) or false end,
        GetUsedGroups      = function() return {} end,
        EnumerateRaidPets  = function() return function() end end,
        EnumeratePartyPets = function() return function() end end,
    }
end

-- ── FlowContainer_* (Cataclysm+): the same addon captures these into locals and calls them on
--    raid-frame updates. No-op so both load and runtime stay silent (frames simply don't lay out). ──
do
    local noop = function() end
    for _, fn in ipairs({
        "FlowContainer_AddLineBreak", "FlowContainer_AddObject", "FlowContainer_SetOrientation",
        "FlowContainer_GetUsedBounds", "FlowContainer_BeginAtomicAdd", "FlowContainer_EndAtomicAdd",
        "FlowContainer_ResumeUpdates", "FlowContainer_RemoveAllObjects", "FlowContainer_PauseUpdates",
    }) do
        if type(_G[fn]) ~= "function" then _G[fn] = noop end
    end
end

-- ── CompactRaidFrame{Container,Manager}Mixin: the addon MixinAndLoadScripts these but never defines
--    them (retail). Empty tables so fw_mixin's assert passes WITHOUT weakening it (we keep the assert
--    so it still catches typo'd CA mixin names during active CA debugging). ──
CompactRaidFrameContainerMixin = CompactRaidFrameContainerMixin or {}
CompactRaidFrameManagerMixin   = CompactRaidFrameManagerMixin   or {}

-- ── RegisterAddonMessagePrefix (Cataclysm+): stock 3.3.5 needs no prefix registration; no-op so
--    GuildLevels (and any similar addon) loads. ──
if type(RegisterAddonMessagePrefix) ~= "function" then
    function RegisterAddonMessagePrefix() end
end

-- ── Spell (Legion+ SpellMixin): ca_widgets.lua SpellIconTemplateMixin:SetSpell/SetCharacterAdvancementEntry
--    do `self.spell = Spell:CreateFromID(spellID)` and then only ever read `self.spell.spellID` (grep:
--    ca_widgets.lua:379/395/480/494/505/506/510/535 — no async/mixin methods). Stock 3.3.5 has no Spell
--    global, so `Spell:CreateFromID` indexed nil -> every node crashed. Minimal holder mirrors the shim's
--    existing Item:CreateFromID pattern. ──
Spell = Spell or {}
if type(Spell.CreateFromID) ~= "function" then
    function Spell:CreateFromID(spellID) return { spellID = spellID } end
end

-- ── ScrollingEdit_OnUpdate cursorOffset guard: stock 3.3.5 FrameXML/UIPanelTemplates.lua:365 does
--    arithmetic on self.cursorOffset, which is nil for the Blizzard error frame's edit box. Because
--    that error fires INSIDE the error display (ScriptErrorsFrame), it recurses — the x1309/x11
--    ScrollingEdit spam in every dump. Guard cursorOffset to 0 so the recursion can never start,
--    regardless of what other addon errored. Wrapper (nil→0) can't regress: it only fixes a crash. ──
if type(ScrollingEdit_OnUpdate) == "function" then
    local _orig = ScrollingEdit_OnUpdate
    function ScrollingEdit_OnUpdate(self, ...)
        if self and self.cursorOffset == nil then self.cursorOffset = 0 end
        return _orig(self, ...)
    end
end
