-- Ordered by the CoAC ChrClasses ID, not by the enum's historical internal name.
local motifs = {
    {"Iron", "Vanguard"},
    {"Hallowed", "Justicar"},
    {"Wild", "Stalker"},
    {"Veiled", "Cutthroat"},
    {"Sacred", "Confessor"},
    {"Runebound", "Deathlord"},
    {"Totemic", "Stormcaller"},
    {"Arcane", "Magister"},
    {"Nether", "Hexbinder"},
    {"Unbound", "Paragon"},
    {"Verdant", "Shapekeeper"},
    {"Savage", "Ravager"},
    {"Voodoo", "Hexspeaker"},
    {"Fel", "Glaivebearer"},
    {"Ashen", "Inquisitor"},
    {"Tempest", "Thunderlord"},
    {"Xorothian", "Dreadknight"},
    {"Stone", "Aegis"},
    {"Consecrated", "Crusader"},
    {"Sanguine", "Arcanist"},
    {"Thorn", "Trailwarden"},
    {"Timeless", "Epochweaver"},
    {"Grave", "Lichbinder"},
    {"Cinder", "Flameweaver"},
    {"Twilight", "Harbinger"},
    {"Astral", "Stargazer"},
    {"Solar", "Lightbringer"},
    {"Clockwork", "Artificer"},
    {"Venom", "Fangcaller"},
    {"Umbral", "Soulreaver"},
    {"Primal", "Beastlord"},
    {"Glyphforged", "Runesmith"},
}
local names = {
    [8] = { [1] = "Spellblade" },
    [1] = { [8] = "Runebreaker" },
    [23] = { [17] = "Xorothian Lichlord" },
    [17] = { [23] = "Graveforged Dreadknight" },
}
function LoomPairName(primary, secondary)
    if primary == secondary or not motifs[primary] or not motifs[secondary] then return nil end
    return (names[primary] and names[primary][secondary]) or
        (motifs[secondary][1] .. " " .. motifs[primary][2])
end
