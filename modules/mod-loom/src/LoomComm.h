/*
 * mod-loom — LoomComm.h
 *
 * Shared client<->server addon-message transport for the ported Project
 * Ebonhold systems. The Ebonhold client (bundled here, reskinned for
 * CoffingQuest) speaks a custom AddonMessage protocol with prefix "AAM0x9":
 *
 *   Client -> Server : SendAddonMessage("AAM0x9", "<op>\t<body>", "WHISPER", self)
 *                      (chunked when large: "<op>\t@<mid>\t<idx>/<tot>\t<slice>")
 *   Server -> Client : SMSG_MESSAGECHAT, CHAT_MSG_WHISPER, LANG_ADDON,
 *                      wire text "AAM0x9\t<op>\t<body>"  (3.3.5 splits the first
 *                      tab off as the addon prefix on the receiving side).
 *
 * This unit owns the transport once; each subsystem only registers a handler
 * for the opcodes it cares about and calls Loom::Send() to reply.
 */
#ifndef MOD_LOOM_COMM_H
#define MOD_LOOM_COMM_H

#include "Define.h"
#include <functional>
#include <string>
#include <vector>

class Player;

namespace Loom
{
    // Addon-message prefix used by the client (projectebonhold.lua).
    constexpr char const* PREFIX = "AAM0x9";

