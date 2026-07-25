--[[ ParagonGraph.lua  — LoomParagon
     Deterministic per-class PoE2-style passive-tree generator.
     Direct Lua port of the Design System's ParagonGraph.jsx (window.buildParagonGraph).

     SHARED FILE: an identical copy is deployed server-side (lua_scripts) so the
     server validates allocations against the exact same graph the client renders.
     One source of truth -> client/server can never desync.

     Public API (global, addon-and-Eluna-safe):
       LoomParagon_BuildGraph(classToken)  -> { nodes=..., edges=..., viewBox=... }
       LoomParagon_SPEC                      -> the raw spec content table
     where classToken is the non-localized WoW class token, e.g. "DEATHKNIGHT".

     Node = { id, kind, x, y, text, [desc], [branch], [color], [ring] }
       kind = "start" | "small" | "notable" | "keystone" | "jewel"
     Edge = { a, b }  (node id strings)
]]

local NODE_COST   = { start = 0, small = 1, notable = 3, keystone = 8, jewel = 2 }
local NODE_RADIUS = { start = 28, small = 9, notable = 16, keystone = 24, jewel = 14 }

-- ---------------------------------------------------------------------------
-- Compact spec content (verbatim from ParagonGraph.jsx)
-- ---------------------------------------------------------------------------
local SPEC = {
  -- DEATH KNIGHT
  Deathknight_blood = { label = "Blood", color = "#c41e3a",
    smalls = {"+3% Max HP","+200 Armor","+5% Death Strike heal","+4% Parry","+50 Sta","+8 RP on crit","+5% Bone Shield dur","+3% DR <50% HP","+4% Heart Strike","+2% Dodge","+5% Vamp Blood absorb","+1 Bone Shield charge","+6% Threat","+3% Rune Tap heal","+8% Marrowrend","+3% Str","+5% Rune refund","+4% Blood Boil","+60 AP","+10% bleed dmg taken","+5% Will of Necropolis","+4% Anti-Magic Shell","+3% leech","+5% Sanguine Ground","+4% Improved Death Strike","+5% Bone Shield mit","+3% Heart Strike heal","+4% Blood Plague","+3% Crit"},
    notables = {{"Coffinguard","Blood Shield absorbs 40% more damage."},{"Wraithmail","Vampiric Blood grants +10% damage reduction."},{"Marrowdrinker","Death Strike heals 25% more at full Bone Shield."},{"Plate of the Damned","Gain 8% of Stamina as Strength."},{"Crimson Vow","Heart Strike refunds a Death Rune on crit."}},
    keystones = {{"The Mourning Frost","At 0 HP, become a Ghoul of yourself for 12s, then revive at 30%. 1/hr."},{"Sanguine Cycle","Crits return a Rune. Death Strike consumes a Bone Shield to triple its heal."}} },
  Deathknight_frost = { label = "Frost", color = "#4cc2ff",
    smalls = {"+4% Frost dmg","+5% Rime proc","+3% Frost crit","+12 wpn dmg runic","+5% Howling Blast slow","+3% spell haste","+4% Frost vuln","+6% KM duration","+2% Crit dmg","+3% Obliterate","+4% Frost Strike","+5% chilled dmg","+25 Hit","+10 RP on crit","+3% 2H dmg","+4% Icy Talons","+6% Frost mastery","+3% Frost Fever","+5% Empower Rune Weapon","+4% Improved Frost Pres","+3% Glacier Rot","+5% Threat of Thassarian","+4% Subversion","+3% Annihilation","+5% Hungering Cold","+4% Improved Icy Touch","+3% Lichborne","+4% Tundra Stalker","+5% Black Ice"},
    notables = {{"Lichbrand","Frost spell costs -15. Howling Blast CD -1.5s."},{"Hoarfrost","Auto-attacks 15% chance to spread Frost Fever."},{"Glacier Reborn","Pillar of Frost lasts +4s, +6% haste."},{"Wintersong","Frost Strike consumes Frost Fever to deal 3x dmg."},{"Killing Edge","KM procs always crit; +30 RP each crit."}},
    keystones = {{"Lich King's Pyre","On lethal dmg become invuln + 12yd burst kills <30% HP. 4m CD."},{"Coffin of Cold","Frost spells cost no Runes; every 4th summons a Coffin Wraith for 8s."}} },
  Deathknight_unholy = { label = "Unholy", color = "#41ff7a",
    smalls = {"+5% disease dmg","+8% ghoul dmg","+10% Crypt Fever","+3% vs diseased","+5% Apoc duration","+4% Scourge Strike","+3% rune refund","+50 AP","+4% Death Coil","+5% disease tick","+200 armor","+8% Festering Wound","+3% RP gen","+5% Wandering Plague","+4% Bloodworm spawn","+3% melee haste","+10% dmg <35% HP","+5% Army duration","+4% Necrotic Plague","+3% leech","+5% Reaping","+4% Improved Ghoul","+3% Magic Suppression","+4% Outbreak","+5% Plague Strike","+3% Anti-Magic Zone","+4% Vile Contagion","+5% Soul Reaper","+3% Defile"},
    notables = {{"Bonemarrow Brand","Apocalypse summons +1 ghoul; +4s duration."},{"Choleric Bloom","Diseases tick 30% faster <50% HP."},{"Withering Curse","Diseased enemies take +5% all dmg."},{"Festering Brand","Each Wound burst grants +3% dmg, stacks 5x."},{"Carrion Wind","Death Coil refunds 20 RP on killing blow."}},
    keystones = {{"Open the Coffin","Diseases on dying enemy detonate 200% wpn dmg in 10yd."},{"Risen Host","Permanently summon a second ghoul; both inherit 30% of your stats."}} },

  -- DRUID
  Druid_balance = { label = "Balance", color = "#a335ee",
    smalls = {"+4% Arcane","+4% Nature","+5% Wrath crit","+5% Starfire crit","+3% Insect Swarm","+3% Moonfire","+25 Hit","+6% Eclipse dur","+4% Solar","+4% Lunar","+3% spell crit","-2s Starsurge CD","+5% Moonkin dmg","+50 Spirit","+3% haste","+4% to Moonfired","+5% Earth & Moon","+3% Lunar Shower","+50 SP","+4% Eclipse meter","+5% Force of Nature","+3% Typhoon range","+4% Solar Beam","+3% Stellar Drift","+5% Improved Starfall","+4% Improved Starfire","+3% Lunar Justice","+5% Owlkin Frenzy","+4% Dreamstate"},
    notables = {{"Lunar Edge","Starsurge 25% to not consume Eclipse."},{"Solar Crown","Wrath generates +4% Eclipse."},{"Sunfire Brand","Moonfire ticks 10% chance to refresh."},{"Owl-Eye Vigil","Crits during Eclipse grant 5% haste 6s."},{"Force of the Grove","Force of Nature summons +1 treant."}},
    keystones = {{"Hand of Elune","Lunar makes Starfire instant; Solar makes Wrath instant."},{"Hidden Grove","Insect Swarm & Moonfire spread to all in 8y on target death."}} },
  Druid_feral = { label = "Feral", color = "#ff7c0a",
    smalls = {"+5% Cat dmg","+5% Bear dmg","+4% bleed","+3% Dodge","+200 armor","+4% Mangle","+5% Rake","+50 AP","+3% Energy regen","+5% Rip dur","+4% FB dmg","+3% melee haste","+5% Rip refresh","+5% Shred behind","+3% leech in Cat","+5% Roar bonus","+4% Tigers Fury","+3% combo refund","+8% Berserk dur","+5% Lacerate","+50 Agility","+4% Pulverize","+3% Improved Mangle","+5% Predatory Strikes","+4% Heart of the Wild","+3% Survival Instincts","+5% Brutal Impact","+3% Feral Aggression","+4% Primal Fury"},
    notables = {{"Claw of the Pack","Cat auto-attacks 8% chance to grant a combo."},{"Hide of the Tauren","Bear +12% damage reduction."},{"Bloodied Maw","Rip refreshes <25% HP."},{"Predator's Eye","Stealth attacks generate 2 combos."},{"Thornlung","Thorns +30% dmg, double vs bleeding."}},
    keystones = {{"Heart of the Pack","You permanently grant Pack Leader: 5% dmg & 5% leech to party."},{"Moonglade Reborn","Shifting to Cat refunds 40% cost + 4s guaranteed crit."}} },
  Druid_resto = { label = "Resto", color = "#41ff7a",
    smalls = {"+5% healing","+3% spell crit","+50 SP","+5% Rejuv dur","+4% Lifebloom","+5% Wild Growth","+3% mana regen","+4% Healing Touch","+5% Regrowth crit","+3% spell haste","+5% Nourish","+4% Tranq","+3% HoT refresh on crit","+5% Swiftmend","+4% Living Seed","+5% Tree dur","+3% Innervate","+4% NS reset","+5% Genesis","+3% heal <35% HP","+50 Spirit","+4% Symbiosis","+3% Wild Mushroom","+5% Cenarion Ward","+4% Empowered Touch","+3% Heart of the Wild","+5% Soul of the Forest","+3% Naturalist","+4% Master Shapeshifter"},
    notables = {{"Roots of Eternity","Rejuv +4s, ticks 10% faster."},{"Mistwarden","Wild Growth +20% <50% HP."},{"Lifegiver","Lifebloom bloom AoE heals 50% nearby."},{"Mossheart","Swiftmend leaves a 4s Efflorescence."},{"Stillwater","Tranq doesn't break on damage."}},
    keystones = {{"Heart of the Wild","In Tree, HoTs 100% stronger and apply Mastery to party."},{"Renewal of Cenarius","Direct heals leave 6s Rejuv. Stacks 3."}} },

  -- HUNTER
  Hunter_beast = { label = "Beast", color = "#aad372",
    smalls = {"+5% pet dmg","+4% pet HP","+3% Cobra Shot","+50 AP","+5% Arcane Shot","+4% Kill Cmd","+3% Focus regen","+5% pet crit","+4% BW dur","+5% Frenzy","+3% Focus refund","+5% MS","+4% pet armor","+5% Aspect Wild","+3% Wild Hunt","+4% Stampede","+5% pet crit dmg","+3% range haste","+4% Mend Pet","+5% Spirit Beast","+25 Hit","+4% Beast Cleave","+3% Improved Mend Pet","+5% Bestial Discipline","+4% Pathfinding","+3% Lone Wolf bonus","+5% Animal Handler","+4% Improved Aspect of the Hawk","+3% Improved Tracking"},
    notables = {{"Bond of the Wild","Mend Pet heals you equally."},{"Pack of Loyal","Stampede pets +25% dmg."},{"Crimson Tooth","Kill Cmd refreshes on Arcane Shot <35%."},{"Sigil of the Beast","BW CD -30s."},{"Heart of the Marsh","Pet leech 12% (from 5%)."}},
    keystones = {{"Companion's Wound","Pet dying instantly revives at full HP + 30% dmg 12s."},{"Lord of the Wilds","Permanently maintain a 2nd pet mirroring commands."}} },
  Hunter_marksman = { label = "MM", color = "#ffc94a",
    smalls = {"+5% Aimed Shot","+3% ranged crit","+50 AP","+4% Steady Shot","+3% ranged haste","+5% Chimera Shot","+4% Arcane Shot","+3% Focus refund","+5% Hawk","+4% Serpent Sting","+5% Silencing dur","+3% armor pen","+4% Imp Steady","+5% Marked for Death","+3% Chimera reset","+5% Concussive dur","+4% Wild Quiver","+3% range","+50 wpn dmg","+5% Aimed crit dmg","+4% Careful Aim","+3% Improved Steady","+5% Posthaste","+4% Sniper Training","+3% Master Marksman","+5% Bombardment","+4% Crack Shot","+3% Termination","+5% Patient Sniper"},
    notables = {{"Eagle's Eye","Aimed instant after crit."},{"Heartstrike Sniper","Chimera refreshes Sting + 14 Focus."},{"Steady Hand","Steady casts 20% faster at max Focus."},{"Marked Quarry","MfD +5% dmg, +4s."},{"Sniper Training","Standing 3s grants 12% dmg 6s."}},
    keystones = {{"Frozen Arrow","Aimed also fires Frost-bolt for +80% dmg."},{"One With the Bow","Steady resets Rapid Fire & Chimera every 4th cast."}} },
  Hunter_survival = { label = "Surv", color = "#c69b6d",
    smalls = {"+5% Explosive Shot","+4% Black Arrow","+5% trap dmg","+3% ranged crit","+50 AP","+4% LnL proc","+3% Focus refund","+5% Wyvern dur","+4% Cobra Shot","+5% Hunter Mark","+3% parry","+5% Counterattack","+4% trap CD reset","+5% Serpent Spread","+3% bleed","+5% Mongoose Bite","+4% melee haste","+3% Disengage","+5% Snake Trap","+4% Frost Trap","+25 Hit","+5% T.N.T","+3% Resourcefulness","+4% Survival Tactics","+5% Improved Tracking","+4% Hunter vs Wild","+3% Pathfinding","+5% Trap Mastery","+4% Survival Instincts"},
    notables = {{"Trapsmith","Traps arm instantly, +50% radius."},{"Marsh-Spitter","Explosive ticks AoE 6y."},{"Fang of the Pack","Black Arrow refreshes on LnL."},{"Camo Hunter","Camo breaks 100% slower; first attack 2x."},{"Snake-Eye Vigil","Snake Trap snakes +50% dmg."}},
    keystones = {{"One With the Wilds","Traps detonate twice; second deals 75% + bleed."},{"Heart of the Hunt","Explosive chains to 3 targets; crits refund 8 Focus."}} },

  -- MAGE
  Mage_arcane = { label = "Arcane", color = "#a335ee",
    smalls = {"+5% Arcane","+3% spell crit","+50 SP","+5% Arcane Blast","+4% mana regen","+3% spell haste","+5% AM dmg","+4% AB dmg","+5% AP dur","+3% Mage Armor regen","+4% Slow dur","+5% Mana Shield","+4% AM reset","+3% AB haste/stack","+5% PoM reset","+4% Counterspell dur","+5% Spellsteal dur","+3% Poly refresh","+4% Evo tick","+5% Mirror Image","+25 Hit","+4% Improved Counterspell","+3% Arcane Concentration","+5% Arcane Empowerment","+4% Arcane Subtlety","+3% Arcane Stability","+5% Arcane Meditation","+4% Magic Absorption","+3% Improved Blink"},
    notables = {{"Crown of Tirisfal","AB stacks last +4s."},{"Manabound","Evo restores 20% party mana."},{"Echoed Cast","AM fires +1 missile per AB stack."},{"Sigil of Kirin Tor","Slow -8% target dmg."},{"Mirrored Self","Mirror Images +30% dmg, +6s."}},
    keystones = {{"Sunwell's Heart","AB costs no mana above 70%."},{"Convergence","Every 60s, next spell duplicates free."}} },
  Mage_fire = { label = "Fire", color = "#ff7c0a",
    smalls = {"+5% Fire","+4% Fireball","+5% Pyroblast","+3% spell crit","+50 SP","+5% Living Bomb","+4% Hot Streak","+3% spell haste","+5% Combustion dur","+4% Scorch","+3% Improved Fireball","+5% Flamestrike","+4% Dragons Breath","+3% Critical Mass","+5% Ignite tick","+4% Pyro reset","+5% Blazing Speed","+3% Combustion mana","+4% Molten Armor","+5% Impact spread","+25 Hit","+4% Improved Fire Blast","+3% Master of Elements","+5% Burning Soul","+4% Pyromaniac","+3% Firestarter","+5% World in Flames","+4% Cauterize","+3% Improved Scorch"},
    notables = {{"Heart of the Phoenix","Combustion refreshes all DoTs."},{"Pyrechill","Pyroblast crits refresh Living Bomb."},{"Magma Stride","Blazing Speed +4s, +15% dmg."},{"Furnace Brand","Ignite +50% if Living Bomb up."},{"Crown of Flames","Hot Streak grants instant Pyro + 6% haste 8s."}},
    keystones = {{"Sunfury's Inheritance","Pyro crits 30% chance refund + reset."},{"Living Inferno","Spell crits spread Living Bomb to nearby."}} },
  Mage_frost = { label = "Frost", color = "#3fc7eb",
    smalls = {"+5% Frost","+4% Frostbolt","+5% Ice Lance","+3% spell crit","+50 SP","+5% Water Ele dmg","+4% FoF proc","+3% spell haste","+5% Frost Nova","+4% Cone of Cold","+5% Shatter crit","+3% Ice Barrier","+5% Blizzard slow","+4% Brain Freeze","+5% Deep Freeze","+3% Frostfire","+4% Cold Snap reset","+5% Ice Block","+3% MS","+5% Mage Armor","+25 Hit","+4% Improved Frostbolt","+3% Permafrost","+5% Piercing Ice","+4% Frost Channeling","+3% Empowered Frostbolt","+5% Reactive Barrier","+4% Glacier Reborn","+3% Improved Water Ele"},
    notables = {{"Crown of Northrend","Brain Freeze grants FoF."},{"Frostfire Brand","Frostbolt 30% chance secondary bolt."},{"Glacial Mastery","Ice Lance 3x on Frozen."},{"Heart of Winter","Water Ele Freeze CD -12s."},{"Shattering Eye","Deep Freeze +50% dmg, refunds 30% mana."}},
    keystones = {{"Lich King's Tear","Frostbolt crits 25% chance to summon Wraith 6s."},{"Eternal Winter","Water Ele permanent; Freeze applies Deep Freeze on frozen."}} },

  -- PALADIN
  Paladin_holy = { label = "Holy", color = "#f0c75e",
    smalls = {"+5% heal","+4% Holy Light","+5% Flash of Light","+3% spell crit","+50 SP","+5% Holy Shock","+4% Beacon range","+3% spell haste","+5% Divine Light","+4% Word of Glory","+3% mana regen","+5% LoH CD","+4% Sacred Shield","+5% Holy Radiance","+3% aura range","+4% Light's Grace","+5% IoL proc","+3% Divinity","+4% HoPo gen","+5% Eternal Flame","+25 Hit","+4% Speed of Light","+3% Tower of Radiance","+5% Daybreak","+4% Sacred Cleansing","+3% Conviction","+5% Last Word","+4% Judgements of the Pure","+3% Improved Lay on Hands"},
    notables = {{"Crown of St Albus","Holy Light -20% mana."},{"Beaconlight","Beacon transfers 100% of overheals."},{"Light's Vow","Holy Shock 25% to not consume CD."},{"Sanctified Flame","Eternal Flame AoE heals 30% nearby."},{"Hand of Naaru","LoH CD -4 min."}},
    keystones = {{"Tirion's Reach","Beacon affects 2 targets, each 50%."},{"Inquisitor's Light","Crit heals grant IoL, stacks 3."}} },
  Paladin_prot = { label = "Prot", color = "#9ed3ff",
    smalls = {"+5% block","+200 armor","+5% Shield of the Righteous","+3% Avenger's Shield","+50 Sta","+4% Holy Shield","+3% parry","+5% Hammer of Righteous","+4% Sacred Shield","+3% threat","+5% Consecration","+4% Judgement","+5% HoPo from dmg","+3% spell DR","+4% WoG absorb","+5% Divine Protection","+3% Reckoning","+5% Ardent Defender","+4% Hand of Reckoning","+3% block value","+25 Hit","+4% Improved Hammer of Justice","+3% Toughness","+5% Sacred Duty","+4% Guardian's Favor","+3% Divine Sacrifice","+5% Improved Devotion Aura","+4% Improved Concentration Aura","+3% Anticipation"},
    notables = {{"Aegis of Light","Sacred Shield refreshes on block."},{"Crusader's Vow","AS hits +2 targets."},{"Bulwark of Naaru","SotR -8% dmg taken 4s."},{"Hammer Vigil","HotR applies Weakened Blows 12s."},{"Stoneblessed","Ardent Defender heals 30% if triggered."}},
    keystones = {{"Steward's Mantle","During Div Protection, auto-attacks generate HoPo."},{"Lawbringer","Hammer of Wrath usable any target, refunds HoPo."}} },
  Paladin_ret = { label = "Ret", color = "#f48cba",
    smalls = {"+5% TV","+4% Crusader Strike","+50 AP","+3% melee crit","+5% Divine Storm","+4% Exorcism","+3% HoPo gen","+5% Judgement","+4% TV HoPo refund","+5% Inquisition","+3% melee haste","+5% HoW","+4% Sanctity haste","+3% Repentance","+5% Seal","+4% Art of War","+3% Avenging Wrath","+5% Zealotry","+4% Sheath of Light","+5% Selfless Healer","+25 Hit","+4% Improved Crusader Strike","+3% Sanctified Wrath","+5% Communion","+4% Pursuit of Justice","+3% Eye for an Eye","+5% Vindication","+4% Improved Judgement","+3% Conviction"},
    notables = {{"Wrath of Naaru","AW +30% dmg first 6s."},{"Crimson Crusade","TV refreshes Inquisition."},{"Heart of Light","Exorcism crits refund HoPo."},{"Sunwalker","HoW usable >35% HP during AW."},{"Crusader's Pyre","Divine Storm heals 8% of dmg."}},
    keystones = {{"Wings of Liberation","AW grants flight for duration."},{"Hand of Ragnaros","TV dmg scales with missing HP."}} },

  -- PRIEST
  Priest_disc = { label = "Disc", color = "#fff7d6",
    smalls = {"+5% absorb","+4% PW Shield","+5% Penance","+3% spell crit","+50 SP","+5% Pain Suppression","+4% Inner Focus","+3% spell haste","+5% Atonement","+4% Borrowed Time","+3% Mental Agility","+5% Grace","+4% PoM bounces","+5% Barrier dur","+3% Strength of Soul","+4% Rapture mana","+5% Inner Will","+3% Divine Aegis","+4% Holy Nova","+5% Spirit Shell","+25 Hit","+4% Improved PWS","+3% Twin Disciplines","+5% Reflective Shield","+4% Soul Warding","+3% Power Infusion","+5% Train of Thought","+4% Divine Touch","+3% Evangelism"},
    notables = {{"Crown of Discipline","PWS no CD but +20% mana."},{"Borrowed Wings","BT 18% haste (was 12%)."},{"Atonement Brand","Atonement heals 2 allies."},{"Inner Sanctum","Spirit Shell +100% on tanks."},{"Pain Walker","Pain Suppression CD -30s."}},
    keystones = {{"Light's Veil","Crit heals shield 30% of value."},{"Word of Naaru","PWS no Weakened Soul <30% HP."}} },
  Priest_holy = { label = "Holy", color = "#f0c75e",
    smalls = {"+5% heal","+4% Greater Heal","+5% Flash Heal","+3% spell crit","+50 SP","+5% Renew dur","+4% CoH","+3% spell haste","+5% HW Serenity","+4% Lightwell charges","+3% mana regen","+5% PoH","+4% Guardian Spirit","+5% Chakra dur","+3% Holy Nova","+4% Echo of Light","+5% Inspiration","+3% Surge of Light","+4% Spirit of Redemption","+5% Body and Soul","+25 Hit","+4% Holy Concentration","+3% Empowered Healing","+5% Test of Faith","+4% Improved Renew","+3% Blessed Resilience","+5% Tome of Light","+4% Holy Specialization","+3% Improved Healing"},
    notables = {{"Crown of Conclave","CoH affects 6 targets."},{"Echo Chamber","Renew refreshes on FH crit."},{"Heart of Light","Lightwell +100% HP."},{"Sanctified Wrath","GS grants 4s interrupt immunity."},{"Vigil of Naaru","PoM bounces +1 time."}},
    keystones = {{"Eternal Grace","Spirit of Redemption +6s, move freely."},{"Hand of Elune","Crit heals refund 5% mana + SoL."}} },
  Priest_shadow = { label = "Shadow", color = "#a335ee",
    smalls = {"+5% Shadow","+4% SWP","+5% Mind Blast","+3% spell crit","+50 SP","+5% Vampiric Touch","+4% Mind Flay","+3% spell haste","+5% Shadowform","+4% Devouring Plague","+3% DoT refresh","+5% Dispersion","+4% Mind Spike","+5% Shadowfiend dur","+3% Vamp Embrace","+4% Mind Sear","+5% Empowered Shadow","+3% SWD","+4% Improved DP absorb","+5% Inner Fire","+25 Hit","+4% Twisted Faith","+3% Shadow Affinity","+5% Phantasm","+4% Sin and Punishment","+3% Pain and Suffering","+5% Mind Melt","+4% Veiled Shadows","+3% Improved Vampiric Embrace"},
    notables = {{"Crown of Forgotten","DP heals 30% of dmg."},{"Mindripper","Mind Blast crits refresh SWP."},{"Shadow Walker","Shadowfiend +6s, +4% haste."},{"Voidbond","VT returns mana every tick."},{"Whispering Death","SWD +50% dmg <25% HP."}},
    keystones = {{"Heart of Old Gods","Mind Flay 20% chance to summon Wraith 8s."},{"Voidcaller","Mind Blast instant in Shadowform; DP doesn't consume Orbs."}} },

  -- ROGUE
  Rogue_assn = { label = "Assn", color = "#f0432e",
    smalls = {"+5% poison","+4% Mutilate","+5% Envenom","+3% melee crit","+50 AP","+5% Vendetta dur","+4% poison apply","+3% melee haste","+5% Rupture","+4% Deadly Poison","+3% Energy regen","+5% Cold Blood","+4% Master Poisoner","+5% Vile Poisons","+3% Murderous Intent","+4% combo refund","+5% Improved Expose","+3% leech","+4% Vendetta heal","+5% Wound Poison","+25 Hit","+4% Improved Poisons","+3% Lethality","+5% Improved Slice and Dice","+4% Ruthlessness","+3% Quickening","+5% Seal Fate","+4% Hunger for Blood","+3% Improved Eviscerate"},
    notables = {{"Crown of Whispers","Mutilate 25% chance refund 30 Energy."},{"Venom Lord","Envenom scales with poison count."},{"Dance of the Knife","Vendetta +8% dmg taken."},{"Crimson Brand","Rupture refreshes on Envenom."},{"Whisper of Sin","Killing Spree resets <35% HP."}},
    keystones = {{"Heart of Hidden Blade","Crits apply 1% dmg taken debuff stack 8."},{"One Thousand Cuts","Mutilate generates 3 combos if both poisons up."}} },
  Rogue_combat = { label = "Combat", color = "#fff468",
    smalls = {"+5% Sinister Strike","+4% Eviscerate","+5% Killing Spree","+3% melee crit","+50 AP","+5% Adr Rush","+4% Blade Flurry","+3% melee haste","+5% SnD dur","+4% Revealing Strike","+3% Energy regen","+5% Combat Potency","+4% Bandit's Guile","+5% Restless Blades","+3% MH wpn dmg","+4% Vitality","+5% Lightning Reflexes","+3% Throwing Spec","+4% Aggression","+5% Precision","+25 Hit","+4% Mace/Sword Spec","+3% Improved Sinister Strike","+5% Improved Kick","+4% Endurance","+3% Improved Sprint","+5% Reinforced Leather","+4% Murder Spree","+3% Riposte"},
    notables = {{"Crown of Stratholme","Killing Spree CD -30s."},{"Bladed Maw","Blade Flurry hits 3 targets +12%."},{"Quickblade","Adr Rush +30% haste first 6s."},{"Sinister Vow","SS 15% chance for 2 combos."},{"Master of Cuts","Eviscerate crits refresh SnD."}},
    keystones = {{"Heart of Adrenaline","Adr Rush always active at 5 combos."},{"Dance of Steel","Restless Blades reduces Adr Rush CD."}} },
  Rogue_sub = { label = "Sub", color = "#a39ba8",
    smalls = {"+5% Backstab","+4% Ambush","+5% Hemorrhage","+3% melee crit","+50 AP","+5% Shadow Dance","+4% Shadowstep","+3% melee haste","+5% Premed dur","+4% Find Weakness","+3% Energy regen","+5% Sanguinary Vein","+4% Master of Subtlety","+5% Honor Among Thieves","+3% Improved Garrote","+4% Cheat Death","+5% Slaughter from Shadows","+3% Sinister Calling","+4% Filthy Tricks","+5% Initiative","+25 Hit","+4% Setup","+3% Opportunity","+5% Improved Ambush","+4% Improved Eviscerate","+3% Camouflage","+5% Elusiveness","+4% Serrated Blades","+3% Improved Distract"},
    notables = {{"Crown of Shadows","Backstab usable any angle in Dance."},{"Shadowlord","Shadowstep +8% dmg taken 6s."},{"Killing Frost","Ambush crits 30% slow 6s."},{"Vanish of the Veil","Vanish breaks any snare."},{"Whisper of Dance","Shadow Dance +4s, +12% dmg."}},
    keystones = {{"Heart of Shadow","Auto-enter Shadow Dance <35% HP. 90s CD."},{"One Cut Three Wounds","Backstab applies Hemo; Hemo 3x in Dance."}} },

  -- SHAMAN
  Shaman_ele = { label = "Ele", color = "#3fc7eb",
    smalls = {"+5% Lightning Bolt","+4% Chain Lightning","+5% Lava Burst","+3% spell crit","+50 SP","+5% Elem Mastery dur","+4% Flame Shock","+3% spell haste","+5% Earthquake","+4% Thunderstorm","+3% mana regen","+5% Elem Devastation","+4% Convection","+5% Reverberation","+3% Concussion","+4% Astral Shift","+5% Earth's Grasp","+3% Fire Nova","+4% Storm and Earth","+5% Elem Focus","+25 Hit","+4% Improved Fire Totems","+3% Acuity","+5% Booming Echoes","+4% Lava Flows","+3% Earthquake Voice","+5% Improved Lightning Shield","+4% Spirit Weapons","+3% Mental Quickness"},
    notables = {{"Crown of Elements","Lava Burst crits refund 30% mana."},{"Stormbringer","Chain Lightning +1 jump."},{"Earthen Vow","Earthquake roots 2s on first cast."},{"Cinderhearted","Flame Shock 15% chance LvB crit."},{"Voice of Storm","Thunderstorm CD -30s."}},
    keystones = {{"Heart of Storm","Elem Mastery makes next 3 spells instant."},{"One With Magma","LvB always crits; Flame Shock 2x while LvB on CD."}} },
  Shaman_enh = { label = "Enh", color = "#ff7c0a",
    smalls = {"+5% melee","+4% Stormstrike","+5% Lava Lash","+3% melee crit","+50 AP","+5% Flametongue","+4% Maelstrom Wpn","+3% melee haste","+5% Feral Spirit","+4% Earthen Power","+3% Windfury","+5% Improved Shields","+4% Shamanistic Rage","+5% Dual Wield","+3% Mental Quickness","+4% Spirit Weapons","+5% Stormstrike crit","+3% Toughness","+4% Mental Dexterity","+5% Earthliving","+25 Hit","+4% Improved Stormstrike","+3% Elemental Devastation","+5% Static Shock","+4% Searing Flames","+3% Frozen Power","+5% Improved Shamanistic Rage","+4% Unleashed Rage","+3% Anger Management"},
    notables = {{"Crown of Howling Wolf","Spirit wolves +30% dmg, +6% haste."},{"Stormblade","Stormstrike refreshes Flametongue."},{"Lavabringer","Lava Lash 2x if Flame Shock up."},{"Maelstrom Heart","Maelstrom stacks max 6."},{"Twin Strikes","Stormstrike hits twice each wpn every 30s."}},
    keystones = {{"Heart of Wolf","Feral Spirit permanent. Wolves charge with you 1/min."},{"Earthcaller's Wrath","Stormstrike crits 25% chance refund CD."}} },
  Shaman_resto = { label = "Resto", color = "#41ff7a",
    smalls = {"+5% heal","+4% Healing Wave","+5% Chain Heal","+3% spell crit","+50 SP","+5% Earth Shield","+4% Riptide","+3% spell haste","+5% Healing Stream","+4% Mana Tide","+3% mana regen","+5% Earthliving","+4% NS reset","+5% Tidal Waves","+3% Healing Way","+4% Tidal Focus","+5% Ancestral Healing","+3% Tidal Grace","+4% Reincarnation","+5% Spirit Link","+25 Hit","+4% Improved Riptide","+3% Telluric Currents","+5% Cleansing Waters","+4% Focused Insight","+3% Blessing of the Eternals","+5% Ancestral Awakening","+4% Improved Cleanse","+3% Restorative Totems"},
    notables = {{"Crown of Tides","Chain Heal +1 jump."},{"Stormcaller","Tidal Waves +30% haste."},{"Earthen Vow","Earth Shield 9 charges; absorb 8%."},{"Riptide Brand","Riptide refreshes on Chain Heal crit."},{"Heartstream","Healing Stream affects 6 allies."}},
    keystones = {{"Heart of Therazane","Earth Shield doesn't consume on big heals."},{"One With Tide","Spirit Link distributes dmg."}} },

  -- WARLOCK
  Warlock_aff = { label = "Aff", color = "#41ff7a",
    smalls = {"+5% Corruption","+4% UA","+5% Haunt","+3% spell crit","+50 SP","+5% Curse of Agony","+4% Drain Life","+3% spell haste","+5% Drain Soul","+4% Death's Embrace","+3% Soul Siphon","+5% Pandemic","+4% Soul Swap","+5% Felhunter","+3% Eradication","+4% Shadow Embrace","+5% Siphon Life","+3% Nightfall","+4% Shadow Mastery","+5% Drain Mana","+25 Hit","+4% Improved Corruption","+3% Improved Curse of Agony","+5% Empowered Affliction","+4% Improved Drain Soul","+3% Improved Howl of Terror","+5% Doom and Gloom","+4% Improved Felhunter","+3% Cataclysm"},
    notables = {{"Crown of Shadow","Haunt crits refresh all DoTs."},{"Soulthief","Drain Life heals 50% more."},{"Pandemonium","Pandemic extends to all DoTs."},{"Whispers of Damned","Soul Swap no CD."},{"Death-Caller","Drain Soul 3x <25%."}},
    keystones = {{"Heart of Damned","DoT kills grant a Soul Shard."},{"Curse of Eternity","Corruption permanent until target dies."}} },
  Warlock_demo = { label = "Demo", color = "#a335ee",
    smalls = {"+5% pet dmg","+4% Felguard","+5% Shadow Bolt","+3% spell crit","+50 SP","+5% Metamorphosis","+4% pet HP","+3% spell haste","+5% Hand of Gul'dan","+4% Demonic Empower","+3% pet crit","+5% Master Demo","+4% Demonic Knowledge","+5% Immolation Aura","+3% Demonic Pact","+4% Decimation","+5% Demon Armor","+3% Soul Link","+4% Felsmith","+5% Bane of Doom","+25 Hit","+4% Improved Demonic Tactics","+3% Improved Imp","+5% Demonic Brutality","+4% Demonic Embrace","+3% Improved Voidwalker","+5% Demonic Aegis","+4% Mana Feed","+3% Demonic Resilience"},
    notables = {{"Crown of Black Harvest","Meta +8s."},{"Doombringer","HoG applies 12s slow."},{"Felguard's Pact","Felguard scales 50% more with SP."},{"Demonbond","Demonic Empower +30% (was 20%)."},{"Hellblossom","Immolation Aura 50% faster ticks in Meta."}},
    keystones = {{"Heart of Black Empire","Meta usable 30s every 4min, full kit."},{"Demonic Eternity","Felguard immortal at 1 HP."}} },
  Warlock_destro = { label = "Destro", color = "#f0432e",
    smalls = {"+5% Incinerate","+4% Chaos Bolt","+5% Immolate","+3% spell crit","+50 SP","+5% Conflagrate","+4% Shadowburn","+3% spell haste","+5% Rain of Fire","+4% Backlash","+3% mana regen","+5% Improved Soul Fire","+4% Backdraft","+5% Empowered Imp","+3% Bane of Havoc","+4% Devastation","+5% Cataclysm","+3% Pyroclasm","+4% Searing Pain","+5% Aftermath","+25 Hit","+4% Improved Shadow Bolt","+3% Improved Immolate","+5% Bane","+4% Fire and Brimstone","+3% Burning Embers","+5% Improved Lash of Pain","+4% Demonic Power","+3% Improved Searing Pain"},
    notables = {{"Crown of Ragnaros","Chaos Bolt 30% refund."},{"Hellbringer","Immolate ticks 20% chance grant Shard."},{"Conflagrate Brand","Conflagrate refreshes Immolate."},{"Pyroclasm","Crits +6% haste 8s stack 3."},{"Soul Fire Brand","Soul Fire instant after Conflagrate."}},
    keystones = {{"Heart of Pyromania","Immolate crits fire auto Chaos Bolt."},{"Eternal Flame","RoF permanent + follows target."}} },

  -- WARRIOR
  Warrior_arms = { label = "Arms", color = "#c69b6d",
    smalls = {"+5% Mortal Strike","+4% Slam","+5% Overpower","+3% melee crit","+50 AP","+5% Bladestorm","+4% Rend","+3% melee haste","+5% Sweeping Strikes","+4% Sudden Death","+3% Improved Hamstring","+5% Strikes of Opportunity","+4% Wrecking Crew","+5% Deep Wounds","+3% Anger Management","+4% Tactical Mastery","+5% 2H Wpn Spec","+3% Improved HS","+4% Trauma","+5% Improved MS","+25 Hit","+4% Improved Overpower","+3% Lambs to Slaughter","+5% Improved Heroic Strike","+4% Juggernaut","+3% Improved Disciplines","+5% Blood Frenzy","+4% Endless Rage","+3% Improved Charge"},
    notables = {{"Crown of Stalwart","MS CD -1.5s."},{"Bladewalker","Bladestorm +4 hits."},{"Sudden Wrath","Sudden Death from crits not random."},{"Heart of Berserker","Overpower no CD, costs 8 rage."},{"Rend Brand","Rend +30%, refreshes on MS crit."}},
    keystones = {{"Heart of Heroism","Bladestorm +30% DR for duration."},{"Lord of Battle","MS resets CD on kill."}} },
  Warrior_fury = { label = "Fury", color = "#f0432e",
    smalls = {"+5% Bloodthirst","+4% Whirlwind","+5% Heroic Strike","+3% melee crit","+50 AP","+5% Death Wish","+4% Recklessness","+3% melee haste","+5% Cleave","+4% Flurry","+3% Rampage","+5% Bloodsurge","+4% Titan's Grip","+5% Berserker Stance","+3% Cruelty","+4% Enrage","+5% Heroic Fury","+3% Booming Voice","+4% Demoralizing Shout","+5% Improved Whirlwind","+25 Hit","+4% Improved Slam","+3% Improved Cleave","+5% Improved Berserker Rage","+4% Improved Demoralizing Shout","+3% Commanding Presence","+5% Unbridled Wrath","+4% Improved Battle Shout","+3% Improved Execute"},
    notables = {{"Crown of Bloodied","Bloodthirst heals 30% of dmg."},{"Howl of Hyjal","Death Wish stacks with Reck."},{"Berserker's Vow","Bloodsurge grants 3 instant Slams."},{"Twin Edge","Titan's Grip penalty -5%."},{"Heart of Storms","Whirlwind 12y radius."}},
    keystones = {{"Heart of Berserker","Crits 30% chance refund rage."},{"Eternal Rage","No rage decay out of combat."}} },
  Warrior_prot = { label = "Prot", color = "#9ed3ff",
    smalls = {"+5% block","+200 armor","+5% Shield Slam","+3% Revenge","+50 Sta","+4% Devastate","+3% parry","+5% Shockwave","+4% Thunder Clap","+3% threat","+5% Concussion Blow","+4% Vigilance","+5% Shield Block","+3% Last Stand","+4% Sword and Board","+5% Spell Reflection","+3% Improved Disciplines","+4% Shield Spec","+5% Critical Block","+3% Toughness","+25 Hit","+4% Improved Sunder","+3% Improved Shield Wall","+5% Safeguard","+4% Improved Spell Reflection","+3% Warbringer","+5% Improved Bloodrage","+4% Improved Defensive Stance","+3% Anticipation"},
    notables = {{"Crown of Iron Vow","SS +2 rage."},{"Bastion of Light","Last Stand CD -90s."},{"Stoneblessed","Shield Block +30% DR."},{"Heart of Mountain","Devastate crits refresh SS."},{"Vigil of Vow","Vigilance transfers 50% dmg."}},
    keystones = {{"Wall of Coffins","Shield Wall every 2min, immune phys."},{"Heart of Mountain King","Crit blocks generate rage; block can exceed cap."}} },
}

