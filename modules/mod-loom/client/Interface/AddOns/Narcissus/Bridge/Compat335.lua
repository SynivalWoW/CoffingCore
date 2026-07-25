--[[ Bridge/Compat335.lua — CoffingQuest retroport (Narcissus -> WotLK 3.3.5a)

    Small Narcissus-side compatibility layer for the 3.3.5 build:

    1) Stub mixins for frames that ship inside KEPT XML but whose backing Lua
       lives in Tier-C modules cut from the TOC (see "[CQ v1 Tier-C]" lines in
       Narcissus.toc). The frames still exist (hidden, inert) so nothing else
       nil-errors; the real feature stays cleanly disabled.

    Retail-API shims live in !LoomShim (shim.lua / retail_widgets.lua); the
    version seam lives in API/APITransition_WOTLK.lua. Only Narcissus-specific
    glue belongs here.
]]

local function noop() end

-- Modules\Competitive\MythicPlus.lua (Tier C: retail M+/keystones) defines the
-- mixin for NavBar's ChallengeFrame.OwnedInfo. Inert stand-in: the keystone
-- badge simply never populates.
if not NarciOwnedKeystoneFrameMixin then
    NarciOwnedKeystoneFrameMixin = {
        OnLoad = noop,
        OnEnter = noop,
        OnLeave = noop,
        OnEvent = noop,
        Update = noop,
        SetKeystone = noop,
    }
end
