-- CoffingQuest opener for the ported Ascension transmog Wardrobe (STANDALONE window).
--
-- The panel is AppearanceWardrobeFrame, parented (in XML) to the !LoomShim-provided
-- global "Collections" host frame. Showing the host surfaces the wardrobe (the host's
-- OnShow registers + shows it); the panel's own CloseButton does HideUIPanel(Collections).
--
-- This file turns the host into a proper free-standing window: movable (drag the
-- wardrobe's title bar), Escape-closable, and self-arming the background catalog
-- prefetch on first open. It deliberately does NOT touch LoomHub.lua — the window is
-- launched only via its own slash commands / the LoomOpenAscensionWardrobe() global.

local function EnsureStandaloneChrome()
    local host = Collections
    if not host or host.__loomStandaloneWired then return end
    host.__loomStandaloneWired = true

    -- Movable host: dragging it moves the wardrobe (the wardrobe is anchored to the
    -- host's BOTTOM in XML, so the whole window travels together).
    host:SetMovable(true)
    host:SetClampedToScreen(true)

    -- Escape-close: register the host so the stock UISpecialFrames handler hides it.
    -- Guard against duplicate registration across re-opens / reloads.
    local already = false
    for i = 1, #UISpecialFrames do
        if UISpecialFrames[i] == "Collections" then already = true break end
    end
    if not already then
        tinsert(UISpecialFrames, "Collections")
    end

    -- Make the wardrobe's title bar a drag handle for the host. The wardrobe frame
    -- (AppearanceWardrobeFrame) inherits RaisedPortraitFrameTemplateNoBackground, whose
    -- top strip is the TitleBg texture; we drive the host's movement from the wardrobe.
    local wf = rawget(_G, "AppearanceWardrobeFrame")
    if wf and not wf.__loomDragWired then
        wf.__loomDragWired = true
        wf:EnableMouse(true)
        wf:RegisterForDrag("LeftButton")
        wf:SetScript("OnDragStart", function() host:StartMoving() end)
        wf:SetScript("OnDragStop", function() host:StopMovingOrSizing() end)
    end
end

local function ShowWardrobe()
    if not Collections then
        if DEFAULT_CHAT_FRAME then
            DEFAULT_CHAT_FRAME:AddMessage("|cffff5555[Wardrobe]|r Collections host missing — is !LoomShim loaded?")
        end
        return
    end
    Collections:Show()
    if AppearanceWardrobeFrame and not AppearanceWardrobeFrame:IsShown() then
        AppearanceWardrobeFrame:Show()
    end
    EnsureStandaloneChrome()

    -- First open: arm the sequential background prefetch of every appearance category
    -- so browsing is instant after the initial load (the shim heal-ticker drives it).
    if C_AppearanceCollection and C_AppearanceCollection.StartBackgroundPrefetch then
        C_AppearanceCollection.StartBackgroundPrefetch()
    end
end

local function ToggleWardrobe()
    if not Collections then
        if DEFAULT_CHAT_FRAME then
            DEFAULT_CHAT_FRAME:AddMessage("|cffff5555[Wardrobe]|r Collections host missing — is !LoomShim loaded?")
        end
        return
    end
    if Collections:IsShown() then
        Collections:Hide()
    else
        ShowWardrobe()
    end
end

-- Standalone launcher slash commands. The native LoomWardrobe addon is RETIRED
-- (its UI + slash registration no longer load — see LoomWardrobe.toc), so this
-- addon (ported from Ascension's Appearance UI, now CoffingQuest's Wardrobe)
-- now OWNS the primary transmog verbs as well as its own distinct names:
--   /wardrobe, /xmog          (primary — inherited from the retired native addon)
--   /collections              (the retail-style name for this panel)
--   /awardrobe                (kept as an alias from the original port)
--   /cqwardrobe, /transmog2   (kept for back-compat with the prior session)
SLASH_CQWARDROBE1 = "/wardrobe"
SLASH_CQWARDROBE2 = "/xmog"
SLASH_CQWARDROBE3 = "/collections"
SLASH_CQWARDROBE4 = "/awardrobe"
SLASH_CQWARDROBE5 = "/cqwardrobe"
SLASH_CQWARDROBE6 = "/transmog2"
SlashCmdList["CQWARDROBE"] = ToggleWardrobe

-- Global the Loom Hub (or any addon) can call to open the Ascension wardrobe window.
function LoomOpenAscensionWardrobe()
    ShowWardrobe()
end