-- HALO — shared outer-ring small nodes (24, evenly distributed).
local HALO = {
  "+1 Rune Ember weekly","+5% Rune Embers gained","+3% mount speed","+10% reputation",
  "+5% quest gold","+1 enchant tier","+5% XP","+3% all stats in cities","+10% honor",
  "+2% damage vs bosses","+5% damage vs elites","+3% out-of-combat regen","-10% durability loss",
  "+5% rare reagent find","+1 max Rune Embers","+5% caches Rune Embers","+3% all stats in raids",
  "+5% Hearthstone CD reduction","+5% chance double loot","+3% movement speed","+5% swim speed",
  "+10% profession speeds","+5% PvP gear honor","+5% chance to find Rune Ember caches",
}

-- INNER SHARED — 8 nodes between start and wedges.
local INNER = {
  "+25 Stamina","+25 Intellect","+25 Strength","+25 Agility",
  "+1% Crit","+1% Haste","+1% Mastery","+1% Versatility",
}

-- Deterministic spec ordering per class (Lua pairs() is unordered; pin wedge order).
local CLASS_SPECS = {
  DEATHKNIGHT = { "Deathknight_blood", "Deathknight_frost", "Deathknight_unholy" },
  DRUID       = { "Druid_balance", "Druid_feral", "Druid_resto" },
  HUNTER      = { "Hunter_beast", "Hunter_marksman", "Hunter_survival" },
  MAGE        = { "Mage_arcane", "Mage_fire", "Mage_frost" },
  PALADIN     = { "Paladin_holy", "Paladin_prot", "Paladin_ret" },
  PRIEST      = { "Priest_disc", "Priest_holy", "Priest_shadow" },
  ROGUE       = { "Rogue_assn", "Rogue_combat", "Rogue_sub" },
  SHAMAN      = { "Shaman_ele", "Shaman_enh", "Shaman_resto" },
  WARLOCK     = { "Warlock_aff", "Warlock_demo", "Warlock_destro" },
  WARRIOR     = { "Warrior_arms", "Warrior_fury", "Warrior_prot" },
}

