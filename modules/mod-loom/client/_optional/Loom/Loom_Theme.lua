--[[ Loom_Theme.lua — CoffingQuest Design System tokens for the in-game UI.
     Shared by every Loom subsystem so the suite stays visually consistent.
     RGB values are 0..1 (WoW API form) converted from colors_and_type.css;
     `hex*` are |cffRRGGBB bodies for inline text coloring. ]]
Loom = Loom or {}

Loom.Theme = {
    -- Brand display font (Warcraft-style). Tiny sizes stay on system fonts.
    font = "Interface\\AddOns\\Loom\\assets\\fonts\\LifeCraft_Font.ttf",

    -- Stone & iron (chrome)
    stone950 = { 0.055, 0.051, 0.071 }, -- #0e0d12 panel back
    stone800 = { 0.122, 0.110, 0.145 }, -- #1f1c25 tooltip back
    stone400 = { 0.478, 0.447, 0.502 }, -- #7a7280 muted / locked

    -- Gold filigree (currency, ornament, in-progress)
    gold300  = { 1.000, 0.788, 0.290 }, -- #ffc94a
    gold500  = { 0.839, 0.659, 0.220 }, -- #d6a838 hero gold / borders
    gold700  = { 0.522, 0.373, 0.090 }, -- #855f17 default border

    -- Accents
    saronite300 = { 0.255, 1.000, 0.478 }, -- #41ff7a affordable / maxed (green)
    arcane400   = { 0.639, 0.208, 0.933 }, -- #a335ee keystone / apex (epic)
    frost400    = { 0.298, 0.761, 1.000 }, -- #4cc2ff frost accent
    blood300    = { 0.941, 0.263, 0.180 }, -- #f0432e warning
    fg1         = { 0.910, 0.890, 0.929 }, -- #e8e3ed primary text

    -- Inline-text hex bodies
    hexGold  = "ffc94a",
    hexFrost = "4cc2ff",
    hexGreen = "41ff7a",
    hexFg    = "e8e3ed",
    hexMuted = "7a7280",
}