    // Client -> Server opcodes (mirrors the CS table in projectebonhold.lua).
    namespace CS
    {
        enum Op : uint32
        {
            SEND_HI                                   = 0,
            // CS 1-4 (REQUEST_SHOP_DATA/PURCHASE/ACCOUNT_DP/SELL_JUNK_ITEMS) retired here
            // as part of the Warbands opcode-consolidation cleanup (2026-07-02): DP Shop
            // was confirmed live-but-orphaned — AddSC_loom_shop() deregistered in
            // loader.cpp, account_loom_dp is fed by nothing (Emporium/Bazaar use a
            // separate Coins/Shards currency). Numbers deliberately left unclaimed, not
            // reused by Warbands or anything else.
            REQUEST_LOADOUTS                          = 5,
            REQUEST_CREATE_LOADOUT                    = 7,
            REQUEST_LOADOUT_DELETE                    = 9,
            REQUEST_LOADOUT_SELECT                    = 10,
            REQUEST_AVOID_RESET_WITH_SOUL_POINTS      = 12,
            REQUEST_AVOID_RESET_WITH_SELF_REZ         = 13,
            REQUEST_PLAYER_RUN_DATA                   = 14,
            REQUEST_PLAYER_SOUL_POINTS_ADDITIONAL_PCT = 15,
            REQUEST_PLAYER_PERK_CHOICE                = 16,
            REQUEST_PLAYER_PERK_SELECTION             = 17,
            REQUEST_PLAYER_GRANTED_PERKS              = 18,
            REQUEST_PLAYER_ADD_ITEM_ITEM_SAVED        = 19,
            REQUEST_PLAYER_ITEMS_SAVED                = 20,
            REQUEST_INTENSITY_POINTS                  = 22,
            REQUEST_APPLY_SPECS                       = 23,
            REQUEST_CURRENT_SPEC                      = 24,
            REQUEST_RESET_TALENT_TREE                 = 25,
            REQUEST_ACCEPT_DEATH                      = 26,
            // 5 reserved spec loadouts (slots 1-5). The reserved-slot save/select
            // path REUSES the existing loadout opcodes (CREATE 7 / UPDATE 28 /
            // SELECT 10) and the spec dropdown (APPLY_SPECS 23 / CURRENT_SPEC 24);
            // only the rename needed a new opcode. 26 (REQUEST_ACCEPT_DEATH) was
            // taken, so this lands on the lowest free CS slot, 6 (sits cleanly in
            // the loadout band 5/7/9/10). Body: "<slot 1-5>|<name>". Reply is the
            // normal SS SEND_LOADOUTS (3) state re-push — no new SS opcode.
            REQUEST_RENAME_SPEC                       = 6,
            REQUEST_REROLL                            = 27,
            REQUEST_LOADOUT_UPDATE                    = 28,
            REQUEST_VERSION_CHECK                     = 29,
            REQUEST_LOCK_PERK                         = 30,
            REQUEST_UNLOCK_PERK                       = 31,
            REQUEST_ACCEPT_HIGHER_INTENSITY           = 32,
            REQUEST_SET_USING_VOID_STORAGE            = 50,
            REQUEST_RETRIEVE_VOID_STORAGE_ITEM        = 51,
            REQUEST_RETRIEVE_ITEMS_FROM_TAB           = 52,
            // Realm Bank (R2-15) — account-wide vault; mirrors the void-storage
            // path 1:1 but resolves rows by account_id instead of guid.
            REQUEST_SET_USING_REALM_BANK_TAB          = 53,  // "<tab>" 1-based open tab, "0" = closed
            REQUEST_RETRIEVE_REALM_BANK_ITEM          = 54,  // "<slot>" 0-based list position in open tab
            REQUEST_RETRIEVE_REALM_BANK_TAB           = 55,  // "<tab>" 1-based content request
            // CS 56-59 (REQUEST_REAGENT_BANK_STATE/DEPOSIT/WITHDRAW/OPEN_AH) retired here
            // as part of the Warbands opcode-consolidation cleanup (2026-07-02): Reagent
            // Bank confirmed live-but-orphaned — AddSC_loom_reagent_bank() deregistered in
            // loader.cpp, its data already migrated into the Resource Bank below. Numbers
            // deliberately left unclaimed.
            // Loom Resource Bank (account-wide FUNGIBLE vault; forked from Reagent Bank). 60-63 clean
            // band between Reagent Bank (59) and Objectives (200). Lockstep: CoffingQuest_ResourceBank addon.
            REQUEST_RESOURCE_BANK_STATE               = 60,  // "" full snapshot request -> SS 110
            REQUEST_RESOURCE_BANK_DEPOSIT             = 61,  // "all" | "class,<itemClass>" | "item,<entry>,<amt>"
            REQUEST_RESOURCE_BANK_WITHDRAW            = 62,  // "item,<entry>,<amt>" | "stack,<entry>" | "all,<entry>"
            REQUEST_RESOURCE_BANK_OPEN_AH             = 63,  // "" open the Auction House (shared auctioneer 600410)
            // Loom Loot Filter (account-wide auto-loot disposition). 64-65 clean. Lockstep: CoffingQuest_LootFilter addon.
            REQUEST_LOOTFILTER_STATE                  = 64,  // "" -> SS 112
            REQUEST_LOOTFILTER_SET                    = 65,  // "<payload>" full-submission save+apply
            REQUEST_LOOTDB_SEARCH                     = 66,  // "<name fragment>" loot DB search -> SS 114
            REQUEST_TRACKER_STATE                     = 67,  // "" item-tracker list -> SS 115
            REQUEST_TRACKER_SET                       = 68,  // "add,<entry>" | "remove,<entry>" | "clear"
            // In-game Changelog ("Updates" panel, Synastria-style). 69 verified FREE
            // (CS band 66-68 = LootDB/Tracker, 70-72 = Attunement) — lands cleanly in
            // the gap. Lockstep: CoffingQuest_Changelog addon. See LoomChangelog.cpp.
            REQUEST_CHANGELOG                         = 69,  // "" all entries | "<sinceId>" only id > sinceId -> SS 119
            // Loom Item Attunement (equip/carry-to-attune). 70-71 clean. Lockstep: CoffingQuest_Attunement addon.
            REQUEST_ATTUNE_STATE                      = 70,  // "" -> SS 116 + SS 117 meters
            REQUEST_ATTUNE_ACTION                     = 71,  // "equip" | "vendor"
            // LIVE attunement stat-dividend (user-locked 10%). 72 verified FREE in the
            // current file (CS jumps 71 -> 200; post-wmokvddnt 6/2920-2923 don't touch it).
            REQUEST_ATTUNE_DIVIDEND                   = 72,  // "" -> SS 118 per-category dividend dump
            // Loot Filter RULES (per-character first-match-wins rule engine gating
            // the AUTO-LOOT path; LoomLootRules.cpp — distinct from the account-wide
            // disposition engine on 64-65). 73 verified FREE (CS band jumps 72 -> 200;
            // client Loom CS tables clear). Lockstep: CoffingQuest_LootFilters addon.
            // Body subcommands: "list" | "save|<id>|<en>|<zone>|<act>|<qmin>|<qmax>|
            // <class>|<sub>|<bind>|<label>|<substr>" | "delete|<id>" | "reorder|<csv>"
            REQUEST_LOOTRULES                         = 73,  // -> SS 120
            REQUEST_OBJECTIVES_PROPOSALS              = 200,
            REQUEST_SELECT_OBJECTIVE                  = 201,
            REQUEST_UNLOCK_PLAYER                     = 202,
            REQUEST_BANISH_PERK                       = 203,
            REQUEST_DEV_ADD_PERK_STACK                = 204,
            REQUEST_DEV_REMOVE_PERK_STACK             = 205,
            REQUEST_REROLL_OBJECTIVES                 = 206,
            REQUEST_FREEZE_PERK                       = 207,
            REQUEST_HARDMODE_DATA                     = 300,
            REQUEST_HARDMODE_SET_DIFFICULTY           = 301,
            REQUEST_AFFIX_EXTRACTION                  = 310,
            REQUEST_AFFIX_EXTRACTION_INFO             = 311,
            REQUEST_AFFIX_APPLY                       = 312,
            REQUEST_LEARNED_AFFIXES                   = 313,
            REQUEST_AFFIX_APPLY_INFO                  = 314,
            REQUEST_UNLEARN_SPELL_ECHOES              = 315,
            REQUEST_ITEM_AFFIX_LABELS                 = 316,
            REQUEST_CREATE_GM_TICKET                  = 320,
            REQUEST_PRESTIGE_DATA                     = 330,
            REQUEST_PRESTIGE_DO                       = 331,
            REQUEST_ACTION_TRACKER_INFO               = 600,
            REQUEST_INSTANCE_RESET_ALL                = 601,
            REQUEST_CHECKPOINTS_DATA                  = 800,
            REQUEST_USE_CHECKPOINT                    = 801,
            REQUEST_MANASTORM_STATE                   = 2400,
            REQUEST_MANASTORM_ENTER                   = 2401,
            REQUEST_MANASTORM_LEAVE                   = 2402,
            REQUEST_MANASTORM_LOADOUT_GET             = 2403,
            REQUEST_MANASTORM_LOADOUT_SET             = 2404,
            // Stage-4 in-run spell vendor. 2405/2406 are the free Manastorm band
            // (2400-2404 in use; 2410-2412 = Tower) — verified clean in this enum
            // and in !LoomShim/net.lua (CS table). Keep both in lockstep.
            REQUEST_MANASTORM_SPELL_CATALOG           = 2405,  // "" -> SS 2405 catalog + balances + owned
            REQUEST_MANASTORM_SPELL_BUY               = 2406,  // "<catalogId>" -> SS 2406 result + SS 2405
            REQUEST_MANASTORM_TOWER_STATE             = 2410,
            REQUEST_MANASTORM_TOWER_ENTER             = 2411,
            REQUEST_MANASTORM_TOWER_LEAVE             = 2412,
            // LoomStronghold (guild stronghold UI, mod-loom LoomStronghold.cpp; reads
            // mod-guild-levels + mod-guild-village). 2420-2422 — verified clean here.
            REQUEST_STRONGHOLD_STATE                  = 2420,  // "" -> SS 2420 full dump
            REQUEST_STRONGHOLD_DEPOSIT                = 2421,  // "<cur>|<amt>" (cur 1=Coins,2=Souls)
            REQUEST_STRONGHOLD_ACTION                 = 2422,  // "UPG|<key>" | "PROD|<id>" | "EXP|<slot>"
            // Mystic Enchants v2 (deterministic 24-socket B+C) — collection coexists with affixes.
            REQUEST_ENCHANT_CATALOG                   = 2300,  // full catalog
            REQUEST_ENCHANT_KNOWN                     = 2301,  // account collection + state
            REQUEST_BUY_MYSTIC_EXTRACT                = 2302,  // RETIRED (v1 gamble) — no handler
            REQUEST_APPLY_MYSTIC_ENCHANTS             = 2303,  // apply sockets: "<gear>:<affix>:<enchant>:<tier>;..."
            REQUEST_MYSTIC_TIER_UP                    = 2304,  // Phase3 Catalyst tier-up: "<enchant>" (reuses retired 2304)
            REQUEST_MYSTIC_TARGET_CRAFT               = 2305,  // Phase3 Essence target-craft: "<enchant>" (reuses retired 2305)
            REQUEST_MYSTIC_LOCK_SOCKET                = 2306,  // Phase3 lock/fracture: "<gear>:<affix>[:<0|1>]" (reuses retired 2306)
            REQUEST_COLLECTION_REFORGE_MYSTIC         = 2307,  // RETIRED (v1 gamble) — no handler
            REQUEST_DESTROY_MYSTIC_ENCHANT            = 2308,  // clear a socket: "<gear>:<affix>"
            REQUEST_MYSTIC_SCROLLS                    = 2309,  // RETIRED (v1 gamble) — no handler
            // Character Advancement (Ascension grid) — mirrors !LoomAscensionShim/net.lua
            REQUEST_ADV_CATALOG                       = 2100,
            REQUEST_ADV_KNOWN                         = 2101,
            REQUEST_ADV_LEARN                         = 2102,  // "<entryId>"
            REQUEST_ADV_UNLEARN                       = 2103,  // "<entryId>"
            REQUEST_ADV_LOCK                          = 2104,  // "<entryId>,<0|1>"
            REQUEST_ADV_INSPECT                       = 2105,  // "<targetName>"
            REQUEST_ADV_APPLY_BUILD                   = 2106,  // "<entry>:<rank>;..."
            // CoffingQuest Perks (Worldsoul class-trees -> XP perks). 2210-2213 band.
            // NOTE: 2200/2201 are taken CLIENT-SIDE by Skill Cards in !LoomShim/net.lua
            // (no server handler, so absent from this enum) — Perks must clear them, hence
            // 2210+. Account-wide, XP-funded; mirror in !LoomShim/net.lua. See LoomPerks.cpp.
            REQUEST_PERKS_STATE                       = 2210,  // "" -> SS 2210 full perk state
            REQUEST_PERK_RANKUP                       = 2211,  // "<perkId>" rank up by one
            REQUEST_PERK_RESPEC                       = 2212,  // "" clear all allocations (free refund)
            REQUEST_PERK_TOGGLE                       = 2213,  // "<0|1>" set the 10%-of-XP siphon
            // Mythic+ (keystone dungeons). 2510-2513: the CoA grid already owns
            // 2500-2502 on this prefix (LoomCoA.cpp + CoA.lua) — do not collide.
            REQUEST_MPLUS_STATE                       = 2510,
            REQUEST_MPLUS_ACTIVATE                    = 2511,
            REQUEST_KEYSTONE_INFO                     = 2512,  // "<keystoneItemId>"
            REQUEST_MPLUS_MAPDATA                     = 2513,  // "<dungeonId>"
            // Mythic menu (Option B — Mythic as an intent flag layered on a Heroic
            // instance; NO new Difficulty enum). 2530-2531 is the FREE band the
            // approval reserved (2510-2513 = M+, CoA owns 2500-2502). The menu is a
            // SECOND activation surface alongside the keystone socket. Mirror in
            // !LoomShim/net.lua (CS table).
            REQUEST_MYTHIC_MENU_SET                   = 2530,  // "<0|1>" arm/disarm Mythic intent for the next instance entry
            REQUEST_MYTHIC_MENU_STATE                 = 2531,  // "" -> SS 2530 (armed/available/level)
            // Challenges / Trials
            REQUEST_CHALLENGES_QUERY                  = 2800,
            REQUEST_CHALLENGE_START                   = 2801,  // "<challengeId>"
            REQUEST_CHALLENGE_STOP                    = 2802,
            REQUEST_CHALLENGE_COMPLETIONS             = 2803,
            REQUEST_TRIALS_QUERY                      = 2810,
            REQUEST_TRIAL_ACTIVATE                    = 2811,  // "<trialId>"
            REQUEST_TRIAL_DEACTIVATE                  = 2812,
            REQUEST_TRIAL_SAVE                        = 2813,  // "<name>\t<body>"
            REQUEST_TRIAL_DELETE                      = 2814,  // "<trialId>"
            REQUEST_TRIAL_RATE                        = 2815,  // "<trialId>"
            // Build library / editor
            REQUEST_BUILDS_QUERY                      = 2900,  // "<filter>"
            REQUEST_BUILD_GET                         = 2901,  // "<buildId>"
            REQUEST_BUILD_SAVE                        = 2902,  // "<name>\t<class>\t<spec>\t<body>"
            REQUEST_BUILD_RATE                        = 2903,  // "<buildId>"
            REQUEST_BUILD_DELETE                      = 2904,  // "<buildId>"
            REQUEST_BUILD_BOOKMARK                    = 2905,  // "<buildId>,<0|1>"
            // Affix Collection (mod-loom-loot owns the handlers). Account-wide
            // gold unlock store + free chosen-affix apply. Clean 2600 band.
            REQUEST_AFFIX_COLLECTION                  = 2600,  // "" (catalog + owned)
            REQUEST_AFFIX_UNLOCK                      = 2601,  // "<affixId>"
            REQUEST_AFFIX_COLLECTION_APPLY            = 2602,  // "<affixId>,<bag>,<slot>"
            REQUEST_AFFIX_GRANT_ALL                   = 2603,  // "" (GM only)
            // Mounts collection — GM-only "Grant All Mounts" (CoffingQuest_Mounts).
            // Learns every SKILL_MOUNTS (777) spell on the server. Clean 2604 slot.
            REQUEST_MOUNT_GRANT_ALL                   = 2604,  // "" (GM only)
            // B2 — per-item affix rank upgrade (mod-loom-loot owns the handlers).
            REQUEST_AFFIX_UPGRADE                     = 2605,  // "<bag>,<slot>,<slotIdx>"
            REQUEST_AFFIX_ITEM_STATE                  = 2606,  // "<bag>,<slot>"
            // Ser Coffington's Trader Emporium (R2-16). Clean 2700 band — verified
            // empty in the opcode space (LoomComm.h + !LoomShim/net.lua). Paid with
            // bag-item currencies (Coins 1297307 + Shards 1297308), not account DP.
            REQUEST_EMPORIUM_CATALOG                  = 2700,  // "" (catalog + balances)
            REQUEST_EMPORIUM_PURCHASE                 = 2701,  // "<entryId>"
            // Vanity Collection aggregator (unified companions/toys/mounts). Clean 2006 slot.
            REQUEST_VANITY                            = 2006,  // "" -> SS 2006 unified payload
            // Warbands (account-wide Bank/Currency/Reputation/XP-bonus umbrella;
            // LoomWarbands.cpp). Clean 2026-2040 band — verified empty gap between
            // Vanity (2006) and Character Advancement (2100), re-confirmed against
            // live LoomComm.h 2026-07-02. Lockstep: CoffingQuest_Warbands addon.
            REQUEST_WARBAND_GOLD_STATE                = 2026,  // "" -> SS 2036
            REQUEST_WARBAND_GOLD_DEPOSIT               = 2027,  // "<copper>"
            REQUEST_WARBAND_GOLD_WITHDRAW              = 2028,  // "<copper>"
            REQUEST_WARBAND_TAB_PURCHASE               = 2029,  // "<tab_index>" 1-based, next tab beyond tabs_unlocked
            REQUEST_WARBAND_CURRENCY_STATE             = 2030,  // "" -> SS 2037
            REQUEST_WARBAND_REPUTATION_STATE           = 2031,  // "" -> SS 2038
            REQUEST_WARBAND_XP_BONUS_STATE             = 2032,  // "" -> SS 2039 (display-only; the modifier applies server-side unconditionally)
            // Realm Bank v1 was retrieve-only (CS 53-55, GM `.realmbank add` only).
            // This is the player-facing deposit opcode Warband Bank needs — lives in
            // the Warbands band (not 56-59, which Phase 0 left deliberately unclaimed)
            // since it's new Warband Bank scope, not a Realm Bank v1 feature. Handled
            // in LoomRealmBank.cpp alongside the existing CS 53-55 handlers.
            REQUEST_WARBAND_BANK_DEPOSIT               = 2033,  // "item,<entry>,<amt>" deposits from bags into the currently-open Realm tab (CS 53) -> SS 107 + SS 105 resync
            // Warbound Until Equipped (Phase 5, LoomWarboundItems.cpp) — a SEPARATE
            // instanced store from Realm Bank (account_loom_warband_instanced carries
            // enchant/gem/random-prop/durability; Realm Bank is entry+count only and
            // would silently strip that data). Deposit is entry-addressed (Warbound
            // items are curated equipment; multiple identical entries in one
            // player's bags at once is not a supported case). Withdraw is by
            // 0-based list position, same convention as Realm Bank's CS 54.
            REQUEST_WARBOUND_STATE                    = 2034,  // "" -> SS 2041
            REQUEST_WARBOUND_DEPOSIT                  = 2035,  // "item,<entry>" -> SS 2040 + SS 2041 resync
            REQUEST_WARBOUND_WITHDRAW                 = 2036,  // "<slot>" -> SS 2040 + SS 2041 resync
            // Warbound CATALOG (2026-07-03) — the full list of item entries that are
            // Warbound-eligible (not the player's OWN stored items, which is CS 2034
            // above). Pushed automatically at login (no need to request it in the
            // normal case); this opcode exists so the client can re-sync on demand
            // (e.g. addon reload). Consumed by the tooltip hook that shows "Warbound
            // Until Equipped" + recolors the name — see CoffingQuest_Warbands.lua.
            REQUEST_WARBOUND_CATALOG                  = 2037,  // "" -> SS 2042
            // The Bazaar (rotating cosmetics store; sibling of the Emporium). Clean
            // 2710 band — 2700/2701 = Emporium, 2720-2726 = NPC creator, so 2710/2711
            // are free. Same bag-item currencies (Coins 1297307 + Shards 1297308),
            // but only a deterministic weekly K-subset of the pool is in stock.
            REQUEST_BAZAAR_CATALOG                    = 2710,  // "" (current stock + balances + rotation timer)
            REQUEST_BAZAAR_PURCHASE                   = 2711,  // "<entryId>"
            // In-game NPC Creator (GM-only). Verified-empty 2720-2726 band — the
            // design's 2700-2706 collides with Ser Coffington's Emporium (2700/2701).
            // Keep these in lockstep with !LoomShim/net.lua (CS table).
            REQUEST_NPC_LIST                          = 2720,  // ""        list all custom NPCs
            REQUEST_NPC_GET                           = 2721,  // "<entry>" full row for the editor
            REQUEST_NPC_SAVE                          = 2722,  // "<scalars>|<equip>|<behav>|<name>"  entry 0 = create (old "<scalars>|<equip>|<name>" still accepted)
            REQUEST_NPC_SPAWN                         = 2723,  // "<entry>" spawn at GM position
            REQUEST_NPC_DELETE                        = 2724,  // "<entry>" despawn + drop rows
            REQUEST_NPC_EQUIP                         = 2725,  // "<entry>,<slot>,<a|w>,<value>"  one slot
            REQUEST_NPC_PREVIEW                       = 2726,  // "<entry>" temp-spawn the real mirror path
            // Phase 5 management verbs — same 2720 band (2727-2729 verified empty).
            REQUEST_NPC_SPAWNS                        = 2727,  // "<entry>" list persisted spawns of the entry (guid/map/coords)
            REQUEST_NPC_DESPAWN                       = 2728,  // "<entry>[,<spawnId>]" despawn ONE spawn, or ALL of the entry when spawnId omitted/0; keeps the definition
            REQUEST_NPC_GOSSIP_CHECK                  = 2729,  // "<menuId>" does gossip_menu know this id? (editor validate affordance)
            REQUEST_NPC_PREVIEW_LIVE                  = 2730,  // "<r>,<g>,<skin>,<face>,<hstyle>,<hcolor>,<fhair>,<scale100>|<a0..a10>,<w0..w2>" | "stop"  transient no-save live appearance preview
            // Companions (Option C — lightweight summoned friendly ALLY; LoomCompanions.cpp).
            // Clean 2920-2929 band (NPC creator 2720-2729, builds 2900-2905 below it).
            // Mirror in !LoomShim/net.lua (CS table). Per-character selection persisted.
            REQUEST_COMPANION_STATE                   = 2920,  // "" -> SS 2920 (catalog + selected + summoned)
            REQUEST_COMPANION_SELECT                  = 2921,  // "<companionId>" pick + persist the active companion
            REQUEST_COMPANION_SUMMON                  = 2922,  // "" summon the selected companion (follow + assist)
            REQUEST_COMPANION_DISMISS                 = 2923,  // "" despawn the active companion
            // Player-created PERSONAL companions (un-GM-locked create path). Any
            // player creates their own companion by picking a whitelisted model +
            // name; it becomes a personal (owner-only) entry in their roster.
            REQUEST_COMPANION_CREATE                  = 2924,  // "<displayId>|<name>" create a personal companion
            REQUEST_COMPANION_DELETE                  = 2925,  // "<companionId>" delete one of your own personal companions
            // Full Character Names (RPHeaven-style First/Middle/Last; LoomFullNames.cpp
            // + the char-select glue cache exporter). Clean 2940/2941 band — 2920-2929
            // is the Companions band and nothing sits in the 2930s; verified free here
            // and in !LoomShim/net.lua (CS table). Keep both in lockstep. Lockstep
            // addon: CoffingQuest_FullName.
            REQUEST_FULLNAME_GET                      = 2940,  // "" own | "<charName>" by-name (tooltips later) -> SS 2940
            REQUEST_FULLNAME_SET                      = 2941,  // "<first>|<middle>|<last>" (middle may be empty) -> SS 2941 + SS 2940
        };
    }