-- ---------------------------------------------------------------------------
-- Layout helpers (mirror the JSX exactly; node-id strings keep 0-based indices)
-- ---------------------------------------------------------------------------
local function polar(angle, r)
  local a = angle * math.pi / 180
  return math.cos(a) * r, math.sin(a) * r
end

-- Build one spec wedge. centerAngle in degrees, idPrefix like "w0".
local function buildWedge(spec, specKey, centerAngle, idPrefix)
  local nodes, edges = {}, {}
  local span, halfSpan = 100, 50
  local rings = { 140, 230, 320, 410, 510 }
  local ringCount = 6
  local nSmalls = #spec.smalls

  -- smalls (rings indexed 0..4, i indexed 0..5 in id strings)
  local smallIdx = 0
  for r = 0, #rings - 1 do
    for i = 0, ringCount - 1 do
      local t = i / (ringCount - 1)
      local angle = centerAngle - halfSpan + t * span
      local x, y = polar(angle, rings[r + 1])
      local jx = (((i * r * 7919) % 23) - 11) * 0.8
      local jy = (((i * r * 6577) % 19) - 9) * 0.8
      local id = idPrefix .. "_s" .. r .. "_" .. i
      local text = spec.smalls[(smallIdx % nSmalls) + 1]
      smallIdx = smallIdx + 1
      nodes[#nodes + 1] = { id = id, kind = "small", x = x + jx, y = y + jy, ring = r, branch = specKey, color = spec.color, text = text }
      if r > 0 then edges[#edges + 1] = { idPrefix .. "_s" .. (r - 1) .. "_" .. i, id } end
      if i > 0 then edges[#edges + 1] = { idPrefix .. "_s" .. r .. "_" .. (i - 1), id } end
    end
  end

  -- notables 0..3 on ring midpoints
  local notableRings = { 180, 280, 370, 460 }
  for i = 0, 3 do
    local n = spec.notables[i + 1]
    if n then
      local angle = centerAngle - halfSpan * 0.6 + (i / 3) * span * 1.2
      local r = notableRings[i + 1]
      local x, y = polar(angle, r)
      local id = idPrefix .. "_n" .. i
      nodes[#nodes + 1] = { id = id, kind = "notable", x = x, y = y, branch = specKey, color = spec.color, text = n[1], desc = n[2] }
      local nearRing = math.min(#rings - 1, math.floor((r - rings[1]) / ((rings[#rings] - rings[1]) / (#rings - 1)) + 0.5))
      local nearSmall = idPrefix .. "_s" .. nearRing .. "_" .. math.floor((i / 3) * (ringCount - 1) + 0.5)
      edges[#edges + 1] = { nearSmall, id }
    end
  end
  -- 5th notable at wedge center
  if spec.notables[5] then
    local x, y = polar(centerAngle, 360)
    local id = idPrefix .. "_n4"
    nodes[#nodes + 1] = { id = id, kind = "notable", x = x, y = y, branch = specKey, color = spec.color, text = spec.notables[5][1], desc = spec.notables[5][2] }
    edges[#edges + 1] = { idPrefix .. "_s2_2", id }
    edges[#edges + 1] = { idPrefix .. "_s3_3", id }
  end

  -- keystones 0..1 at outer rim
  for i = 0, 1 do
    local k = spec.keystones[i + 1]
    if k then
      local angle = centerAngle - halfSpan * 0.5 + i * span * 0.5
      local x, y = polar(angle, 590)
      local id = idPrefix .. "_k" .. i
      nodes[#nodes + 1] = { id = id, kind = "keystone", x = x, y = y, branch = specKey, color = spec.color, text = k[1], desc = k[2] }
      edges[#edges + 1] = { idPrefix .. "_s4_" .. (i * 5), id }
    end
  end

  -- jewel socket inside the wedge
  local jx, jy = polar(centerAngle, 260)
  local jid = idPrefix .. "_j"
  nodes[#nodes + 1] = { id = jid, kind = "jewel", x = jx, y = jy, branch = specKey, color = spec.color, text = "Rune Socket", desc = "Socket a Rune Ember to grant bonuses to nearby passives." }
  edges[#edges + 1] = { idPrefix .. "_s1_2", jid }
  edges[#edges + 1] = { idPrefix .. "_s2_3", jid }

  return nodes, edges
end

-- ---------------------------------------------------------------------------
-- Public: build the full per-class graph
-- ---------------------------------------------------------------------------
function LoomParagon_BuildGraph(classToken)
  local specKeys = CLASS_SPECS[classToken and string.upper(classToken) or ""]
  if not specKeys then
    return { nodes = { { id = "start", kind = "start", x = 0, y = 0, text = "Start" } }, edges = {}, viewBox = { -100, -100, 200, 200 } }
  end

  local nodes, edges = {}, {}

  -- START
  nodes[#nodes + 1] = { id = "start", kind = "start", x = 0, y = 0, text = "Ember Core", desc = "The starting node. Begin allocating outward into one of three spec wedges." }

  -- INNER ring (8 shared smalls), ids i_0..i_7
  for i = 0, #INNER - 1 do
    local x, y = polar(i * 45, 70)
    local id = "i_" .. i
    nodes[#nodes + 1] = { id = id, kind = "small", x = x, y = y, text = INNER[i + 1], branch = "shared", color = "#c8a85e" }
    edges[#edges + 1] = { "start", id }
    if i > 0 then edges[#edges + 1] = { "i_" .. (i - 1), id } end
  end
  edges[#edges + 1] = { "i_0", "i_" .. (#INNER - 1) }

  -- 3 wedges at -90, 30, 150
  local wedgeAngles = { -90, 30, 150 }
  for i = 0, 2 do
    local specKey = specKeys[i + 1]
    local spec = SPEC[specKey]
    local wn, we = buildWedge(spec, specKey, wedgeAngles[i + 1], "w" .. i)
    for _, n in ipairs(wn) do nodes[#nodes + 1] = n end
    for _, e in ipairs(we) do edges[#edges + 1] = e end
    local innerIdx = (math.floor(((wedgeAngles[i + 1] + 360) % 360) / 45 + 0.5)) % 8
    edges[#edges + 1] = { "i_" .. innerIdx, "w" .. i .. "_s0_2" }
    edges[#edges + 1] = { "i_" .. innerIdx, "w" .. i .. "_s0_3" }
  end

  -- HALO outer ring, ids h_0..h_(n-1)
  local haloCount = #HALO
  for i = 0, haloCount - 1 do
    local x, y = polar((i / haloCount) * 360, 670)
    local id = "h_" .. i
    nodes[#nodes + 1] = { id = id, kind = "small", x = x, y = y, text = HALO[i + 1], branch = "halo", color = "#c8a85e" }
    if i > 0 then edges[#edges + 1] = { "h_" .. (i - 1), id } end
  end
  edges[#edges + 1] = { "h_0", "h_" .. (haloCount - 1) }

  -- connect each keystone to its nearest halo node
  local byId = {}
  for _, n in ipairs(nodes) do byId[n.id] = n end
  for w = 0, 2 do
    for k = 0, 1 do
      local ks = byId["w" .. w .. "_k" .. k]
      if ks then
        local nearest, nearestDist = nil, math.huge
        for _, n in ipairs(nodes) do
          if string.sub(n.id, 1, 2) == "h_" then
            local dx, dy = n.x - ks.x, n.y - ks.y
            local d = dx * dx + dy * dy
            if d < nearestDist then nearestDist = d; nearest = n.id end
          end
        end
        if nearest then edges[#edges + 1] = { ks.id, nearest } end
      end
    end
  end

  -- viewBox
  local minX, maxX, minY, maxY = math.huge, -math.huge, math.huge, -math.huge
  for _, n in ipairs(nodes) do
    if n.x < minX then minX = n.x end
    if n.x > maxX then maxX = n.x end
    if n.y < minY then minY = n.y end
    if n.y > maxY then maxY = n.y end
  end
  local pad = 80
  return { nodes = nodes, edges = edges, viewBox = { minX - pad, minY - pad, (maxX - minX) + pad * 2, (maxY - minY) + pad * 2 } }
end

-- Glyph definitions (Rune Ember sockets). A glyph socketed in a jewel node
-- amplifies every allocated notable/keystone within `radius` graph-units by `amp`%.
-- `cost` is Rune Embers to socket. Shared by client (picker) and server (recompute).
LoomParagon_GLYPHS = {
  [1] = { name = "Ember of Might",   radius = 200, amp = 25, cost = 4, color = "#c8261a" },
  [2] = { name = "Ember of Warding", radius = 200, amp = 25, cost = 4, color = "#4cc2ff" },
  [3] = { name = "Ember of Focus",   radius = 240, amp = 20, cost = 4, color = "#a335ee" },
  [4] = { name = "Ember of Fury",    radius = 150, amp = 45, cost = 6, color = "#ffb24a" },
}

-- Cost/radius lookups + spec table, exposed for client & server.
LoomParagon_NODE_COST   = NODE_COST
LoomParagon_NODE_RADIUS = NODE_RADIUS
LoomParagon_SPEC        = SPEC
LoomParagon_CLASS_SPECS = CLASS_SPECS
