/*
 * mod-loom — loader.cpp
 *
 * AzerothCore module entry point. The function name is mandated by the folder
 * name (hyphens -> underscores): mod-loom -> Addmod_loomScripts().
 * CollectSourceFiles() auto-globs src/ (and subdirs); this module ships no
 * CMakeLists.txt, matching the other mod-loom-* modules.
 *
 * Scope (Next Journey): Core Worldsoul only — Rune Embers economy, the passive
 * skill tree (with the folded 4th/5th class trees), account Prestige, and the
 * classless Ascendance grid (Conquest of Azeroth). Torment was carved into the
 * standalone mod-torment module; the other ported Ebonhold/Ascension systems
 * were retired for the relaunch.
 */

// Foundation
void AddSC_loom_comm();        // shared AAM0x9 addon-message transport
void AddSC_loom_economy();     // Rune Ember currency (lifetime/gain/cap)

// Worldsoul core
void AddSC_loom_skilltree();   // passive skill tree + folded 4th/5th talent trees
void AddSC_loom_perks();       // CoffingQuest Perks (XP-funded Worldsoul replacement; Loom.Perks.Enable, default OFF)
void AddSC_loom_perk_effects();// Perk-effect engine: per-rank C++ mechanics (Armor Mastery + Double Strike/Shot procs)
void AddSC_loom_hunter_perks();// The 3 HUNTER perks (Eye / Prowess / Master Huntsman) — the perk-engine vertical slice
void AddSC_loom_slow_perks();  // The 4 SLOW perks (Bola/Crippling/Arcane Snare/Creeping Decay) — PvE-only %-slow procs
void AddSC_loom_bespoke_perks();// The 3 BESPOKE perks (Frost Bite freeze / Stormhide Ward buff / Sweeping Blows cleave)
void AddSC_loom_surge_perks();  // The 6 SURGE perks (passive cost-cut to free at r10 + 2.5%/rank instant-cast proc) — per class
void AddSC_loom_resource_perks();// The 3 RESOURCE perks (Runeblade refund DK / Trapper's Cunning Hunter / Soulrending Pacts Warlock)
void AddSC_loom_elemental_perks();// The 3 ELEMENTAL perks (Elemental Conflux Shaman / Tidewarden Within Shaman / Beacon of the Vigil Paladin)
void AddSC_loom_talent_perks(); // The 3 TALENT perks (Apocalypse DK detonation / Vanguard's Bulwark + Berserker's Fury Warrior talent CD-halve + effect-double)
void AddSC_loom_form_perks();  // The 3 FORM perks (Windsaber Mastery speed+bleed / Carnage Fury bleed+rage / Ascended Form r10 no-CD/no-duration shapeshift)
void AddSC_loom_tree0_refund();// Worldsoul tree-0 retirement refund (Utility perk + T2 set; Loom.Perks.Enable-gated)
void AddSC_loom_prestige();    // account prestige rank + `.loom` command + hardcore grants

// Shattered Reflections PICKER + roguelike run RETIRED at the Worldsoul->Perks flip (replaced by XP-Perks).
// Shattered Reflections — data-driven EFFECT DISPATCHER (KEPT — Mystic Enchants + perk procs ride it)
void AddSC_loom_echo_effects();

// Conquest of Azeroth (classless Ascendance grid)
void AddSC_loom_coa();          // World-Soul grid
void AddSC_loom_coa_scripts();  // CoA per-node spell behaviours

// Collections (Ascension-style transmog wardrobe — opcodes 2000-2002)
void AddSC_loom_collections();  // appearance catalog + account collection + transmog

// Mystic Enchants — collectible enchant system (opcodes 2300-2311), coexists with affixes
void AddSC_loom_enchants();

// Manastorm — Ser Coffington's Realm (boss gauntlet); tower mode gated off by
// Loom.Manastorm.Tower.Enable=0 so the standalone mod-tower-of-souls owns it.
void AddSC_loom_manastorm();

// Ascension systems (opcodes mirror !LoomAscensionShim/net.lua)
void AddSC_loom_advancement();   // Character Advancement grid (2100-2106)
void AddSC_loom_mythicplus();    // Mythic+ keystones (2510-2513) + Mythic menu (Option B; 2530-2531/2530)
void AddSC_loom_instance_reset();// D4 GLOBAL no-lockout / reset-on-leave (ALL instances; Loom.Instance.ResetOnLeave)
void AddSC_loom_challenges();    // Challenges + Trials (2800-2815)
void AddSC_loom_buildlibrary();  // Build library / creator (2900-2905)

// Ser Coffington's Trader Emporium — cosmetics store paid in Coins+Shards (2700/2701)
void AddSC_loom_emporium();

// The Bazaar — rotating cosmetics store, deterministic weekly stock (2710/2711)
void AddSC_loom_bazaar();

// Mounts — GM-only "Grant All Mounts" (2604) for the CoffingQuest_Mounts panel
void AddSC_loom_mounts();

// Vanity — unified collection aggregator (companions/toys/mounts) over CS/SS 2006
void AddSC_loom_vanity();