    // Server -> Client opcodes (mirrors the SS table in projectebonhold.lua).
    namespace SS
    {
        enum Op : uint32
        {
            SEND_ACKNOWLEDGEMENT                      = 0,
            // SS 1/2 (SEND_SHOP_DATA/SEND_ACCOUNT_DP) retired with the DP Shop cleanup
            // above — see the CS-side note. Numbers deliberately left unclaimed.
            SEND_LOADOUTS                             = 3,
            SEND_CREATED_LOADOUT                      = 4,
            SEND_UPDATED_LOADOUT                      = 5,
            SEND_SKILL_TREE_UPDATE_SPELL_CAST_RESULT  = 6,
            SEND_INSTANCE_ENTERED                     = 9,
            SEND_INSTANCE_ENCOUNTERS_COMPLETED        = 10,
            SEND_INSTANCE_ENCOUNTERS_HIDE             = 11,
            // SS 12 (SEND_JUNK_SOLD) retired with the DP Shop cleanup above.
            SEND_PLAYER_RUN_DATA                      = 13,
            SEND_PLAYER_SOUL_POINTS_MULTIPLIER        = 14,
            SEND_PLAYER_UPDATED_COMMITTED_SOUL_POINTS = 15,
            SEND_PLAYER_PERK_CHOICE                   = 16,
            SEND_PLAYER_PERK_GRANTED                  = 18,
            // One-time echo name/icon catalog pushed on login so the client can
            // label custom echo spell ids (200xxx) that are absent from its
            // Spell.dbc. Body: "<spell>,<name>,<icon>;<spell>,<name>,<icon>;..."
            SEND_PLAYER_PERK_NAMES                    = 19,
            SEND_PLAYER_ITEMS_SAVED                   = 21,
            SEND_PLAYER_INTENSITY_POINTS              = 30,
            SEND_PLAYER_LEARNED_SPELL_ON_LEVEL_UP     = 31,
            SEND_PLAYER_SPEC_INDEX                    = 32,
            SEND_WRONG_PATCH                          = 33,
            SEND_CONTENT_VOID_STORAGE                 = 100,
            SEND_OBJECTIVES_PROPOSALS                 = 101,
            SEND_CURRENT_OBJECTIVE                    = 102,
            // Realm Bank (R2-15) replies — same wire framing as void storage.
            SEND_CONTENT_REALM_BANK                   = 105,  // "<tab>;<entry>;<count>;..." (same format as SS 100)
            SEND_REALM_BANK_RETRIEVE_RESULT           = 106,  // "1" | "0,<reason>"
            SEND_REALM_BANK_DEPOSIT_RESULT            = 107,  // "1,<entry>,<count>,<tab>,<slot>" | "0,<reason>"
            // SS 108-109 (SEND_REAGENT_BANK_STATE/RESULT) retired with the Reagent Bank
            // cleanup above.
            // Loom Resource Bank replies. Snapshot carries item_class so the client buckets arbitrary items.
            SEND_RESOURCE_BANK_STATE                  = 110,  // "<entry>,<class>,<subclass>,<count>;..." (whole vault)
            SEND_RESOURCE_BANK_RESULT                 = 111,  // "1,<msg>" | "0,<msg>"  (status toast)
            // Loom Loot Filter replies.
            SEND_LOOTFILTER_STATE                     = 112,  // "<payload>" (toggles;category-actions)
            SEND_LOOTFILTER_RESULT                    = 113,  // "1,<msg>" | "0,<msg>"
            SEND_LOOTDB_RESULTS                       = 114,  // "<entry>,<name>,<src1~pct1|src2~pct2|...>;..." loot DB hits (pct = drop chance, 1 decimal; 0 = unknown/reference)
            SEND_TRACKER_STATE                        = 115,  // "<e1>,<e2>,..." tracked item entries
            SEND_ATTUNE_STATE                         = 116,  // "<entry>:<progress>;..." account attune progress
            SEND_ATTUNE_METERS                        = 117,  // "bagPct,bagN,eqPct,eqN,attunablesInBags"
            // LIVE attunement stat-dividend reply. 118 verified FREE (SS jumps 117 -> 206/103).
            // Per category: CLOTH|LEATHER|MAIL|PLATE|WEAPON|MISC (fixed order). Format:
            //   "<pct>|<cat>#<activeN>#<aS:av,...>#<iS:iv,...>~<cat>#..."
            //   <pct> = dividend pct *100 (e.g. "10"); active block = applied stats, inactive = display-only.
            //   Each stat token "<statKey>:<value>"; statKeys are the ITEM_MOD_* ids (sta=7 etc.) + ARMOR=-1.
            SEND_ATTUNE_DIVIDEND                      = 118,  // see format above
            // In-game Changelog reply (CS 69). 119 verified FREE (SS band jumps
            // 118 -> 206/103). Newline-joined protocol lines, newest entry first:
            //   E|<id>|<yyyy-mm-dd>   starts an entry
            //   B|<body line>         one body line of the current entry
            // Chunked by the normal Loom::Send path; the client reassembles.
            SEND_CHANGELOG                            = 119,  // see format above
            // Loot Filter RULES reply (CS 73). 120 verified FREE (SS band jumps
            // 119 -> 206/103). Newline-joined protocol lines (chunked by Loom::Send;
            // the client reassembles), LootDB/Stronghold pattern:
            //   MSG|<1|0>|<text>                       (only after a mutation)
            //   BEG|<count>|<curZoneId>|<curZoneName>  (feeds the "Current Zone" pick)
            //   R|<id>|<en>|<zoneId>|<zoneName>|<act>|<qmin>|<qmax>|<class>|<sub>|<bind>|<label>|<substr>
            //   END
            SEND_LOOTRULES                            = 120,  // see format above
            // pushed on login: "1" if the account is GM (security >= 2) else "0";
            // gates the client dev tools (Echoes grant/revoke) on GM, not realm name.
            SEND_DEV_STATUS                           = 206,
            SEND_BANISH_REPLACEMENT_PERK              = 103,
            SEND_FREEZE_PERK_RESULT                   = 104,
            SEND_HARDMODE_DATA                        = 500,
            SEND_HARDMODE_SET_RESULT                  = 501,
            SEND_AFFIX_EXTRACTION_RESULT              = 510,
            SEND_AFFIX_EXTRACTION_INFO                = 511,
            SEND_AFFIX_APPLY_RESULT                   = 512,
            SEND_LEARNED_AFFIXES                      = 513,
            SEND_AFFIX_APPLY_INFO                     = 514,
            SEND_ITEM_AFFIX_LABELS                    = 515,
            SEND_UNLEARN_SPELL_RESULT                 = 516,
            SEND_GM_TICKET_CREATE_RESULT              = 520,
            SEND_PRESTIGE_DATA                        = 530,
            SEND_ACTION_TRACKER_INFO                  = 700,
            SEND_INSTANCE_RESET_RESULT                = 701,
            SEND_CHECKPOINTS_DATA                     = 800,
            SEND_PLAYER_PERK_SELECTION_RESULT         = 1000,
            SEND_PLAYER_IS_BLOCKED                    = 900,
            SEND_MANASTORM_STATE                      = 2400,
            SEND_MANASTORM_ENTER_RESULT               = 2401,
            SEND_MANASTORM_LEAVE_RESULT               = 2402,
            SEND_MANASTORM_LOADOUT                    = 2403,
            SEND_MANASTORM_EVENT                      = 2404,
            // Stage-4 in-run spell vendor replies.
            SEND_MANASTORM_SPELL_CATALOG              = 2405,  // "<coinItem>,<shardItem>,<coins>,<shards>|<id>#<spellId>#<coins>#<shards>#<owned0|1>#<name>---..."
            SEND_MANASTORM_SPELL_BUY_RESULT           = 2406,  // "1,<catalogId>" | "0,<reason>"
            SEND_MANASTORM_TOWER_STATE                = 2410,
            // LoomStronghold: one opcode carries newline-joined protocol lines
            // (HDR|… / BEG|… / ROW|… / END|… / MSG|…); the client splits + parses.
            SEND_STRONGHOLD                           = 2420,
            // Mystic Enchants v2 (deterministic 24-socket B+C)
            SEND_ENCHANT_CATALOG                          = 2300,  // "<spell>,<name>,<desc>,<quality>,<maxstack>,<icon>,<affix>,<baseMag>;..."
            SEND_ENCHANT_KNOWN                            = 2301,  // "<unlockedTier>,<known>,<level>,<socketCostBase>,<catalyst>,<essence>|<spell>:<stacks>:<maxTier>;..."
            SEND_MYSTIC_RESULT                            = 2302,  // RETIRED (v1 gamble) — never sent
            SEND_MYSTIC_ENCHANT_APPLY_RESULT              = 2303,  // "<token>"  (RE_APPLY_OK | RE_APPLY_FAIL)
            SEND_MYSTIC_TIER_UP_RESULT                    = 2304,  // Phase3: "1,<enchant>,<newTier>" | "0,<reason>" (reuses retired 2304)
            SEND_MYSTIC_TARGET_CRAFT_RESULT               = 2305,  // Phase3: "1,<enchant>" | "0,<reason>" (reuses retired 2305)
            SEND_MYSTIC_LOCK_RESULT                       = 2306,  // Phase3: "1,<gear>,<affix>,<locked>" | "0,<reason>" (reuses retired 2306)
            SEND_MYSTIC_ENCHANT_COLLECTION_REFORGE_RESULT = 2307,  // RETIRED (v1 gamble) — never sent
            SEND_MYSTIC_ENCHANT_DESTROY_RESULT            = 2308,  // "RE_DESTROY_OK,<gear>,<affix>" | "RE_DESTROY_FAIL_LOCKED,<gear>,<affix>"
            SEND_MYSTIC_SCROLLS                           = 2310,  // RETIRED (v1 gamble) — never sent
            SEND_MYSTIC_SLOTS                             = 2311,  // "<gear>:<affix>:<enchant>:<tier>:<locked>;..."
            // Character Advancement (mirrors !LoomAscensionShim/net.lua)
            SEND_ADV_CATALOG                              = 2100,
            SEND_ADV_KNOWN                                = 2101,
            SEND_ADV_ACTION_RESULT                        = 2102,  // "<entryId>,<0|1>,<reason?>"
            SEND_ADV_INSPECT                              = 2105,  // "<guidLow>,<ae>,<te>,<cp>|<entry>:<rank>:<locked>;..."
            // CoffingQuest Perks replies (2210-2212). Client holds the static catalog
            // (PerkDatabase.lua); the server sends only dynamic state (balances + ranks).
            SEND_PERKS_STATE                              = 2210,  // "<spendable>,<lifetime>,<committed>,<toggle>_<perkId>:<rank>;..."
            SEND_PERK_RESULT                              = 2211,  // "1,<perkId>,<rank>,<spendable>" | "0,<reason>"
            SEND_PERK_XP                                  = 2212,  // "<spendable>,<lifetime>,<committed>,<toggle>"
            // Mythic+ (2510-2513 — CoA owns SS 2500/2501 on this prefix)
            SEND_MPLUS_STATE                              = 2510,
            SEND_MPLUS_ACTIVATE_RESULT                    = 2511,  // "1" | "0,<reason>"
            SEND_KEYSTONE_INFO                            = 2512,  // "<keystoneItemId>,<level>,<dungeon>"
            SEND_MPLUS_MAPDATA                            = 2513,
            // Mythic menu state reply (Option B). 2530 is free on the SS side
            // (SS 2510-2513 = M+). Body: "<armed0|1>,<available0|1>,<level>".
            //   armed     = the player's Mythic intent flag is set for next entry
            //   available = player is at max level AND standing where a menu set is
            //               meaningful (eligible to arm); purely advisory for the UI
            //   level     = the level the next ArmRun would use (keystone level if
            //               held, else Loom.Mplus.MenuBaseLevel)
            SEND_MYTHIC_MENU_STATE                        = 2530,  // "<armed>,<available>,<level>"
            // Challenges / Trials
            SEND_CHALLENGES_LIST                          = 2800,  // "<id>,<name>,<groupId>,<active>,<completions>;..."
            SEND_CHALLENGE_RESULT                         = 2801,  // "1" | "0,<reason>"
            SEND_CHALLENGE_COMPLETIONS                    = 2803,  // "<id>:<count>:<bestLevel>;..."
            SEND_TRIALS_LIST                              = 2810,  // "<id>,<name>,<owned>,<active>,<rating>;..."
            SEND_TRIAL_RESULT                             = 2811,  // "1" | "0,<reason>"
            // Build library
            SEND_BUILDS_LIST                              = 2900,  // "<id>,<name>,<class>,<spec>,<rating>,<owned>,<bookmarked>;..."
            SEND_BUILD_DETAIL                             = 2901,  // "<id>|<entry>:<rank>;..."
            SEND_BUILD_RESULT                             = 2902,  // "1,<newId?>" | "0,<reason>"
            // Affix Collection (mod-loom-loot owns the handlers). Clean 2600 band.
            SEND_AFFIX_COLLECTION                         = 2600,  // "<ownedCsv>|<affixId>,<tier>,<gold>,<stat>,<name>;..."
            SEND_AFFIX_UNLOCK_RESULT                      = 2601,  // "1,<affixId>" | "0,<reason>"
            SEND_AFFIX_COLLECTION_APPLY_RESULT            = 2602,  // "1,<affixName>" | "0,<reason>"
            SEND_AFFIX_GRANT_ALL_RESULT                   = 2603,  // "1,<count>" | "0,<reason>"
            // Mounts collection — GM-only "Grant All Mounts" reply.
            SEND_MOUNT_GRANT_ALL_RESULT                   = 2604,  // "1,<count>" | "0,<reason>"
            // B2 — per-item affix rank upgrade replies.
            SEND_AFFIX_UPGRADE_RESULT                     = 2605,  // "1,<newRank>,<gold>,<emblems>" | "0,<reason>"
            SEND_AFFIX_ITEM_STATE                         = 2606,  // "<slotIdx>,<kind>,<affixId>,<rank>,<gold>,<emblems>,<name>;..."
            // Vanity Collection aggregator reply. Clean 2006 slot.
            SEND_VANITY                                   = 2006,  // "<cO>/<cT>,<tO>/<tT>,<mO>|C:<e>:<o> ...;T:<e>:<o> ...;M:<spell> ..."
            // Warbands replies (2026-07-02). Clean 2036-2040 slots (SS jumps 2006 -> 2100
            // otherwise). SEND_WARBAND_RESULT is the shared toast for every Warbands verb.
            SEND_WARBAND_GOLD_STATE                       = 2036,  // "<copper>,<tabsUnlocked>,<nextTabCostCopper|0>"
            SEND_WARBAND_CURRENCY_STATE                   = 2037,  // "<key>,<amount>;..."
            SEND_WARBAND_REPUTATION_STATE                 = 2038,  // "<factionId>,<standing>;..."
            SEND_WARBAND_XP_BONUS_STATE                   = 2039,  // "<altCount>,<pct>"
            SEND_WARBAND_RESULT                           = 2040,  // "1,<msg>" | "0,<msg>"
            // Warbound Until Equipped (Phase 5). Reuses SEND_WARBAND_RESULT for its toast.
            SEND_WARBOUND_STATE                           = 2041,  // "<slot>,<entry>,<enchant>,<gem1>,<gem2>,<gem3>,<randomProp>,<durability>;..."
            SEND_WARBOUND_CATALOG                         = 2042,  // "<entry>;<entry>;..." — every Warbound-eligible entry, chunked automatically by Loom::Send if large
            // Ser Coffington's Trader Emporium (R2-16). Clean 2700 band.
            SEND_EMPORIUM_CATALOG                         = 2700,  // "<coinItem>,<shardItem>,<coins>,<shards>|P<cat>:<c>:<s>;...|<entry>#<cat>#<cosmeticId>#<owned>---..."
            SEND_EMPORIUM_PURCHASE_RESULT                 = 2701,  // "1,<entry>" | "0,<reason>"
            // The Bazaar (rotating cosmetics store). Clean 2710 band.
            SEND_BAZAAR_CATALOG                           = 2710,  // "<coinItem>,<shardItem>,<coins>,<shards>,<secsToRotation>|P<cat>:<rarity>:<c>:<s>;...|<entry>#<cat>#<deliverType>#<assetId>#<rarity>#<owned>---..."
            SEND_BAZAAR_PURCHASE_RESULT                   = 2711,  // "1,<entry>" | "0,<reason>"
            // In-game NPC Creator replies (2720-2729). Keep in lockstep with
            // !LoomShim/net.lua (SS table).
            SEND_NPC_LIST            = 2720,  // "<entry>,<race>,<gender>,<base>,<scale>\t<name>\n..."
            SEND_NPC_DATA            = 2721,  // "<scalars>|<equip>|<behav>|<name>"
            SEND_NPC_SAVE_RESULT     = 2722,  // "1,<entry>" | "0,<reason>"
            SEND_NPC_SPAWN_RESULT    = 2723,  // "1,<entry>,<spawnId>" | "0,<reason>"
            SEND_NPC_DELETE_RESULT   = 2724,  // "1,<entry>" | "0,<reason>"
            SEND_NPC_EQUIP_RESULT    = 2725,  // "1,<entry>,<refreshed>" | "0,<reason>"
            SEND_NPC_PREVIEW_RESULT  = 2726,  // "1,<entry>,<spawnId>" | "0,<reason>"
            SEND_NPC_SPAWNS          = 2727,  // "<entry>|<guid>,<map>,<x>,<y>,<z>\n..."  (bare "<entry>|" = no spawns)
            SEND_NPC_DESPAWN_RESULT  = 2728,  // "1,<entry>,<removed>" | "0,<reason>"
            SEND_NPC_GOSSIP_RESULT   = 2729,  // "1,<menuId>,<textId;textId;...>" | "0,<menuId>"  (menuId 0 always OK = "no menu")
            SEND_NPC_PREVIEW_LIVE_RESULT = 2730,  // "1,<guid>" | "0,<reason>"
            // Companions (Option C) replies. Clean 2920/2921. Mirror in net.lua (SS table).
            SEND_COMPANION_STATE     = 2920,  // "<selected>,<summoned0|1>|<id>:<creatureEntry>:<name>;..."
            SEND_COMPANION_RESULT    = 2921,  // "1,<msg>" | "0,<msg>"  (status toast)
            // Full Character Names replies (LoomFullNames.cpp). Clean 2940/2941 —
            // SS side of the same free band as the CS pair. Mirror in net.lua (SS table).
            SEND_FULLNAME            = 2940,  // "<charName>|<first>|<middle>|<last>" (all-empty fields = no record)
            SEND_FULLNAME_RESULT     = 2941,  // "1,<msg>" | "0,<msg>"  (status toast)
        };
    }

