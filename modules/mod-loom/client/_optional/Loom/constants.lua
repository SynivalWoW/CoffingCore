--[[ Loom — constants for the Paragon skill tree.
     Internal identifier names (MAX_SOUL_ASHES, soulAshes, spellID) are kept so
     the ported skill-tree Lua needs no churn; user-facing text says "Rune
     Embers". ]]
Loom = Loom or {}

Loom.Constants = {
    -- Hard cap on a character's total Rune Embers (mirrors the server
    -- Loom.Embers.MaxLifetime / character_loom_embers.lifetime cap).
    MAX_SOUL_ASHES = 216923860,
}

-- Milestone rewards: crossing N lifetime Rune Embers grants spellID. These are
-- custom spell IDs; they take effect once ported in the DBC pass (server task).
Loom.SoulAshesMilestones = {
    { soulAshes = 1000000,   spellID = 101259 },
    { soulAshes = 2000000,   spellID = 101260 },
    { soulAshes = 25000000,  spellID = 101261 },
    { soulAshes = 100000000, spellID = 101262 },
}