// Companions — lightweight summoned friendly guardian ally (Option C; 2920-2923 / 2920-2921)
void AddSC_loom_companions();

// Pet Behavior — ONE behavior layer for ALL player-owned pets/guardians/minions: auto-loot to
// owner (mats->Resource Bank, bags-full->Postmaster), 1000yd despawn, the AGGRESSIVE/DEFENSIVE/
// PASSIVE stance %-mods + PvE-only damage/CC immunity + the PASSIVE +10% party stat aura.
void AddSC_loom_petbehavior();

// Open-world flying — flags map 0/1 areas flyable at startup (server-only, no client DBC)
void AddSC_loom_open_world_flying();

// Ebonhold quality-of-life systems (Loom addon modules)
// NOTE (Warbands Phase 0, 2026-07-02): AddSC_loom_shop() (DP Shop, CS1-4/SS1,2,12)
// and AddSC_loom_reagent_bank() (CS56-59/SS108-109) were deregistered here — both
// were confirmed live-but-orphaned by the opcode-consolidation audit (no reachable
// Hub nav row; DP Shop's currency account_loom_dp is fed by nothing; Reagent Bank's
// data was already migrated into the Resource Bank). Their tables are left in place
// (inert, not dropped) and the freed opcode numbers are not reused by Warbands.
void AddSC_loom_objectives();    // run objectives (200/201/206)
void AddSC_loom_voidstorage();   // void storage (50-52)
void AddSC_loom_realm_bank();    // account-wide realm bank (53-55 / 105-107)
void AddSC_loom_resource_bank(); // account-wide fungible VAULT (Synastria Resource Bank; 60-63 / 110-111)
void AddSC_loom_loot_filter();   // account-wide Auto-Loot + Loot Filter (Synastria; 64-65 / 112-113)
void AddSC_loom_loot_db();       // Loot Database live search (Synastria; 66 / 114)
void AddSC_loom_changelog();     // In-game Changelog "Updates" panel (Synastria; 69 / 119)
void AddSC_loom_loot_rules();    // per-character Loot Filter RULE ENGINE gating auto-loot (Synastria; 73 / 120)
void AddSC_loom_item_tracker();  // Item Tracker wishlist + on-loot alert (Synastria; 67-68 / 115)
void AddSC_loom_attunement();    // Item Attunement equip/carry-to-attune (Synastria; 70-71 / 116-117)
void AddSC_loom_checkpoints();   // teleport checkpoints (800/801)
void AddSC_loom_dkstart();       // DK level-1 start: race newbie zone + 4 bags + no-XP heirloom DK gear
void AddSC_loom_misc();          // version check / GM ticket / spec / intensity / instance reset

// In-game NPC Creator — Phase 1 vertical slice: stored-appearance mirror-image
// NPCs (loom_custom_npc, entries 610000-619999) + `.npccreate <race> <gender>`.
void AddSC_loom_npc_creator();

// LoomStronghold — guild stronghold UI responder (2420-2422). Reads guild level
// (mod-guild-levels) + treasury/catalogs (mod-guild-village); deposit + viewer.
void AddSC_loom_stronghold();

// Full Character Names — RPHeaven-style First/Middle/Last (2940/2941), entered
// in-game (CoffingQuest_FullName) + the char-select glue cache exporter
// (fullnames_export/fullnames_cache.lua, DualClassCacheExporter pattern).
void AddSC_loom_fullnames();

// Warbands — account-wide progression umbrella (gold ledger + Realm Bank tab
// purchase in Phase 1; Currency/Reputation/XP-bonus land in later phases).
// See COFFINGQUEST_WARBANDS_PLAN.md. Must load AFTER AddSC_loom_realm_bank()
// is registered below (LoomRealmBank.cpp calls LoomWarbands_TabsUnlocked(),
// a plain function — no init-order dependency, but keep them adjacent). Also
// must load AFTER AddSC_loom_perks() above (Worldsoul core section) — its
// OnPlayerGiveXP mentor-bonus hook depends on Perks' XP-siphon hook running
// FIRST in PlayerScript dispatch order (registration order = dispatch order),
// so the bonus doesn't inflate the siphon's cut. See LoomWarbands.cpp's header.
void AddSC_loom_warbands();

// Warbound Until Equipped — the account-wide unbound-until-first-equip item
// mechanic (separate file from LoomWarbands.cpp: core PlayerScript equip/trade
// hooks, not addon-message opcodes). See LoomWarboundItems.cpp.
void AddSC_loom_warbound_items();

// Warband Reputation — account-wide standing mirror, custom CQ factions only
// (Phase 6). Stock-faction sync is a separate, not-yet-built Phase 7.
void AddSC_loom_warband_reputation();