    // A subsystem handler: receives the decoded body for its opcode.
    using Handler = std::function<void(Player* /*player*/,
                                       std::string const& /*body*/)>;

    // Register a handler for a CS opcode. Call at startup (e.g. from a
    // WorldScript::OnBeforeConfigLoad in each subsystem). Last registration
    // for a given opcode wins.
    void RegisterHandler(uint32 opcode, Handler handler);

    // Send a framed (and, if needed, chunked) addon message to a player.
    void Send(Player* player, uint32 opcode, std::string const& body);

    // Convenience: split a tab/comma/semicolon-delimited body. Kept here so
    // every subsystem parses payloads the same way.
    std::vector<std::string> Split(std::string const& s, char delim);

    // Manastorm cross-module hooks (defined in LoomManastorm.cpp). Callable from
    // other linked Loom modules (e.g. mod-loom-vigil / TowerOfSouls.cpp).
    namespace Manastorm
    {
        // Grant the player OPENABLE archetype Reliquary cache token(s) keyed off
        // their character-level band + class archetype. count = 1 + bonusCaches.
        // Locks the manastorm mutex internally (callers must NOT hold it).
        // Returns the granted container item id, or 0 if none was granted.
        uint32 GrantCacheForLevel(Player* player, uint32 bonusCaches = 0);
    }
}

void AddSC_loom_comm();

#endif // MOD_LOOM_COMM_H
