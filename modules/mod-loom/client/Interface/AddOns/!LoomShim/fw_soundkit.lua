--[[ !LoomShim/fw_soundkit.lua  (SLICE — "soundkit")

     TWO shared runtime globals every bundled Ascension UI (fw_templates.xml + the
     Ascension_AppearanceUI wardrobe, plus the other Ascension_* panels) references
     in its XML <OnClick>/<OnEnter> handlers and mixin code, but which a stock
     3.3.5a (WotLK 12340, Lua 5.1) client does NOT ship:

       1) SOUNDKIT  — a named-constant table the modern UI passes to PlaySound
          (e.g. PlaySound(SOUNDKIT.UI_TRANSMOGRIFY_APPLY)). On 3.3.5 PlaySound
          takes a STRING sound name, so each SOUNDKIT.* member is defined here as
          the closest real 3.3.5 sound-name string. Indexing a missing member
          must NOT error (the addons name several SOUNDKIT keys this slice can't
          know up front), so the table has an __index that returns a harmless
          default sound name instead of nil — PlaySound(nil) on 3.3.5 is a Lua
          error, so we never hand back nil.

       2) GameTooltip_GenericTooltip(self, anchor)  — a Cata+ FrameXML helper the
          wardrobe's transmog-toggle buttons use in <OnEnter> to show a button's
          .tooltipTitle / .tooltipText. Stock 3.3.5 has GameTooltip_AddNewbieTip
          and the raw GameTooltip API but not this exact helper. Faithful minimal
          port: owner-anchor the tooltip, draw tooltipTitle then tooltipText.

     GUARDED: a real client global (or an earlier slice) always wins
     (`if type(rawget(_G,X)) ~= ...`). Loads BEFORE fw_templates.xml (see
     !LoomShim.toc) so the template OnLoad/OnClick closures resolve SOUNDKIT and
     GameTooltip_GenericTooltip at the moment they run.

     Lua 5.1, BOM-free, load-safe at file scope.
]]

local _G = _G

-- ===========================================================================
-- 1) SOUNDKIT  — modern sound-constant table → real 3.3.5 sound-name strings.
--    PlaySound on 3.3.5 accepts the string name; passing these through works.
--    A default ("igMainMenuOptionCheckBoxOn") backs any key not enumerated here
--    so an unknown SOUNDKIT.* never resolves to nil (PlaySound(nil) errors).
-- ===========================================================================

if type(rawget(_G, "SOUNDKIT")) ~= "table" then
    local DEFAULT_SOUND = "igMainMenuOptionCheckBoxOn"

    -- modern SOUNDKIT key  ->  stock 3.3.5 SoundEntries name. Chosen to match the
    -- intent of each callsite (UI clicks, tab swaps, page turns, transmog apply).
    local MAP = {
        -- generic UI clicks / tab navigation
        CHAT_SCROLL_BUTTON          = "igMainMenuOptionCheckBoxOn",
        UCHATSCROLLBUTTON           = "igMainMenuOptionCheckBoxOn",  -- (typo'd alias seen in a bundled file)
        CHARACTER_SHEET_TAB         = "igCharacterInfoTab",
        IG_CHARACTER_INFO_TAB       = "igCharacterInfoTab",
        IG_MAINMENU_OPTION          = "igMainMenuOption",
        IG_MAINMENU_OPTION_CHECKBOX_ON  = "igMainMenuOptionCheckBoxOn",
        IG_MAINMENU_OPTION_CHECKBOX_OFF = "igMainMenuOptionCheckBoxOff",
        GS_TITLE_OPTION_OK          = "gsTitleOptionOK",

        -- page turning (wardrobe grid prev/next)
        ABILITIES_TURN_PAGEA        = "igAbiltyPageTurn",
        ABILITIES_TURN_PAGEB        = "igAbiltyPageTurn",
        IG_ABILITY_PAGE_TURN        = "igAbiltyPageTurn",

        -- transmogrify apply (no dedicated 3.3.5 sound; use the enchant/cast cue)
        UI_TRANSMOGRIFY_APPLY       = "ItemEnchantmentSuccessGood",
        UI_TRANSMOGRIFY_UNDO        = "igMainMenuOptionCheckBoxOff",

        -- void-storage style deposit/undo/redo/unlock cues used by the wardrobe
        -- staging UX (deposit ~ pick up, undo/redo ~ put down, unlock ~ open).
        UI_VOIDSTORAGE_DEPOSIT      = "igBackPackCoinSelect",
        UI_VOIDSTORAGE_WITHDRAW     = "igBackPackCoinSelect",
        UI_VOIDSTORAGE_UNDO         = "igMainMenuOptionCheckBoxOff",
        UI_VOIDSTORAGE_REDO         = "igMainMenuOptionCheckBoxOn",
        UI_VOIDSTORAGE_UNLOCK       = "igBackPackOpen",
        UI_VOIDSTORAGE_CONTRACT     = "igBackPackClose",

        -- misc UI cues some bundled panels reference
        UI_BNET_TOAST               = "igQuestLogOpen",
        ITEM_REPAIR                 = "ITEM_REPAIR",
        LOOT_WINDOW_OPEN_EMPTY      = "LOOTWINDOWOPENEMPTY",
        UI_BUTTON_PRESS             = "igMainMenuOption",
    }

    _G.SOUNDKIT = setmetatable(MAP, {
        __index = function() return DEFAULT_SOUND end,
    })
end

-- ===========================================================================
-- 2) GameTooltip_GenericTooltip(frame, anchor)  — Cata+ helper, faithful port.
--    Anchors GameTooltip to the owning frame and draws its .tooltipTitle +
--    .tooltipText (the wardrobe transmog-toggle buttons set these in OnShow).
--    Guarded so a real client/earlier-slice definition wins.
-- ===========================================================================

if type(rawget(_G, "GameTooltip_GenericTooltip")) ~= "function" then
    function GameTooltip_GenericTooltip(frame, anchor)
        if not frame then return end
        GameTooltip:SetOwner(frame, anchor or "ANCHOR_RIGHT")
        if frame.tooltipTitle then
            GameTooltip:SetText(frame.tooltipTitle, 1, 1, 1, 1, true)
        end
        if frame.tooltipText then
            GameTooltip:AddLine(frame.tooltipText, nil, nil, nil, true)
        end
        GameTooltip:Show()
    end
end

-- GameTooltip_Hide is native on 3.3.5; provide a guarded fallback only if a future
-- trimmed client ever lacks it (the wardrobe binds it via <OnLeave function=...>).
if type(rawget(_G, "GameTooltip_Hide")) ~= "function" then
    function GameTooltip_Hide()
        GameTooltip:Hide()
    end
end