// Warbands char-select glue cache exporter — periodic snapshot of gold/tabs/
// alt-count/reputation to warbands_export/warbands_cache.lua, same pattern as
// AddSC_loom_fullnames()'s exporter half. Must load AFTER AddSC_loom_warbands()
// and AddSC_loom_warband_reputation() are registered below (calls their
// exported accessor functions; no init-order dependency, just kept adjacent).
void AddSC_loom_warbands_cache_exporter();
void AddSC_loom_questzone();   // `.quest completezone [zoneId]` — complete+reward all quests in a zone (EveryQuest data)

void Addmod_loomScripts()
{
    // Foundation first
    AddSC_loom_comm();
    AddSC_loom_economy();

    // Worldsoul core
    AddSC_loom_skilltree();
    AddSC_loom_perks();        // additive + gated (Loom.Perks.Enable=0); coexists with the live tree until the flip
    AddSC_loom_perk_effects(); // per-rank C++ perk mechanics (Armor Mastery + Double Strike/Shot); gates on rank
    AddSC_loom_hunter_perks(); // the 3 Hunter perks (Eye/Prowess/Master Huntsman) — perk-effect engine vertical slice
    AddSC_loom_slow_perks();   // the 4 Slow perks (Bola/Crippling/Arcane Snare/Creeping Decay) — PvE-only %-slow procs
    AddSC_loom_bespoke_perks();// the 3 Bespoke perks (Frost Bite freeze / Stormhide Ward buff / Sweeping Blows cleave)
    AddSC_loom_surge_perks();  // the 6 Surge perks (passive cost-cut to free at r10 + 2.5%/rank instant-cast proc)
    AddSC_loom_resource_perks();// the 3 Resource perks (Runeblade DK refund / Trapper's Cunning Hunter / Soulrending Warlock)
    AddSC_loom_elemental_perks();// the 3 Elemental perks (Elemental Conflux Shaman / Tidewarden Within Shaman / Beacon of the Vigil Paladin)
    AddSC_loom_talent_perks(); // the 3 Talent perks (Apocalypse DK detonation / Vanguard's Bulwark + Berserker's Fury Warrior talent CD-halve + effect-double)
    AddSC_loom_form_perks();   // the 3 Form perks (Windsaber Mastery / Carnage Fury / Ascended Form) — enhance the custom shapeshift forms
    AddSC_loom_tree0_refund(); // fires at the flip (Loom.Perks.Enable=1): first login/account -> Utility perk + T2 set
    AddSC_loom_prestige();

    // Shattered Reflections effect DISPATCHER (KEPT — Mystic Enchants + perk procs). The reflection
    // PICKER + roguelike run (AddSC_loom_echoes) was retired at the Worldsoul->Perks flip.
    AddSC_loom_echo_effects();

    // Conquest of Azeroth
    AddSC_loom_coa();
    AddSC_loom_coa_scripts();

    // Collections
    AddSC_loom_collections();

    // Mystic Enchants (collectible enchant system; coexists with the affix system)
    AddSC_loom_enchants();

    // Manastorm (Ser Coffington's Realm)
    AddSC_loom_manastorm();

    // Ascension systems
    AddSC_loom_advancement();
    AddSC_loom_mythicplus();
    AddSC_loom_instance_reset();  // D4 GLOBAL no-lockout / reset-on-leave (all instances)
    AddSC_loom_challenges();
    AddSC_loom_buildlibrary();

    // Ser Coffington's Trader Emporium (cosmetics store; Coins + Shards currencies)
    AddSC_loom_emporium();

    // The Bazaar (rotating cosmetics store; deterministic weekly stock)
    AddSC_loom_bazaar();

    // Mounts — GM-only Grant All Mounts
    AddSC_loom_mounts();

    // Vanity — unified collection (companions/toys/mounts) aggregator + push
    AddSC_loom_vanity();

    // Companions — lightweight summoned friendly guardian ally (Option C)
    AddSC_loom_companions();

    // Pet Behavior — unified pets/guardians/minions behavior layer (auto-loot, despawn, stances)
    AddSC_loom_petbehavior();

    // Open-world flying — make Eastern Kingdoms / Kalimdor flyable (server-side)
    AddSC_loom_open_world_flying();

    // Ebonhold quality-of-life
    AddSC_loom_objectives();
    AddSC_loom_voidstorage();
    AddSC_loom_realm_bank();
    AddSC_loom_warbands();
    AddSC_loom_warbound_items();
    AddSC_loom_warband_reputation();
    AddSC_loom_warbands_cache_exporter();
    AddSC_loom_resource_bank();
    AddSC_loom_loot_filter();
    AddSC_loom_loot_db();
    AddSC_loom_changelog();
    AddSC_loom_loot_rules();
    AddSC_loom_item_tracker();
    AddSC_loom_attunement();
    AddSC_loom_checkpoints();
    AddSC_loom_dkstart();
    AddSC_loom_misc();

    // In-game NPC Creator (Phase 1)
    AddSC_loom_npc_creator();

    // LoomStronghold — guild stronghold UI (guild level + treasury + catalogs)
    AddSC_loom_stronghold();

    // Full Character Names — First/Middle/Last + char-select glue cache export
    AddSC_loom_fullnames();
    AddSC_loom_questzone();
}
