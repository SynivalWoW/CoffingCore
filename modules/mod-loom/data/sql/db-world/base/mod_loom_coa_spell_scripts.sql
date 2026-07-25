-- CoffingQuest — CoA per-node spell-script links (mod-loom LoomCoA_scripts.cpp).
-- Only nodes whose behaviour is implemented in C++ need a row here; the direct
-- damage/heal actives and simple stat passives work straight from Spell.dbc.
-- The proc passives/signatures also need DBC ProcFlags/ProcChance (set by the injector).
-- Run against acore_world.

DELETE FROM `spell_script_names` WHERE `spell_id` IN
 (260904,260405,260505,260205,260004,260104,260503,260504,260002,260304,
  260008,260108,260208,260308,260408,260508);
INSERT INTO `spell_script_names` (`spell_id`, `ScriptName`) VALUES
(260904, 'spell_coa_worldsoul_surge'),    -- hub passive: +10% haste
(260405, 'spell_coa_seismic_retort'),     -- Stone: taken-damage -> quake attacker
(260505, 'spell_coa_devour'),             -- Void: crit -> heal % max HP
(260205, 'spell_coa_lifebind'),           -- Life: healing echoes to lowest-HP ally
(260004, 'spell_coa_living_flame'),       -- Flame signature: Kindling -> Combust
(260104, 'spell_coa_titanic_resolve'),    -- Order signature: Order stacks -> absorb
(260503, 'spell_coa_corrupting_touch'),   -- Void: periodic dmg -> Madness
(260504, 'spell_coa_embrace_void'),       -- Void signature: high Madness -> bonus dmg
(260002, 'spell_coa_ember_veins'),        -- Flame: spread Fire DoT
(260304, 'spell_coa_stormflow'),          -- Tempest signature: storm arc
-- Tier-7 capstones (one per Aspect). Need DBC ProcFlags on their stub spells:
-- Sulfuras/Eye = DEAL_DAMAGE, Bulwark/Avatar = TAKE_DAMAGE, Bloom = DEAL_HELPFUL,
-- Voice = DEAL_DAMAGE (script gates on crit hit-mask).
(260008, 'spell_coa_heart_of_sulfuras'),  -- Flame capstone: max Kindling + Combust + burst
(260108, 'spell_coa_keepers_bulwark'),    -- Order capstone: auto titan-forged absorb when wounded
(260208, 'spell_coa_worldheart_bloom'),   -- Life capstone: group-wide healing echo
(260308, 'spell_coa_eye_of_the_storm'),   -- Tempest capstone: chaining storm arc
(260408, 'spell_coa_avatar_of_deepholm'), -- Stone capstone: amplified retort vs all attackers
(260508, 'spell_coa_voice_old_gods');     -- Void capstone: crit devour + Madness
