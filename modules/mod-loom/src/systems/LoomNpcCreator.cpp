/*
 * mod-loom — LoomNpcCreator.cpp
 *
 * Phase 1 of the in-game NPC Creator: a Keira3-style editor that renders a fully
 * customized player-race character as a PERMANENT DB creature via the
 * SMSG_MIRRORIMAGE_DATA path. This vertical slice is command-driven only — no
 * addon, no AAM0x9 opcodes yet (those land in Phase 3).
 *
 * What this file does:
 *   1. Loads every loom_custom_npc row into an in-memory cache at startup and
 *      runtime-registers a creature_template per row (base display from
 *      GetPlayerInfo(race, CLASS_WARRIOR) by gender; unit_flags2 |= 0x10
 *      UNIT_FLAG2_MIRROR_IMAGE so the 3.3.5 client requests mirror data with no
 *      auras; CheckCreatureTemplate once).
 *   2. A ServerScript that intercepts CMSG_GET_MIRRORIMAGE_DATA for our custom
 *      creatures (via the OnMirrorImageDataRequest core hook) and builds the
 *      byte-exact 68-byte SMSG_MIRRORIMAGE_DATA packet from the STORED appearance.
 *   3. A GM command `.npccreate <race> <gender>` that allocates the next free
 *      entry in 610000-619999 under a transaction, inserts a loom_custom_npc row
 *      with a sane default appearance, registers the template, and spawns it at
 *      the GM's position (mirrors cs_npc HandleNpcAddCommand).
 *
 * loom_custom_npc lives in the WORLD database (it maps to creature entries).
 *
 * The mirror packet layout MUST match WorldSession::HandleMirrorImageDataRequest
 * (SpellHandler.cpp) byte-for-byte:
 *   ObjectGuid guid
 *   uint32 displayId
 *   uint8  race, uint8 gender, uint8 class
 *   uint8  skin, face, hair, haircolor, facialhair
 *   uint32 guildId (sent as 0 for an NPC)
 *   uint32 x11      armor display ids (head..tabard) — Phase 2 sends the STORED ids
 *
 * Phase 2 (EQUIPMENT) adds:
 *   - 11 armor DISPLAY ids + 3 weapon ITEM ENTRIES on loom_custom_npc (the .cpp loads
 *     them into the cache; armor rides the mirror packet, weapons ride the creature's
 *     UNIT_VIRTUAL_ITEM_SLOT_ID fields, set on AddToWorld via an AllCreatureScript).
 *   - `.npcequip`/`.npcgear <entry> <slot> <displayId|itemEntry>` (GM) to set gear,
 *     persist it, and live-refresh visible spawns (toggle UNIT_FLAG2_MIRROR_IMAGE).
 *
 * Phase 4 (BEHAVIOR / STATS) adds 14 creature_template fields surfaced by the editor's
 * Stats + Behavior tabs (minlevel/maxlevel/faction/unit_class/npc_type/rank/health_mod/
 * mana_mod/npcflag/ai_name/gossip_menu_id/movement_type/flags_extra; scale already
 * existed). They load into the cache (LoadAll), apply to the runtime template in
 * RegisterTemplate, persist in SaveNpcRow, and ride a NEW 4th '|' "behav" section on
 * the SAVE(2722)/GET(2721) wire (scalars|equip|behav|name) — an old 3-section client
 * still saves cleanly. npcflag + faction push live to existing spawns (RefreshAppearance);
 * stat mods (level/health/mana) only take effect on respawn. flags_extra is masked to a
 * GM-safe whitelist; ai_name is trust-listed to {"","SmartAI"}.
 *
 * Phase 5 (MANAGEMENT) adds three verbs on the same 2720 band:
 *   2727 SPAWNS       "<entry>"            → list the entry's persisted creature rows
 *                                            (guid/map/coords) for the editor's spawn list.
 *   2728 DESPAWN      "<entry>[,<spawnId>]" → remove ONE spawn placement (or ALL when
 *                                            spawnId omitted/0) — live object + creature
 *                                            row — while KEEPING the definition.
 *   2729 GOSSIP CHECK "<menuId>"           → validate a gossip_menu id from the in-memory
 *                                            store (editor validate affordance).
 * SAVE additionally rejects a faction that is not a real FactionTemplate.dbc row
 * ("0,badfaction") — Phase 4 polish, closing the last unvalidated behav enum.
 */

#include "Chat.h"
#include "Config.h"
#include "Creature.h"
#include "DatabaseEnv.h"
#include "DBCStores.h"          // sCreatureDisplayInfoStore
#include "LoomComm.h"           // Phase 3 — AAM0x9 addon-message transport (UI opcodes)
#include "Log.h"
#include "Map.h"
#include "MapMgr.h"             // sMapMgr (Phase 5 despawn: find the spawn's loaded map)
#include "ObjectGuid.h"
#include "ObjectMgr.h"
#include "Opcodes.h"            // SMSG_MIRRORIMAGE_DATA
#include "Player.h"
#include "ScriptMgr.h"
#include "SharedDefines.h"      // CLASS_WARRIOR, CREATURE_TYPE_HUMANOID, GENDER_*, RACE_*
#include "TemporarySummon.h"    // TempSummon (Phase 3 preview spawn)
#include "Unit.h"               // BASE_ATTACK_TIME
#include "UnitDefines.h"        // UNIT_FLAG2_MIRROR_IMAGE
#include "World.h"
#include "WorldPacket.h"
#include "WorldSession.h"
#include <cctype>
#include <cmath>
#include <cstdlib>
#include <string>
#include <unordered_map>
#include <vector>

using namespace Acore::ChatCommands;

namespace
{
    bool g_enabled = true;

    // Reserved custom-NPC entry band (design A3). Existing module creatures live at
    // 600400+; nothing else uses 610000-619999.
    constexpr uint32 ENTRY_MIN = 610000;
    constexpr uint32 ENTRY_MAX = 619999;

    // 11 armor slots in the EXACT order the mirror packet expects them (head..tabard).
    constexpr int ARMOR_SLOTS  = 11;
    // 3 weapon virtual-item slots: mainhand, offhand, ranged.
    constexpr int WEAPON_SLOTS = 3;

    // ── stored appearance for one custom NPC ──────────────────────────────────────
    struct CustomNpc
    {
        uint32 entry       = 0;
        std::string name;
        uint8  race        = RACE_HUMAN;
        uint8  gender      = GENDER_MALE;
        uint8  skin        = 0;
        uint8  face        = 0;
        uint8  hairStyle   = 0;
        uint8  hairColor   = 0;
        uint8  facialHair  = 0;
        uint32 baseDisplay = 0;   // CreatureDisplayInfo id used for the placeholder model
        float  scale       = 1.0f;

        // Phase 4 behavior / stats — every field maps 1:1 to a creature_template
        // column and is applied in RegisterTemplate. flagsExtra holds ONLY the
        // GM-chosen bits; CREATURE_FLAG_EXTRA_MODULE is OR-ed in at apply time so it
        // is never lost and never double-counted. aiName is whitelisted to {"","SmartAI"}.
        uint16 minlevel     = 1;
        uint16 maxlevel     = 1;
        uint16 faction      = 35;
        uint8  unitClass    = CLASS_WARRIOR;            // 1
        uint8  type         = CREATURE_TYPE_HUMANOID;   // 7
        uint8  rank         = 0;
        float  healthMod    = 1.0f;
        float  manaMod      = 1.0f;
        uint32 npcflag      = 0;
        uint32 gossipMenu   = 0;
        uint8  movementType = 0;
        uint32 flagsExtra   = 0;                        // GM-chosen bits only
        std::string aiName;                             // "" or "SmartAI"

        // Phase 2 equipment.
        // armor[i] = CreatureDisplayInfo / item DisplayInfoID for slot i (head..tabard),
        // written straight into the mirror packet. 0 = bare slot.
        uint32 armor[ARMOR_SLOTS]   = { 0 };
        // weapon[i] = ITEM ENTRY for virtual item slot i (MH/OH/ranged), pushed into
        // UNIT_VIRTUAL_ITEM_SLOT_ID; the client resolves entry -> display. 0 = empty.
        uint32 weapon[WEAPON_SLOTS] = { 0 };
    };

    // Slot-name -> index tables for the GM command, in mirror-packet order.
    struct SlotName { char const* name; int index; };

    SlotName const kArmorNames[ARMOR_SLOTS] =
    {
        { "head", 0 }, { "shoulders", 1 }, { "body", 2 }, { "chest", 3 },
        { "waist", 4 }, { "legs", 5 }, { "feet", 6 }, { "wrists", 7 },
        { "hands", 8 }, { "back", 9 }, { "tabard", 10 },
    };

    SlotName const kWeaponNames[WEAPON_SLOTS] =
    {
        { "mainhand", 0 }, { "offhand", 1 }, { "ranged", 2 },
    };

    // Matching DB column names, same order as armor[]/weapon[].
    char const* const kArmorCols[ARMOR_SLOTS] =
    {
        "eq_head", "eq_shoulders", "eq_body", "eq_chest", "eq_waist", "eq_legs",
        "eq_feet", "eq_wrists", "eq_hands", "eq_back", "eq_tabard",
    };
    char const* const kWeaponCols[WEAPON_SLOTS] = { "wp_mainhand", "wp_offhand", "wp_ranged" };

    // entry -> stored appearance. The authoritative Phase-1 cache; the mirror packet
    // builder reads straight from here.
    std::unordered_map<uint32, CustomNpc> g_npcs;

    // ── live appearance preview (opcode 2730) ─────────────────────────────────────
    // A shared reserved entry, summoned per-player as a transient TempSummon. Its mirror
    // packet is built from the REQUESTING player's in-progress override (below), NEVER a
    // DB row or g_npcs — so cycling skin/face/hair updates the in-world model instantly
    // with no SAVE and no cache mutation. Cleared on "stop" / despawn / logout.
    constexpr uint32 PREVIEW_ENTRY           = ENTRY_MIN - 1;   // 609999, just below the user band
    constexpr uint32 PREVIEW_LIVE_DESPAWN_MS = 600000;          // 10-min backstop; re-summoned if gone
    std::unordered_map<ObjectGuid, CustomNpc>  g_previewOverride;  // player guid -> in-progress appearance
    std::unordered_map<ObjectGuid, ObjectGuid> g_previewUnit;      // player guid -> summoned preview creature guid

    // ── base player display for (race, gender) ────────────────────────────────────
    // Mirrors Player::InitDisplayIds: pick displayId_m/displayId_f from PlayerInfo.
    // class is irrelevant to the naked base display, so CLASS_WARRIOR is used (every
    // race can be a warrior, so the PlayerInfo always exists).
    uint16 BaseDisplayFor(uint8 race, uint8 gender)
    {
        PlayerInfo const* info = sObjectMgr->GetPlayerInfo(race, CLASS_WARRIOR);
        if (!info)
            return 0;
        uint16 display = (gender == GENDER_FEMALE) ? info->displayId_f : info->displayId_m;
        if (!display || !sCreatureDisplayInfoStore.LookupEntry(display))
            return 0;   // must exist in CreatureDisplayInfo.dbc or the client can crash
        return display;
    }

    // ── runtime-register the creature_template for one stored NPC ─────────────────
    // Builds the in-memory template (base display + mirror-image flag) so the entry
    // is spawnable without a .reload. Safe to call once per entry at load/create.
    bool RegisterTemplate(CustomNpc const& npc)
    {
        uint16 baseDisplay = npc.baseDisplay ? uint16(npc.baseDisplay)
                                             : BaseDisplayFor(npc.race, npc.gender);
        if (!baseDisplay)
        {
            LOG_ERROR("module", "mod-loom: NPC creator entry {} has no valid base display (race {} gender {}); skipped.",
                      npc.entry, npc.race, npc.gender);
            return false;
        }

        CreatureTemplate& t = sObjectMgr->InsertCreatureTemplateRuntime(npc.entry);

        // Mandatory non-zero defaults CheckCreatureTemplate would otherwise warn/fix.
        // Phase 4: stats/behavior come from the cache (GM-chosen via the editor's
        // Stats + Behavior tabs); each falls back to the safe Phase-1 literal when 0.
        t.Name            = npc.name;
        t.SubName.clear();
        t.unit_class      = npc.unitClass ? npc.unitClass : CLASS_WARRIOR;  // else forced to 1 with LOG_ERROR
        t.minlevel        = npc.minlevel ? npc.minlevel : 1;
        t.maxlevel        = npc.maxlevel ? npc.maxlevel : t.minlevel;
        t.faction         = npc.faction ? npc.faction : 35;                 // 35 = friendly to everyone
        t.speed_walk      = 1.0f;
        t.speed_run       = 1.14286f;
        t.BaseAttackTime  = BASE_ATTACK_TIME;
        t.RangeAttackTime = BASE_ATTACK_TIME;
        t.BaseVariance    = 1.0f;
        t.RangeVariance   = 1.0f;
        t.DamageModifier  = 1.0f;            // CheckCreatureTemplate multiplies by rank mod ONCE
        t.ModHealth       = npc.healthMod > 0.0f ? npc.healthMod : 1.0f;
        t.ModMana         = npc.manaMod > 0.0f ? npc.manaMod : 1.0f;
        t.ModArmor        = 1.0f;
        t.ModExperience   = 1.0f;
        t.RegenHealth     = true;
        t.type            = npc.type;        // CreatureType 0-13 (clamped on save)
        t.rank            = npc.rank;        // 0-4 (clamped on save)
        t.MovementType    = npc.movementType;// 0 IDLE / 1 RANDOM / 2 WAYPOINT (clamped on save)
        t.npcflag         = npc.npcflag;     // gossip/vendor/trainer/... bitmask
        t.GossipMenuId    = npc.gossipMenu;
        // AIName selects the creature AI factory at AIM_Initialize (e.g. "SmartAI");
        // empty = default ScriptedAI/none. Whitelisted to {"","SmartAI"} on save, so
        // this never binds an arbitrary AI. (ScriptID is left untouched — that is the
        // C++ ScriptName binding, orthogonal to AIName.)
        t.AIName          = npc.aiName;

        // Mirror-image: the 3.3.5 client requests CMSG_GET_MIRRORIMAGE_DATA for any
        // unit with this flag, with zero auras. This flag is LOAD-BEARING for the whole
        // feature — it must always be set, never cleared by any new flag path.
        t.unit_flags2    |= UNIT_FLAG2_MIRROR_IMAGE;        // 0x10
        // GM-chosen flags_extra bits OR the module flag (suppresses the gossip/npcflag
        // sanity warnings + marks the entry ours). Assign (not |=) so a re-register
        // never accumulates stale bits, then OR the mandatory module flag back in.
        t.flags_extra     = npc.flagsExtra | CREATURE_FLAG_EXTRA_MODULE;    // 0x01000000

        // Base display: a valid placeholder model (the mirror packet overrides the
        // visible look for addon-capable clients and gives others a sane fallback).
        t.Models.clear();
        t.Models.emplace_back(uint32(baseDisplay), npc.scale > 0.0f ? npc.scale : 1.0f, 1.0f);

        // Validate + cache the client query data. CheckCreatureTemplate is NOT
        // idempotent (DamageModifier *= rankMod), so call it exactly once per build.
        sObjectMgr->CheckCreatureTemplate(&t);
        t.InitializeQueryData();
        return true;
    }

    // ── push the 3 stored weapon item entries onto a live creature ────────────────
    // Mirrors Creature::LoadEquipment's body exactly (SetUInt32Value on the three
    // UNIT_VIRTUAL_ITEM_SLOT_ID fields). Done directly on the spawned unit so we do
    // not need a creature_equip_template row; the client resolves item entry -> model.
    void ApplyWeapons(Creature* creature, CustomNpc const& npc)
    {
        if (!creature)
            return;
        for (int i = 0; i < WEAPON_SLOTS; ++i)
            creature->SetUInt32Value(UNIT_VIRTUAL_ITEM_SLOT_ID + i, npc.weapon[i]);
    }

    // ── force clients already rendering this unit to re-pull mirror data ───────────
    // The 3.3.5 client only sends CMSG_GET_MIRRORIMAGE_DATA when it (re)CREATES a unit
    // that carries UNIT_FLAG2_MIRROR_IMAGE — a plain values update does NOT re-trigger
    // it. So to make a gear change re-render on clients already viewing the NPC we:
    //   1) re-push weapon virtual items + re-assert the mirror flag on the unit, then
    //   2) resend a full CREATE update block to every in-range player on the map, which
    //      makes their client tear down + recreate the unit -> fresh mirror request ->
    //      the SendMirrorData builder ships the new armor display ids.
    // (Design risk C2: "near-player resend to refresh clients already rendering it".)
    void RefreshAppearance(Creature* creature, CustomNpc const& npc)
    {
        if (!creature || !creature->IsInWorld())
            return;

        ApplyWeapons(creature, npc);
        creature->SetUnitFlag2(UNIT_FLAG2_MIRROR_IMAGE);   // keep the request trigger set

        // Phase 4 cheap live-apply: npcflag + faction are safe to push to spawns that
        // are already in world (gossip/vendor/flightmaster toggles light up and the
        // faction updates without a respawn). Stat mods (level/health/mana) are NOT
        // safe to live-apply — they only take effect on (re)created spawns, so the
        // editor advises "respawn to apply stats" for those.
        creature->ReplaceAllNpcFlags(NPCFlags(npc.npcflag));
        creature->SetFaction(npc.faction ? npc.faction : 35);

        Map* map = creature->GetMap();
        if (!map)
            return;

        for (Map::PlayerList::const_iterator itr = map->GetPlayers().begin(); itr != map->GetPlayers().end(); ++itr)
        {
            Player* viewer = itr->GetSource();
            if (!viewer || !viewer->IsInWorld())
                continue;
            // Only players who can actually have it on screen (visibility range).
            if (!creature->IsWithinDistInMap(viewer, viewer->GetSightRange(creature)))
                continue;
            creature->DestroyForPlayer(viewer);   // tear down the clientside unit
            creature->SendUpdateToPlayer(viewer);  // recreate -> client re-requests mirror data
        }
    }

    // ── refresh every live spawn of an entry on the GM's current map ──────────────
    // Convenience for the GM command: after persisting new gear, re-apply weapons +
    // re-trigger the mirror request on whatever copies of this entry are visible here.
    // (Cross-map spawns refresh on their next client (re)create / server restart.)
    uint32 RefreshLiveSpawns(Player* gm, uint32 entry, CustomNpc const& npc)
    {
        if (!gm || !gm->IsInWorld())
            return 0;
        Map* map = gm->GetMap();
        if (!map)
            return 0;

        uint32 refreshed = 0;
        for (auto const& kv : map->GetCreatureBySpawnIdStore())
        {
            Creature* c = kv.second;
            if (c && c->GetEntry() == entry)
            {
                RefreshAppearance(c, npc);
                ++refreshed;
            }
        }
        return refreshed;
    }

    // ── load all rows into the cache + register every template ────────────────────
    void LoadAll()
    {
        g_npcs.clear();

        // Self-heal the store before reading it. loom_custom_npc is GM-populated (no seeded
        // data), so a fresh empty table is fully functional. Without this, a world DB that
        // never received mod_loom_npc_creator_world.sql (e.g. a PTR whose SQL updater is off,
        // or a brand-new base file the updater didn't auto-apply) makes the SELECT below ABORT
        // the entire worldserver at startup ([1146] Table '<db>.loom_custom_npc' doesn't exist).
        // Full current schema (Phase 1 + Phase 2 equipment + Phase 4 behaviour/stats) so the
        // SELECT's columns all resolve on a freshly-created table. CREATE TABLE IF NOT EXISTS is
        // a no-op when the table already exists (it does NOT add the Phase 2/4 columns to an
        // older table — those still come from the SQL's guarded ALTERs).
        WorldDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `loom_custom_npc` ("
            "`entry` INT UNSIGNED NOT NULL,"
            "`name` VARCHAR(100) NOT NULL DEFAULT '',"
            "`race` TINYINT UNSIGNED NOT NULL DEFAULT 1,"
            "`gender` TINYINT UNSIGNED NOT NULL DEFAULT 0,"
            "`skin` TINYINT UNSIGNED NOT NULL DEFAULT 0,"
            "`face` TINYINT UNSIGNED NOT NULL DEFAULT 0,"
            "`hairStyle` TINYINT UNSIGNED NOT NULL DEFAULT 0,"
            "`hairColor` TINYINT UNSIGNED NOT NULL DEFAULT 0,"
            "`facialHair` TINYINT UNSIGNED NOT NULL DEFAULT 0,"
            "`base_display` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`scale` FLOAT NOT NULL DEFAULT 1,"
            "`eq_head` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`eq_shoulders` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`eq_body` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`eq_chest` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`eq_waist` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`eq_legs` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`eq_feet` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`eq_wrists` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`eq_hands` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`eq_back` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`eq_tabard` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`wp_mainhand` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`wp_offhand` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`wp_ranged` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`minlevel` SMALLINT UNSIGNED NOT NULL DEFAULT 1,"
            "`maxlevel` SMALLINT UNSIGNED NOT NULL DEFAULT 1,"
            "`faction` SMALLINT UNSIGNED NOT NULL DEFAULT 35,"
            "`unit_class` TINYINT UNSIGNED NOT NULL DEFAULT 1,"
            "`npc_type` TINYINT UNSIGNED NOT NULL DEFAULT 7,"
            "`rank` TINYINT UNSIGNED NOT NULL DEFAULT 0,"
            "`health_mod` FLOAT NOT NULL DEFAULT 1,"
            "`mana_mod` FLOAT NOT NULL DEFAULT 1,"
            "`npcflag` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`ai_name` VARCHAR(64) NOT NULL DEFAULT '',"
            "`gossip_menu_id` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`movement_type` TINYINT UNSIGNED NOT NULL DEFAULT 0,"
            "`flags_extra` INT UNSIGNED NOT NULL DEFAULT 0,"
            "PRIMARY KEY (`entry`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        QueryResult r = WorldDatabase.Query(
            "SELECT entry, name, race, gender, skin, face, hairStyle, hairColor, facialHair, base_display, scale, "
            // 11..21 armor display ids (head..tabard), 22..24 weapon item entries.
            "eq_head, eq_shoulders, eq_body, eq_chest, eq_waist, eq_legs, eq_feet, eq_wrists, eq_hands, eq_back, eq_tabard, "
            "wp_mainhand, wp_offhand, wp_ranged, "
            // 25..38 Phase 4 behavior/stats (same order read into the cache below).
            "minlevel, maxlevel, faction, unit_class, npc_type, `rank`, health_mod, mana_mod, "
            "npcflag, gossip_menu_id, movement_type, flags_extra, ai_name "
            "FROM loom_custom_npc");
        uint32 count = 0;
        if (r)
        {
            do
            {
                Field* f = r->Fetch();
                CustomNpc npc;
                npc.entry       = f[0].Get<uint32>();
                npc.name        = f[1].Get<std::string>();
                npc.race        = f[2].Get<uint8>();
                npc.gender      = f[3].Get<uint8>();
                npc.skin        = f[4].Get<uint8>();
                npc.face        = f[5].Get<uint8>();
                npc.hairStyle   = f[6].Get<uint8>();
                npc.hairColor   = f[7].Get<uint8>();
                npc.facialHair  = f[8].Get<uint8>();
                npc.baseDisplay = f[9].Get<uint32>();
                npc.scale       = f[10].Get<float>();
                if (npc.scale <= 0.0f)
                    npc.scale = 1.0f;

                for (int i = 0; i < ARMOR_SLOTS; ++i)
                    npc.armor[i] = f[11 + i].Get<uint32>();
                for (int i = 0; i < WEAPON_SLOTS; ++i)
                    npc.weapon[i] = f[11 + ARMOR_SLOTS + i].Get<uint32>();

                // Phase 4 behavior/stats — base index after armor+weapons = 25.
                int const b = 11 + ARMOR_SLOTS + WEAPON_SLOTS;
                npc.minlevel     = f[b + 0].Get<uint16>();
                npc.maxlevel     = f[b + 1].Get<uint16>();
                npc.faction      = f[b + 2].Get<uint16>();
                npc.unitClass    = f[b + 3].Get<uint8>();
                npc.type         = f[b + 4].Get<uint8>();
                npc.rank         = f[b + 5].Get<uint8>();
                npc.healthMod    = f[b + 6].Get<float>();
                npc.manaMod      = f[b + 7].Get<float>();
                npc.npcflag      = f[b + 8].Get<uint32>();
                npc.gossipMenu   = f[b + 9].Get<uint32>();
                npc.movementType = f[b + 10].Get<uint8>();
                npc.flagsExtra   = f[b + 11].Get<uint32>();
                npc.aiName       = f[b + 12].Get<std::string>();
                if (npc.healthMod <= 0.0f) npc.healthMod = 1.0f;
                if (npc.manaMod   <= 0.0f) npc.manaMod   = 1.0f;
                if (npc.maxlevel  <  npc.minlevel) npc.maxlevel = npc.minlevel;

                if (RegisterTemplate(npc))
                {
                    g_npcs[npc.entry] = npc;
                    ++count;
                }
            } while (r->NextRow());
        }
        LOG_INFO("module", "mod-loom: NPC creator loaded {} custom NPC(s).", count);
    }

    // ── byte-exact SMSG_MIRRORIMAGE_DATA from a stored NPC ────────────────────────
    // Layout copied verbatim from WorldSession::HandleMirrorImageDataRequest player
    // branch (SpellHandler.cpp): the only difference is the appearance comes from the
    // stored row, not a live caster. 68 bytes total.
    void SendMirrorData(WorldSession* session, ObjectGuid guid, Creature* creature, CustomNpc const& npc)
    {
        WorldPacket data(SMSG_MIRRORIMAGE_DATA, 68);
        data << guid;
        data << uint32(creature->GetDisplayId());
        data << uint8(npc.race);
        data << uint8(npc.gender);
        data << uint8(CLASS_WARRIOR);     // unit class (cosmetic for the mirror render)
        data << uint8(npc.skin);
        data << uint8(npc.face);
        data << uint8(npc.hairStyle);
        data << uint8(npc.hairColor);
        data << uint8(npc.facialHair);
        data << uint32(0);                // guildId (unk) — NPCs carry none

        // 11 armor display ids (head, shoulders, body, chest, waist, legs, feet,
        // wrists, hands, back, tabard) — Phase 2 carries the STORED display ids in
        // this exact slot order (matches SpellHandler's itemSlots[] player branch).
        for (int i = 0; i < ARMOR_SLOTS; ++i)
            data << uint32(npc.armor[i]);

        session->SendPacket(&data);
    }

    // ── allocate the next free entry in 610000-619999 atomically ──────────────────
    // Returns 0 if the band is exhausted. The allocation is a single atomic
    // INSERT...SELECT (MAX(entry)+1 derived inside the same statement, gated to the
    // band), so two concurrent GMs cannot grab the same entry — the second insert
    // simply derives the next value. The name is patched in a follow-up UPDATE once
    // the entry is known; the placeholder is unique so it never collides.
    uint32 CreateNpcRow(uint8 race, uint8 gender, uint16 baseDisplay)
    {
        WorldDatabase.DirectExecute(
            "INSERT INTO loom_custom_npc "
            "(entry, name, race, gender, skin, face, hairStyle, hairColor, facialHair, base_display, scale) "
            "SELECT COALESCE(MAX(entry), {}) + 1, '', {}, {}, 0, 0, 0, 0, 0, {}, 1 "
            "FROM loom_custom_npc WHERE entry BETWEEN {} AND {}",
            ENTRY_MIN - 1, uint32(race), uint32(gender), uint32(baseDisplay),
            ENTRY_MIN, ENTRY_MAX);

        // Read back the entry we just allocated (the current MAX in the band).
        uint32 entry = 0;
        if (QueryResult r = WorldDatabase.Query(
                "SELECT MAX(entry) FROM loom_custom_npc WHERE entry BETWEEN {} AND {}",
                ENTRY_MIN, ENTRY_MAX))
        {
            Field* f = r->Fetch();
            if (!f[0].IsNull())
                entry = f[0].Get<uint32>();
        }

        if (!entry || entry > ENTRY_MAX)
        {
            // Band exhausted: COALESCE(MAX)+1 produced an out-of-band entry. Drop it.
            if (entry > ENTRY_MAX)
                WorldDatabase.DirectExecute("DELETE FROM loom_custom_npc WHERE entry = {}", entry);
            return 0;
        }

        std::string name = "Custom NPC " + std::to_string(entry);
        WorldDatabase.EscapeString(name);
        WorldDatabase.DirectExecute("UPDATE loom_custom_npc SET name = '{}' WHERE entry = {}", name, entry);
        return entry;
    }

    // ── spawn an already-registered entry at a player's position ──────────────────
    // Mirrors cs_npc HandleNpcAddCommand (non-transport path): create → SaveToDB →
    // capture spawnId → reload via LoadCreatureFromDB → AddCreatureToGrid.
    ObjectGuid::LowType SpawnAtPlayer(Player* chr, uint32 entry)
    {
        if (!chr || !sObjectMgr->GetCreatureTemplate(entry))
            return 0;

        Map* map = chr->GetMap();
        float x = chr->GetPositionX();
        float y = chr->GetPositionY();
        float z = chr->GetPositionZ();
        float o = chr->GetOrientation();
        uint32 phase = chr->GetPhaseMaskForSpawn();

        Creature* creature = new Creature();
        if (!creature->Create(map->GenerateLowGuid<HighGuid::Unit>(), map, phase, entry, 0, x, y, z, o))
        {
            delete creature;
            return 0;
        }

        creature->SaveToDB(map->GetId(), (1 << map->GetSpawnMode()), phase);
        ObjectGuid::LowType spawnId = creature->GetSpawnId();

        // Throw away the in-memory object and reload fresh from the saved row so
        // _LoadGoods/_LoadQuests/etc. run cleanly.
        creature->CleanupsBeforeDelete();
        delete creature;
        creature = new Creature();
        if (!creature->LoadCreatureFromDB(spawnId, map, true, true))
        {
            delete creature;
            return 0;
        }

        sObjectMgr->AddCreatureToGrid(spawnId, sObjectMgr->GetCreatureData(spawnId));

        // Phase 2: weapons (UNIT_VIRTUAL_ITEM_SLOT_ID) are applied centrally in
        // LoomNpcCreatorAllCreatureScript::OnCreatureAddWorld, which already fired
        // during LoadCreatureFromDB->AddToWorld above. No per-spawn apply needed.
        return spawnId;
    }

    // ── `.npccreate <race> <gender>` (SEC_GAMEMASTER) ─────────────────────────────
    bool HandleNpcCreate(ChatHandler* handler, char const* args)
    {
        Player* chr = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!chr)
            return false;
        if (!g_enabled)
        {
            handler->PSendSysMessage("|cffff4444[NPC Creator]|r The NPC creator is disabled on this realm.");
            return true;
        }
        if (!args || !*args)
        {
            handler->PSendSysMessage("Usage: .npccreate <race 1-11> <gender 0=male 1=female>");
            return true;
        }

        char* end = nullptr;
        uint32 race   = uint32(strtoul(args, &end, 10));
        uint32 gender = (end && *end) ? uint32(strtoul(end, nullptr, 10)) : GENDER_MALE;

        if (race < 1 || race > RACE_DRAENEI)
        {
            handler->PSendSysMessage("|cffff4444[NPC Creator]|r Invalid race {} (expected 1-{}).", race, uint32(RACE_DRAENEI));
            return true;
        }
        if (gender > GENDER_FEMALE)
        {
            handler->PSendSysMessage("|cffff4444[NPC Creator]|r Invalid gender {} (0=male, 1=female).", gender);
            return true;
        }

        // PlayerInfo lookup also rejects unplayable races (e.g. 9 goblin) — no row.
        uint16 baseDisplay = BaseDisplayFor(uint8(race), uint8(gender));
        if (!baseDisplay)
        {
            handler->PSendSysMessage("|cffff4444[NPC Creator]|r No base display for race {} gender {} (unplayable race or no PlayerInfo).", race, gender);
            return true;
        }

        uint32 entry = CreateNpcRow(uint8(race), uint8(gender), baseDisplay);
        if (!entry)
        {
            handler->PSendSysMessage("|cffff4444[NPC Creator]|r Entry band {}-{} is exhausted.", ENTRY_MIN, ENTRY_MAX);
            return true;
        }

        CustomNpc npc;
        npc.entry       = entry;
        npc.name        = "Custom NPC " + std::to_string(entry);
        npc.race        = uint8(race);
        npc.gender      = uint8(gender);
        npc.baseDisplay = baseDisplay;
        npc.scale       = 1.0f;

        if (!RegisterTemplate(npc))
        {
            handler->PSendSysMessage("|cffff4444[NPC Creator]|r Failed to register template for entry {}.", entry);
            return true;
        }
        g_npcs[entry] = npc;

        ObjectGuid::LowType spawnId = SpawnAtPlayer(chr, entry);
        if (!spawnId)
        {
            handler->PSendSysMessage("|cffff9933[NPC Creator]|r Created entry {} but failed to spawn it here.", entry);
            return true;
        }

        handler->PSendSysMessage("|cff33ff99[NPC Creator]|r Created custom NPC entry {} (spawnId {}) — race {} gender {}.",
                                 entry, uint32(spawnId), race, gender);
        return true;
    }

    // ── slot-name lookups (case-insensitive) for the gear command ─────────────────
    // Returns the armor[]/weapon[] index for a slot name, or -1 if unknown.
    int ArmorSlotIndex(std::string const& s)
    {
        for (int i = 0; i < ARMOR_SLOTS; ++i)
            if (s == kArmorNames[i].name)
                return kArmorNames[i].index;
        return -1;
    }
    int WeaponSlotIndex(std::string const& s)
    {
        for (int i = 0; i < WEAPON_SLOTS; ++i)
            if (s == kWeaponNames[i].name)
                return kWeaponNames[i].index;
        return -1;
    }

    void PrintGearUsage(ChatHandler* handler)
    {
        handler->PSendSysMessage("Usage: .npcequip <entry> <slot> <displayId|itemEntry>");
        handler->PSendSysMessage("  armor slots (value = item DISPLAY id): head shoulders body chest waist legs feet wrists hands back tabard");
        handler->PSendSysMessage("  weapon slots (value = ITEM entry): mainhand offhand ranged");
        handler->PSendSysMessage("  use 0 to clear a slot. e.g. .npcequip 610001 chest 48589  /  .npcequip 610001 mainhand 49623");
    }

    // ── `.npcequip <entry> <slot> <displayIdOrItemEntry>` (alias `.npcgear`) ───────
    // Armor slots store an item DISPLAY id (written into the mirror packet); weapon
    // slots store an ITEM ENTRY (pushed to UNIT_VIRTUAL_ITEM_SLOT_ID). Persists to
    // loom_custom_npc, updates the in-memory cache, and forces a live appearance
    // refresh on any spawn of this entry on the GM's current map.
    bool HandleNpcEquip(ChatHandler* handler, char const* args)
    {
        Player* chr = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!chr)
            return false;
        if (!g_enabled)
        {
            handler->PSendSysMessage("|cffff4444[NPC Creator]|r The NPC creator is disabled on this realm.");
            return true;
        }
        if (!args || !*args)
        {
            PrintGearUsage(handler);
            return true;
        }

        // Parse: <entry> <slotName> <value>
        char* p = const_cast<char*>(args);
        char* end = nullptr;
        uint32 entry = uint32(strtoul(p, &end, 10));
        if (end == p)
        {
            PrintGearUsage(handler);
            return true;
        }
        p = end;
        while (*p == ' ' || *p == '\t')
            ++p;

        // slot name token
        std::string slot;
        while (*p && *p != ' ' && *p != '\t')
            slot += char(std::tolower((unsigned char)*p++));
        while (*p == ' ' || *p == '\t')
            ++p;

        if (slot.empty() || !*p)
        {
            PrintGearUsage(handler);
            return true;
        }

        char* vend = nullptr;
        uint32 value = uint32(strtoul(p, &vend, 10));
        if (vend == p)
        {
            PrintGearUsage(handler);
            return true;
        }

        auto it = g_npcs.find(entry);
        if (it == g_npcs.end())
        {
            handler->PSendSysMessage("|cffff4444[NPC Creator]|r Entry {} is not a custom NPC (use .npccreate first).", entry);
            return true;
        }
        CustomNpc& npc = it->second;

        int ai = ArmorSlotIndex(slot);
        int wi = (ai < 0) ? WeaponSlotIndex(slot) : -1;
        if (ai < 0 && wi < 0)
        {
            handler->PSendSysMessage("|cffff4444[NPC Creator]|r Unknown slot '{}'.", slot);
            PrintGearUsage(handler);
            return true;
        }

        char const* col = nullptr;
        if (ai >= 0)
        {
            npc.armor[ai] = value;
            col = kArmorCols[ai];
        }
        else
        {
            npc.weapon[wi] = value;
            col = kWeaponCols[wi];
        }

        // Persist (column name is from our own fixed table, never user input).
        WorldDatabase.DirectExecute("UPDATE loom_custom_npc SET `{}` = {} WHERE entry = {}", col, value, entry);

        // Force any spawn of this entry on the GM's map to re-pull its appearance.
        uint32 refreshed = RefreshLiveSpawns(chr, entry, npc);

        if (ai >= 0)
            handler->PSendSysMessage("|cff33ff99[NPC Creator]|r Entry {} armor slot '{}' display id -> {} ({} live spawn(s) refreshed).",
                                     entry, slot, value, refreshed);
        else
            handler->PSendSysMessage("|cff33ff99[NPC Creator]|r Entry {} weapon slot '{}' item entry -> {} ({} live spawn(s) refreshed).",
                                     entry, slot, value, refreshed);
        return true;
    }

    // ══════════════════════════════════════════════════════════════════════════
    // Phase 3 — in-game NPC Creator UI (CoffingQuest_NPCCreator addon).
    //
    // GM-gated AAM0x9 opcode handlers + two new persistence helpers. Every handler
    // reuses the Phase 1/2 primitives above (RegisterTemplate / SpawnAtPlayer /
    // RefreshLiveSpawns / BaseDisplayFor / CreateNpcRow). The wire formats mirror the
    // CS/SS enums in LoomComm.h and the !LoomShim/net.lua tables (2720-2726).
    // ══════════════════════════════════════════════════════════════════════════

    // Persist one full appearance+equipment row in a single UPDATE. Uses
    // DirectExecute (commit-before-read) so any follow-up SELECT/refresh sees it.
    // Column names are from our own fixed tables, never user input; only `name`
    // is free text and is escaped.
    void SaveNpcRow(CustomNpc const& npc)
    {
        std::string name = npc.name;
        WorldDatabase.EscapeString(name);
        std::string aiName = npc.aiName;
        WorldDatabase.EscapeString(aiName);   // only other free-text field
        WorldDatabase.DirectExecute(
            "UPDATE loom_custom_npc SET "
            "name='{}', race={}, gender={}, skin={}, face={}, hairStyle={}, hairColor={}, facialHair={}, "
            "base_display={}, scale={}, "
            "eq_head={}, eq_shoulders={}, eq_body={}, eq_chest={}, eq_waist={}, eq_legs={}, "
            "eq_feet={}, eq_wrists={}, eq_hands={}, eq_back={}, eq_tabard={}, "
            "wp_mainhand={}, wp_offhand={}, wp_ranged={}, "
            // Phase 4 behavior/stats (`rank` is a MySQL keyword → backticked).
            "minlevel={}, maxlevel={}, faction={}, unit_class={}, npc_type={}, `rank`={}, "
            "health_mod={}, mana_mod={}, npcflag={}, gossip_menu_id={}, movement_type={}, "
            "flags_extra={}, ai_name='{}' "
            "WHERE entry={}",
            name, uint32(npc.race), uint32(npc.gender), uint32(npc.skin), uint32(npc.face),
            uint32(npc.hairStyle), uint32(npc.hairColor), uint32(npc.facialHair),
            npc.baseDisplay, npc.scale,
            npc.armor[0], npc.armor[1], npc.armor[2], npc.armor[3], npc.armor[4], npc.armor[5],
            npc.armor[6], npc.armor[7], npc.armor[8], npc.armor[9], npc.armor[10],
            npc.weapon[0], npc.weapon[1], npc.weapon[2],
            uint32(npc.minlevel), uint32(npc.maxlevel), uint32(npc.faction), uint32(npc.unitClass),
            uint32(npc.type), uint32(npc.rank), npc.healthMod, npc.manaMod,
            npc.npcflag, npc.gossipMenu, uint32(npc.movementType), npc.flagsExtra, aiName,
            npc.entry);
    }

    // Delete a custom NPC: despawn every live spawn on the GM's map, drop the
    // creature spawn rows (DB), drop the loom_custom_npc row, and erase the cache.
    // The runtime creature_template can't be removed mid-run; that's fine — an
    // orphaned template with no spawns and no DB row is inert and is not
    // re-registered on LoadAll/restart.
    bool DeleteNpc(Player* gm, uint32 entry)
    {
        if (!g_npcs.count(entry))
            return false;

        // Despawn + delete spawns on the GM's current map using the canonical cs_npc
        // pattern (DeleteFromDB wipes the `creature` row by m_spawnId; then queue the
        // live object for removal). Collect the pointers first so we don't mutate the
        // spawn store while iterating it.
        if (gm && gm->IsInWorld())
        {
            if (Map* map = gm->GetMap())
            {
                std::vector<Creature*> doomed;
                for (auto const& kv : map->GetCreatureBySpawnIdStore())
                {
                    Creature* c = kv.second;
                    if (c && c->GetEntry() == entry && c->GetSpawnId())
                        doomed.push_back(c);
                }
                for (Creature* c : doomed)
                {
                    c->DeleteFromDB();          // wipes the `creature` row + respawn/data
                    c->AddObjectToRemoveList(); // remove the live object next world tick
                }
            }
        }

        // Spawns on OTHER maps still have `creature` rows (and the cs_npc pattern only
        // touches the GM's map). Sweep them by entry so a restart doesn't resurrect a
        // creature against a now-deleted loom_custom_npc row. id1 is the entry column.
        WorldDatabase.DirectExecute("DELETE FROM creature WHERE id = {}", entry);
        WorldDatabase.DirectExecute("DELETE FROM loom_custom_npc WHERE entry = {}", entry);

        g_npcs.erase(entry);
        return true;
    }

    // Common GM gate for the addon opcode handlers. Replies "0,denied" on a CS
    // opcode whose SS result echoes the same number is the caller's job; this just
    // returns whether the player may proceed.
    bool UiAllowed(Player* player)
    {
        // 2026-06-24: opened to ALL players (user request) — the full creature editor
        // is intentionally available to non-GMs. g_enabled still gates the whole feature.
        return g_enabled && player && player->GetSession();
    }

    // ── 2720 LIST ─────────────────────────────────────────────────────────────
    // Body: "" → reply rows "<entry>,<race>,<gender>,<base>,<scale>\t<name>\n...".
    // Name is the only free-text field; \t/\n are safe because names are sanitized
    // (player-race appearance NPCs, GM-authored). Reads straight from g_npcs.
    void OnNpcList(Player* player, std::string const& /*body*/)
    {
        if (!UiAllowed(player))
            return;
        std::string out;
        for (auto const& kv : g_npcs)
        {
            CustomNpc const& n = kv.second;
            out += std::to_string(n.entry);   out += ',';
            out += std::to_string(n.race);    out += ',';
            out += std::to_string(n.gender);  out += ',';
            out += std::to_string(n.baseDisplay); out += ',';
            out += std::to_string(int(n.scale * 100.0f + 0.5f)); // scale ×100 integer
            out += '\t';
            out += n.name;
            out += '\n';
        }
        Loom::Send(player, Loom::SS::SEND_NPC_LIST, out);
    }

    // ── 2721 GET ──────────────────────────────────────────────────────────────
    // Body: "<entry>" → reply
    //   "<scalars>|<equip>|<behav>|<name>"  where
    //   scalars = "<entry>,<race>,<gender>,<skin>,<face>,<hairStyle>,<hairColor>,<facialHair>,<base>,<scale>"
    //   equip   = "<eq_head>,...,<eq_tabard>,<wp_mh>,<wp_oh>,<wp_ranged>"
    //   behav   = "minlevel,maxlevel,faction,unitClass,type,rank,healthMod*100,manaMod*100,"
    //             "npcflag,gossipMenu,movementType,flagsExtra,aiName"  (13 fields)
    // (scale + health/mana mod sent ×100 integer; name LAST after the final '|' so its
    //  embedded commas/pipes are harmless. aiName is "" or "SmartAI" — never a comma.)
    void OnNpcGet(Player* player, std::string const& body)
    {
        if (!UiAllowed(player))
            return;
        uint32 entry = uint32(strtoul(body.c_str(), nullptr, 10));
        auto it = g_npcs.find(entry);
        if (it == g_npcs.end())
            return;
        CustomNpc const& n = it->second;

        std::string out;
        out += std::to_string(n.entry);      out += ',';
        out += std::to_string(n.race);       out += ',';
        out += std::to_string(n.gender);     out += ',';
        out += std::to_string(n.skin);       out += ',';
        out += std::to_string(n.face);       out += ',';
        out += std::to_string(n.hairStyle);  out += ',';
        out += std::to_string(n.hairColor);  out += ',';
        out += std::to_string(n.facialHair); out += ',';
        out += std::to_string(n.baseDisplay); out += ',';
        out += std::to_string(int(n.scale * 100.0f + 0.5f));
        out += '|';
        for (int i = 0; i < ARMOR_SLOTS; ++i) { out += std::to_string(n.armor[i]); out += ','; }
        out += std::to_string(n.weapon[0]); out += ',';
        out += std::to_string(n.weapon[1]); out += ',';
        out += std::to_string(n.weapon[2]);
        out += '|';
        // behav section — 13 comma fields, fixed order (see comment above).
        out += std::to_string(n.minlevel);     out += ',';
        out += std::to_string(n.maxlevel);     out += ',';
        out += std::to_string(n.faction);      out += ',';
        out += std::to_string(n.unitClass);    out += ',';
        out += std::to_string(n.type);         out += ',';
        out += std::to_string(n.rank);         out += ',';
        out += std::to_string(int(n.healthMod * 100.0f + 0.5f)); out += ',';
        out += std::to_string(int(n.manaMod   * 100.0f + 0.5f)); out += ',';
        out += std::to_string(n.npcflag);      out += ',';
        out += std::to_string(n.gossipMenu);   out += ',';
        out += std::to_string(n.movementType); out += ',';
        out += std::to_string(n.flagsExtra);   out += ',';
        out += n.aiName;
        out += '|';
        out += n.name;
        Loom::Send(player, Loom::SS::SEND_NPC_DATA, out);
    }

    // ── 2722 SAVE (create-or-update) ──────────────────────────────────────────
    // Body: "<scalars>|<equip>|<behav>|<name>"  (Phase 4 4-section wire) where
    //   scalars = "<entry>,<race>,<gender>,<skin>,<face>,<hairStyle>,<hairColor>,<facialHair>,<scale>" (9)
    //   equip   = "<eq_head>,...,<eq_tabard>,<wp_mh>,<wp_oh>,<wp_ranged>" (14)
    //   behav   = "minlevel,maxlevel,faction,unitClass,type,rank,healthMod*100,manaMod*100,"
    //             "npcflag,gossipMenu,movementType,flagsExtra,aiName" (13)
    // BACKWARD COMPAT: an old 3-section client ("scalars|equip|name", no behav) still
    // saves cleanly — when the 3rd '|' is absent, section 3 is the name and all behav
    // fields stay at struct defaults.
    // entry==0 → create-new (CreateNpcRow allocates the entry). base_display is
    // ALWAYS server-derived from (race,gender) — never trusted from the client.
    // Reply: SEND_NPC_SAVE_RESULT "1,<entry>" (echoes the allocated id) | "0,<reason>".
    void OnNpcSave(Player* player, std::string const& body)
    {
        if (!UiAllowed(player))
        {
            if (player) Loom::Send(player, Loom::SS::SEND_NPC_SAVE_RESULT, "0,denied");
            return;
        }

        // Split into the '|'-delimited sections. New 4-section wire is
        // scalars | equip | behav | name; an old 3-section client omits behav and the
        // 3rd section is the name (backward-compat path). The name is always the
        // trailing remainder so its embedded commas/pipes are safe.
        std::string::size_type p1 = body.find('|');
        std::string::size_type p2 = (p1 == std::string::npos) ? std::string::npos : body.find('|', p1 + 1);
        if (p1 == std::string::npos || p2 == std::string::npos)
        {
            Loom::Send(player, Loom::SS::SEND_NPC_SAVE_RESULT, "0,malformed");
            return;
        }
        std::string::size_type p3 = body.find('|', p2 + 1);
        std::string scalars = body.substr(0, p1);
        std::string equip   = body.substr(p1 + 1, p2 - p1 - 1);
        std::string behav;   // empty on the old 3-section path
        std::string name;
        if (p3 == std::string::npos)
        {
            // Old client: scalars|equip|name. Leave behav fields at struct defaults.
            name = body.substr(p2 + 1);
        }
        else
        {
            behav = body.substr(p2 + 1, p3 - p2 - 1);
            name  = body.substr(p3 + 1);
        }

        std::vector<std::string> s = Loom::Split(scalars, ',');
        std::vector<std::string> e = Loom::Split(equip, ',');
        if (s.size() < 9 || e.size() < (ARMOR_SLOTS + WEAPON_SLOTS))
        {
            Loom::Send(player, Loom::SS::SEND_NPC_SAVE_RESULT, "0,fields");
            return;
        }

        uint32 entry  = uint32(strtoul(s[0].c_str(), nullptr, 10));
        uint8  race   = uint8(strtoul(s[1].c_str(), nullptr, 10));
        uint8  gender = uint8(strtoul(s[2].c_str(), nullptr, 10));

        if (race < 1 || race > RACE_DRAENEI || gender > GENDER_FEMALE)
        {
            Loom::Send(player, Loom::SS::SEND_NPC_SAVE_RESULT, "0,badrace");
            return;
        }
        uint16 baseDisplay = BaseDisplayFor(race, gender);
        if (!baseDisplay)
        {
            Loom::Send(player, Loom::SS::SEND_NPC_SAVE_RESULT, "0,nodisplay");
            return;
        }

        // Allocate the entry on create; reject an unknown entry on update.
        bool createdRow = false;   // so a later validation reject can undo the allocation
        if (entry == 0)
        {
            entry = CreateNpcRow(race, gender, baseDisplay);
            if (!entry)
            {
                Loom::Send(player, Loom::SS::SEND_NPC_SAVE_RESULT, "0,bandfull");
                return;
            }
            createdRow = true;
        }
        else if (!g_npcs.count(entry))
        {
            Loom::Send(player, Loom::SS::SEND_NPC_SAVE_RESULT, "0,unknown");
            return;
        }

        // Reject helper for validation failures AFTER the allocation above: a create
        // must not leak its freshly-allocated loom_custom_npc row (it is not yet in
        // g_npcs, so LoadAll would resurrect it as a default NPC on restart).
        auto rejectSave = [&](char const* reason)
        {
            if (createdRow)
                WorldDatabase.DirectExecute("DELETE FROM loom_custom_npc WHERE entry = {}", entry);
            Loom::Send(player, Loom::SS::SEND_NPC_SAVE_RESULT, std::string("0,") + reason);
        };

        CustomNpc npc;
        npc.entry       = entry;
        npc.race        = race;
        npc.gender      = gender;
        npc.skin        = uint8(strtoul(s[3].c_str(), nullptr, 10));
        npc.face        = uint8(strtoul(s[4].c_str(), nullptr, 10));
        npc.hairStyle   = uint8(strtoul(s[5].c_str(), nullptr, 10));
        npc.hairColor   = uint8(strtoul(s[6].c_str(), nullptr, 10));
        npc.facialHair  = uint8(strtoul(s[7].c_str(), nullptr, 10));
        npc.baseDisplay = baseDisplay;   // server-derived, authoritative
        npc.scale       = float(strtoul(s[8].c_str(), nullptr, 10)) / 100.0f; // ×100 integer
        if (npc.scale <= 0.0f)
            npc.scale = 1.0f;
        for (int i = 0; i < ARMOR_SLOTS; ++i)
            npc.armor[i] = uint32(strtoul(e[i].c_str(), nullptr, 10));
        for (int i = 0; i < WEAPON_SLOTS; ++i)
            npc.weapon[i] = uint32(strtoul(e[ARMOR_SLOTS + i].c_str(), nullptr, 10));

        // Phase 4 behav section (13 fields). On the old 3-section wire (no behav) we
        // must NOT reset behavior to struct defaults for an entry that already has
        // stored behavior — carry the cached prior values forward instead.
        if (behav.empty())
        {
            auto prev = g_npcs.find(entry);
            if (prev != g_npcs.end())
            {
                CustomNpc const& pn = prev->second;
                npc.minlevel = pn.minlevel; npc.maxlevel = pn.maxlevel; npc.faction = pn.faction;
                npc.unitClass = pn.unitClass; npc.type = pn.type; npc.rank = pn.rank;
                npc.healthMod = pn.healthMod; npc.manaMod = pn.manaMod;
                npc.npcflag = pn.npcflag; npc.gossipMenu = pn.gossipMenu;
                npc.movementType = pn.movementType; npc.flagsExtra = pn.flagsExtra;
                npc.aiName = pn.aiName;
            }
        }
        // Every field is server-clamped before it reaches the template.
        if (!behav.empty())
        {
            std::vector<std::string> b = Loom::Split(behav, ',');
            if (b.size() < 13)
            {
                rejectSave("behavfields");
                return;
            }
            npc.minlevel     = uint16(strtoul(b[0].c_str(), nullptr, 10));
            npc.maxlevel     = uint16(strtoul(b[1].c_str(), nullptr, 10));
            npc.faction      = uint16(strtoul(b[2].c_str(), nullptr, 10));

            // faction must be a real FactionTemplate.dbc row — CheckCreatureTemplate
            // would only LOG_ERROR + force 35; reject loudly so the editor can say so.
            if (!npc.faction || !sFactionTemplateStore.LookupEntry(npc.faction))
            {
                rejectSave("badfaction");
                return;
            }

            uint32 uc        = uint32(strtoul(b[3].c_str(), nullptr, 10));
            npc.unitClass    = (uc == CLASS_WARRIOR || uc == CLASS_PALADIN ||
                                uc == CLASS_ROGUE   || uc == CLASS_MAGE) ? uint8(uc)
                                                                         : uint8(CLASS_WARRIOR);

            uint32 ct        = uint32(strtoul(b[4].c_str(), nullptr, 10));
            npc.type         = uint8(ct > 13 ? 13 : ct);              // CreatureType 0..13

            uint32 rk        = uint32(strtoul(b[5].c_str(), nullptr, 10));
            npc.rank         = uint8(rk > 4 ? 4 : rk);               // 0..4

            npc.healthMod    = float(strtoul(b[6].c_str(), nullptr, 10)) / 100.0f;
            npc.manaMod      = float(strtoul(b[7].c_str(), nullptr, 10)) / 100.0f;
            if (npc.healthMod <= 0.0f) npc.healthMod = 1.0f;
            if (npc.manaMod   <= 0.0f) npc.manaMod   = 1.0f;

            npc.npcflag      = uint32(strtoul(b[8].c_str(), nullptr, 10));
            npc.gossipMenu   = uint32(strtoul(b[9].c_str(), nullptr, 10));

            uint32 mv        = uint32(strtoul(b[10].c_str(), nullptr, 10));
            npc.movementType = uint8(mv > 2 ? 2 : mv);              // 0 idle / 1 random / 2 waypoint

            // flags_extra: server-authoritative whitelist. Only allow the cosmetic /
            // behavior-safe bits a GM may set from the editor; mask out everything else
            // (and crucially CREATURE_FLAG_EXTRA_MODULE 0x01000000, which is OR-ed in at
            // apply — never accepted from the wire so it can't be double-counted/cleared).
            constexpr uint32 ALLOWED_FLAGS_EXTRA =
                CREATURE_FLAG_EXTRA_CIVILIAN | CREATURE_FLAG_EXTRA_NO_XP |
                CREATURE_FLAG_EXTRA_TRIGGER  | CREATURE_FLAG_EXTRA_NO_TAUNT |
                CREATURE_FLAG_EXTRA_GHOST_VISIBILITY | CREATURE_FLAG_EXTRA_CANNOT_ENTER_COMBAT;
            npc.flagsExtra   = uint32(strtoul(b[11].c_str(), nullptr, 10)) & ALLOWED_FLAGS_EXTRA;

            // AIName trust-list: only "" or "SmartAI"; anything else → "" (no AI bind).
            npc.aiName       = (b[12] == "SmartAI") ? "SmartAI" : "";

            if (npc.maxlevel < npc.minlevel)
                npc.maxlevel = npc.minlevel;
        }

        // Preserve the existing name when the client sends an empty one (e.g. an
        // appearance-only save); otherwise take the submitted name.
        if (name.empty())
        {
            auto prev = g_npcs.find(entry);
            npc.name = (prev != g_npcs.end()) ? prev->second.name
                                              : ("Custom NPC " + std::to_string(entry));
        }
        else
        {
            npc.name = name;
        }

        SaveNpcRow(npc);        // DirectExecute one full UPDATE (commit-before-read)
        g_npcs[entry] = npc;    // refresh the cache
        RegisterTemplate(npc);  // refresh name/scale/base_display on the template
        RefreshLiveSpawns(player, entry, npc);   // re-render existing spawns

        Loom::Send(player, Loom::SS::SEND_NPC_SAVE_RESULT, "1," + std::to_string(entry));
    }

    // ── 2723 SPAWN ────────────────────────────────────────────────────────────
    // Body: "<entry>" → spawn at the requesting GM. Reply
    // "1,<entry>,<spawnId>" | "0,<reason>".
    void OnNpcSpawn(Player* player, std::string const& body)
    {
        if (!UiAllowed(player))
        {
            if (player) Loom::Send(player, Loom::SS::SEND_NPC_SPAWN_RESULT, "0,denied");
            return;
        }
        uint32 entry = uint32(strtoul(body.c_str(), nullptr, 10));
        if (!g_npcs.count(entry))
        {
            Loom::Send(player, Loom::SS::SEND_NPC_SPAWN_RESULT, "0,unknown");
            return;
        }
        ObjectGuid::LowType spawnId = SpawnAtPlayer(player, entry);
        if (!spawnId)
        {
            Loom::Send(player, Loom::SS::SEND_NPC_SPAWN_RESULT, "0,spawnfail");
            return;
        }
        Loom::Send(player, Loom::SS::SEND_NPC_SPAWN_RESULT,
                   "1," + std::to_string(entry) + "," + std::to_string(uint32(spawnId)));
    }

    // ── 2724 DELETE ───────────────────────────────────────────────────────────
    // Body: "<entry>" → despawn + drop rows. Reply "1,<entry>" | "0,<reason>".
    void OnNpcDelete(Player* player, std::string const& body)
    {
        if (!UiAllowed(player))
        {
            if (player) Loom::Send(player, Loom::SS::SEND_NPC_DELETE_RESULT, "0,denied");
            return;
        }
        uint32 entry = uint32(strtoul(body.c_str(), nullptr, 10));
        if (!DeleteNpc(player, entry))
        {
            Loom::Send(player, Loom::SS::SEND_NPC_DELETE_RESULT, "0,unknown");
            return;
        }
        Loom::Send(player, Loom::SS::SEND_NPC_DELETE_RESULT, "1," + std::to_string(entry));
    }

    // ── 2725 EQUIP (one slot) ─────────────────────────────────────────────────
    // Body: "<entry>,<slotIndex>,<kind>,<value>" where kind = 'a' (armor 0-10,
    // value = display id) | 'w' (weapon 0-2, value = item entry). Mirrors
    // HandleNpcEquip: persist one column + RefreshLiveSpawns. Reply
    // "1,<entry>,<refreshed>" | "0,<reason>".
    void OnNpcEquip(Player* player, std::string const& body)
    {
        if (!UiAllowed(player))
        {
            if (player) Loom::Send(player, Loom::SS::SEND_NPC_EQUIP_RESULT, "0,denied");
            return;
        }
        std::vector<std::string> p = Loom::Split(body, ',');
        if (p.size() < 4)
        {
            Loom::Send(player, Loom::SS::SEND_NPC_EQUIP_RESULT, "0,fields");
            return;
        }
        uint32 entry = uint32(strtoul(p[0].c_str(), nullptr, 10));
        int    slot  = int(strtoul(p[1].c_str(), nullptr, 10));
        char   kind  = p[2].empty() ? '?' : char(std::tolower((unsigned char)p[2][0]));
        uint32 value = uint32(strtoul(p[3].c_str(), nullptr, 10));

        auto it = g_npcs.find(entry);
        if (it == g_npcs.end())
        {
            Loom::Send(player, Loom::SS::SEND_NPC_EQUIP_RESULT, "0,unknown");
            return;
        }
        CustomNpc& npc = it->second;

        char const* col = nullptr;
        if (kind == 'a' && slot >= 0 && slot < ARMOR_SLOTS)
        {
            npc.armor[slot] = value;
            col = kArmorCols[slot];
        }
        else if (kind == 'w' && slot >= 0 && slot < WEAPON_SLOTS)
        {
            npc.weapon[slot] = value;
            col = kWeaponCols[slot];
        }
        else
        {
            Loom::Send(player, Loom::SS::SEND_NPC_EQUIP_RESULT, "0,badslot");
            return;
        }

        // Column name is from our own fixed table, never user input.
        WorldDatabase.DirectExecute("UPDATE loom_custom_npc SET `{}` = {} WHERE entry = {}", col, value, entry);
        uint32 refreshed = RefreshLiveSpawns(player, entry, npc);

        Loom::Send(player, Loom::SS::SEND_NPC_EQUIP_RESULT,
                   "1," + std::to_string(entry) + "," + std::to_string(refreshed));
    }

    // ── 2726 PREVIEW ──────────────────────────────────────────────────────────
    // Body: "<entry>" → temp-spawn at the GM (exercises the real mirror path) and
    // auto-despawn after a short window. Reply "1,<entry>,<spawnId>" | "0,<reason>".
    constexpr uint32 PREVIEW_DESPAWN_MS = 15000;
    void OnNpcPreview(Player* player, std::string const& body)
    {
        if (!UiAllowed(player))
        {
            if (player) Loom::Send(player, Loom::SS::SEND_NPC_PREVIEW_RESULT, "0,denied");
            return;
        }
        uint32 entry = uint32(strtoul(body.c_str(), nullptr, 10));
        if (!g_npcs.count(entry))
        {
            Loom::Send(player, Loom::SS::SEND_NPC_PREVIEW_RESULT, "0,unknown");
            return;
        }

        // A temporary summon (not SaveToDB'd) so it self-cleans and leaves no DB row.
        // It still carries the mirror flag (creature_template) and applies weapons via
        // OnCreatureAddWorld, so the client renders it through the real mirror path.
        Map* map = player->GetMap();
        TempSummon* summon = map ? player->SummonCreature(entry,
            player->GetPositionX(), player->GetPositionY(), player->GetPositionZ(),
            player->GetOrientation(), TEMPSUMMON_TIMED_DESPAWN, PREVIEW_DESPAWN_MS) : nullptr;
        if (!summon)
        {
            Loom::Send(player, Loom::SS::SEND_NPC_PREVIEW_RESULT, "0,spawnfail");
            return;
        }
        Loom::Send(player, Loom::SS::SEND_NPC_PREVIEW_RESULT,
                   "1," + std::to_string(entry) + "," + std::to_string(uint32(summon->GetGUID().GetCounter())));
    }

    // ── 2730 PREVIEW_LIVE — transient, no-save LIVE appearance preview ─────────
    // Body "<r>,<g>,<skin>,<face>,<hstyle>,<hcolor>,<fhair>,<scale100>|<a0..a10>,<w0..w2>"
    // summons/reuses a per-player preview creature (reserved PREVIEW_ENTRY) and re-renders
    // it from the override built HERE — never persisted, never in g_npcs — so cycling
    // skin/face/hair updates the in-world model instantly with no DB write. Body "stop"
    // despawns it. Reply "1,<guid>" | "0,<reason>".
    Creature* GetPreviewUnit(Player* player)
    {
        if (!player)
            return nullptr;
        auto it = g_previewUnit.find(player->GetGUID());
        if (it == g_previewUnit.end())
            return nullptr;
        Map* map = player->GetMap();
        Creature* c = map ? map->GetCreature(it->second) : nullptr;
        if (!c || !c->IsInWorld() || c->GetEntry() != PREVIEW_ENTRY)
        {
            g_previewUnit.erase(it);
            return nullptr;
        }
        return c;
    }

    void OnNpcPreviewLive(Player* player, std::string const& body)
    {
        if (!player)
            return;
        if (!UiAllowed(player))
        {
            Loom::Send(player, Loom::SS::SEND_NPC_PREVIEW_LIVE_RESULT, "0,denied");
            return;
        }

        // "stop" (or empty) tears the preview down and forgets the override.
        if (body.empty() || body == "stop")
        {
            if (Creature* pv = GetPreviewUnit(player))
                pv->DespawnOrUnsummon();
            g_previewUnit.erase(player->GetGUID());
            g_previewOverride.erase(player->GetGUID());
            Loom::Send(player, Loom::SS::SEND_NPC_PREVIEW_LIVE_RESULT, "1,0");
            return;
        }

        size_t bar = body.find('|');
        std::vector<std::string> ap = Loom::Split(bar == std::string::npos ? body : body.substr(0, bar), ',');
        std::vector<std::string> eq = (bar == std::string::npos) ? std::vector<std::string>()
                                                                 : Loom::Split(body.substr(bar + 1), ',');
        if (ap.size() < 8)
        {
            Loom::Send(player, Loom::SS::SEND_NPC_PREVIEW_LIVE_RESULT, "0,badbody");
            return;
        }
        auto num = [](std::vector<std::string> const& v, size_t i) -> uint32
        { return i < v.size() ? uint32(strtoul(v[i].c_str(), nullptr, 10)) : 0u; };

        CustomNpc npc;
        npc.entry      = PREVIEW_ENTRY;
        npc.race       = uint8(num(ap, 0));
        npc.gender     = uint8(num(ap, 1));
        npc.skin       = uint8(num(ap, 2));
        npc.face       = uint8(num(ap, 3));
        npc.hairStyle  = uint8(num(ap, 4));
        npc.hairColor  = uint8(num(ap, 5));
        npc.facialHair = uint8(num(ap, 6));
        npc.scale      = float(num(ap, 7)) / 100.0f;
        if (npc.scale < 0.1f)
            npc.scale = 1.0f;
        for (int i = 0; i < ARMOR_SLOTS; ++i)
            npc.armor[i] = num(eq, i);
        for (int i = 0; i < WEAPON_SLOTS; ++i)
            npc.weapon[i] = num(eq, ARMOR_SLOTS + i);

        // Same coarse validation as SAVE (the client owns the fine per-race ranges).
        if (npc.race < RACE_HUMAN || npc.race > RACE_DRAENEI ||
            (npc.gender != GENDER_MALE && npc.gender != GENDER_FEMALE))
        {
            Loom::Send(player, Loom::SS::SEND_NPC_PREVIEW_LIVE_RESULT, "0,badappearance");
            return;
        }
        uint16 baseDisplay = BaseDisplayFor(npc.race, npc.gender);
        if (!baseDisplay)
        {
            Loom::Send(player, Loom::SS::SEND_NPC_PREVIEW_LIVE_RESULT, "0,badrace");
            return;
        }
        npc.baseDisplay = baseDisplay;

        g_previewOverride[player->GetGUID()] = npc;

        // Find or (re)summon the transient preview creature at the player.
        Creature* pv = GetPreviewUnit(player);
        if (!pv)
        {
            Map* map = player->GetMap();
            TempSummon* s = map ? player->SummonCreature(PREVIEW_ENTRY,
                player->GetPositionX(), player->GetPositionY(), player->GetPositionZ(),
                player->GetOrientation(), TEMPSUMMON_TIMED_DESPAWN, PREVIEW_LIVE_DESPAWN_MS) : nullptr;
            if (!s)
            {
                Loom::Send(player, Loom::SS::SEND_NPC_PREVIEW_LIVE_RESULT, "0,spawnfail");
                return;
            }
            pv = s;
            g_previewUnit[player->GetGUID()] = s->GetGUID();
        }

        // Point it at the base display for the chosen race/gender, then re-trigger THIS
        // player's client to re-pull mirror data — which OnMirrorImageDataRequest builds
        // from the override above.
        pv->SetDisplayId(baseDisplay);
        pv->SetNativeDisplayId(baseDisplay);
        pv->SetObjectScale(npc.scale);
        ApplyWeapons(pv, npc);
        pv->SetUnitFlag2(UNIT_FLAG2_MIRROR_IMAGE);
        pv->DestroyForPlayer(player);
        pv->SendUpdateToPlayer(player);

        Loom::Send(player, Loom::SS::SEND_NPC_PREVIEW_LIVE_RESULT,
                   "1," + std::to_string(uint32(pv->GetGUID().GetCounter())));
    }

    // ══════════════════════════════════════════════════════════════════════════
    // Phase 5 — management verbs (2727-2729). Same house style as 2720-2726.
    // ══════════════════════════════════════════════════════════════════════════

    // ── 2727 SPAWNS ───────────────────────────────────────────────────────────
    // Body: "<entry>" → every PERSISTED spawn of the entry, straight from the
    // creature table (SpawnAtPlayer always SaveToDB's, so the table is the complete
    // authority; preview temp-summons never appear here). Coordinates are rounded —
    // the list is display-only, the despawn verb keys on the guid. Reply
    // "<entry>|<guid>,<map>,<x>,<y>,<z>\n..." (bare "<entry>|" = no spawns).
    void OnNpcSpawns(Player* player, std::string const& body)
    {
        if (!UiAllowed(player))
            return;
        uint32 entry = uint32(strtoul(body.c_str(), nullptr, 10));
        if (!g_npcs.count(entry))
            return;

        std::string out = std::to_string(entry);
        out += '|';
        if (QueryResult r = WorldDatabase.Query(
                "SELECT guid, map, position_x, position_y, position_z FROM creature WHERE id = {}", entry))
        {
            do
            {
                Field* f = r->Fetch();
                out += std::to_string(f[0].Get<uint32>());  out += ',';
                out += std::to_string(f[1].Get<uint16>());  out += ',';
                out += std::to_string(long(std::lround(f[2].Get<float>()))); out += ',';
                out += std::to_string(long(std::lround(f[3].Get<float>()))); out += ',';
                out += std::to_string(long(std::lround(f[4].Get<float>())));
                out += '\n';
            } while (r->NextRow());
        }
        Loom::Send(player, Loom::SS::SEND_NPC_SPAWNS, out);
    }

    // ── remove ONE persisted spawn, keeping the definition ────────────────────
    // Mirrors the cs_npc delete pattern when the spawn is live on a reachable map
    // (DeleteFromDB wipes the creature/addon rows + cached CreatureData, then the
    // live object is queued for removal); otherwise falls back to the manual
    // grid-link/DB/data cleanup DeleteFromDB would have done. Returns false when
    // the spawnId is unknown or belongs to a different entry.
    bool DespawnOneSpawn(Player* player, uint32 entry, ObjectGuid::LowType spawnId)
    {
        CreatureData const* data = sObjectMgr->GetCreatureData(spawnId);
        if (!data || data->id != entry)
            return false;

        // Prefer the requesting player's own map (also covers instanced maps, which
        // FindMap(mapId, 0) cannot reach); else the loaded base map if any.
        Map* map = nullptr;
        if (player && player->IsInWorld() && player->GetMap() && player->GetMap()->GetId() == data->mapid)
            map = player->GetMap();
        else
            map = sMapMgr->FindMap(data->mapid, 0);

        if (map)
        {
            auto range = map->GetCreatureBySpawnIdStore().equal_range(spawnId);
            if (range.first != range.second)
            {
                // Collect first — DeleteFromDB/removal mutates the store being walked.
                std::vector<Creature*> doomed;
                for (auto it = range.first; it != range.second; ++it)
                    doomed.push_back(it->second);
                for (Creature* c : doomed)
                {
                    c->DeleteFromDB();          // creature/addon rows + CreatureData
                    c->AddObjectToRemoveList(); // live object goes next world tick
                }
                return true;
            }
        }

        // Not live anywhere reachable (unloaded grid / unloaded map): manual cleanup —
        // grid link first (needs the still-valid data), then the rows, then the cache.
        sObjectMgr->RemoveCreatureFromGrid(spawnId, data);
        WorldDatabase.DirectExecute("DELETE FROM creature WHERE guid = {}", spawnId);
        WorldDatabase.DirectExecute("DELETE FROM creature_addon WHERE guid = {}", spawnId);
        sObjectMgr->DeleteCreatureData(spawnId);
        return true;
    }

    // ── 2728 DESPAWN (one spawn, or all spawns of an entry) ───────────────────
    // Body: "<entry>" → remove ALL spawn placements; "<entry>,<spawnId>" → just that
    // one. The definition (loom_custom_npc row + runtime template) is KEPT — this is
    // the "clear the world, keep the NPC" verb; DELETE (2724) drops everything.
    // Reply "1,<entry>,<removed>" | "0,<reason>".
    void OnNpcDespawn(Player* player, std::string const& body)
    {
        if (!UiAllowed(player))
        {
            if (player) Loom::Send(player, Loom::SS::SEND_NPC_DESPAWN_RESULT, "0,denied");
            return;
        }
        std::vector<std::string> p = Loom::Split(body, ',');
        uint32 entry   = p.empty() ? 0 : uint32(strtoul(p[0].c_str(), nullptr, 10));
        uint32 spawnId = (p.size() > 1) ? uint32(strtoul(p[1].c_str(), nullptr, 10)) : 0;
        if (!g_npcs.count(entry))
        {
            Loom::Send(player, Loom::SS::SEND_NPC_DESPAWN_RESULT, "0,unknown");
            return;
        }

        uint32 removed = 0;
        if (spawnId)
        {
            if (DespawnOneSpawn(player, entry, spawnId))
                ++removed;
        }
        else
        {
            // All spawns: snapshot the persisted spawn ids first — the per-spawn
            // removal mutates the very stores/rows we would otherwise iterate.
            std::vector<ObjectGuid::LowType> ids;
            if (QueryResult r = WorldDatabase.Query("SELECT guid FROM creature WHERE id = {}", entry))
            {
                do
                    ids.push_back(r->Fetch()[0].Get<uint32>());
                while (r->NextRow());
            }
            for (ObjectGuid::LowType id : ids)
                if (DespawnOneSpawn(player, entry, id))
                    ++removed;
        }
        Loom::Send(player, Loom::SS::SEND_NPC_DESPAWN_RESULT,
                   "1," + std::to_string(entry) + "," + std::to_string(removed));
    }

    // ── 2729 GOSSIP CHECK ─────────────────────────────────────────────────────
    // Body: "<menuId>" → does gossip_menu know this id? Read from the in-memory
    // store (loaded at startup — no SQL round-trip). menuId 0 = "no menu", always
    // valid. Reply "1,<menuId>[,<textId;textId;...>]" | "0,<menuId>". Text ids are
    // capped at 8 — the editor only shows them as a hint.
    void OnNpcGossipCheck(Player* player, std::string const& body)
    {
        if (!UiAllowed(player))
            return;
        uint32 menuId = uint32(strtoul(body.c_str(), nullptr, 10));
        if (!menuId)
        {
            Loom::Send(player, Loom::SS::SEND_NPC_GOSSIP_RESULT, "1,0");
            return;
        }
        GossipMenusMapBounds bounds = sObjectMgr->GetGossipMenusMapBounds(menuId);
        if (bounds.first == bounds.second)
        {
            Loom::Send(player, Loom::SS::SEND_NPC_GOSSIP_RESULT, "0," + std::to_string(menuId));
            return;
        }
        std::string texts;
        int shown = 0;
        for (auto it = bounds.first; it != bounds.second && shown < 8; ++it, ++shown)
        {
            if (!texts.empty())
                texts += ';';
            texts += std::to_string(it->second.TextID);
        }
        Loom::Send(player, Loom::SS::SEND_NPC_GOSSIP_RESULT,
                   "1," + std::to_string(menuId) + "," + texts);
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomNpcCreatorServerScript : public ServerScript
{
public:
    LoomNpcCreatorServerScript() : ServerScript("LoomNpcCreatorServerScript") {}

    bool OnMirrorImageDataRequest(WorldSession* session, Unit* unit, ObjectGuid guid) override
    {
        if (!g_enabled || !session || !unit)
            return false;

        Creature* creature = unit->ToCreature();
        if (!creature)
            return false;   // not a creature → vanilla path (real Mirror Image, players)

        // LIVE PREVIEW (2730): the shared transient preview creature renders from the
        // REQUESTING player's in-progress override — no DB row, no g_npcs entry, no cache
        // mutation. Two players near each other each see their own override (keyed by
        // the requesting session's player); a viewer with no override sees the plain base.
        if (creature->GetEntry() == PREVIEW_ENTRY)
        {
            if (Player* viewer = session->GetPlayer())
            {
                auto ov = g_previewOverride.find(viewer->GetGUID());
                if (ov != g_previewOverride.end())
                {
                    SendMirrorData(session, guid, creature, ov->second);
                    return true;
                }
            }
            return false;   // no override for this viewer → vanilla base render
        }

        auto it = g_npcs.find(creature->GetEntry());
        if (it == g_npcs.end())
            return false;   // a creature, but not one of ours → vanilla path

        SendMirrorData(session, guid, creature, it->second);
        return true;        // handled — SpellHandler returns without the vanilla path
    }
};

// Applies the stored weapon item entries to every spawn of a custom NPC as it enters
// the world (covers DB-spawned creatures at startup, after .reload, and the spawn the
// create command produces — AddToWorld fires this for all of them). Armor needs no
// per-unit work: it travels in the mirror packet.
class LoomNpcCreatorAllCreatureScript : public AllCreatureScript
{
public:
    LoomNpcCreatorAllCreatureScript() : AllCreatureScript("LoomNpcCreatorAllCreatureScript") {}

    void OnCreatureAddWorld(Creature* creature) override
    {
        if (!g_enabled || !creature)
            return;
        auto it = g_npcs.find(creature->GetEntry());
        if (it == g_npcs.end())
            return;   // not one of ours
        ApplyWeapons(creature, it->second);
    }
};

class LoomNpcCreatorWorldScript : public WorldScript
{
public:
    LoomNpcCreatorWorldScript() : WorldScript("LoomNpcCreatorWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.NpcCreator.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        LOG_INFO("module", "mod-loom: NPC creator {}.", g_enabled ? "ENABLED" : "DISABLED");
        if (!g_enabled)
            return;

        // Phase 3/5 — register the in-game editor's AAM0x9 opcode handlers (2720-2729).
        // Each re-checks the GM gate internally (UiAllowed). Last registration wins.
        Loom::RegisterHandler(Loom::CS::REQUEST_NPC_LIST,         OnNpcList);
        Loom::RegisterHandler(Loom::CS::REQUEST_NPC_GET,          OnNpcGet);
        Loom::RegisterHandler(Loom::CS::REQUEST_NPC_SAVE,         OnNpcSave);
        Loom::RegisterHandler(Loom::CS::REQUEST_NPC_SPAWN,        OnNpcSpawn);
        Loom::RegisterHandler(Loom::CS::REQUEST_NPC_DELETE,       OnNpcDelete);
        Loom::RegisterHandler(Loom::CS::REQUEST_NPC_EQUIP,        OnNpcEquip);
        Loom::RegisterHandler(Loom::CS::REQUEST_NPC_PREVIEW,      OnNpcPreview);
        Loom::RegisterHandler(Loom::CS::REQUEST_NPC_SPAWNS,       OnNpcSpawns);
        Loom::RegisterHandler(Loom::CS::REQUEST_NPC_DESPAWN,      OnNpcDespawn);
        Loom::RegisterHandler(Loom::CS::REQUEST_NPC_GOSSIP_CHECK, OnNpcGossipCheck);
        Loom::RegisterHandler(Loom::CS::REQUEST_NPC_PREVIEW_LIVE, OnNpcPreviewLive);
    }

    // Load + runtime-register after the world DB is up (creature_template, PlayerInfo,
    // and the DBC stores are all loaded by this point).
    void OnStartup() override
    {
        if (!g_enabled)
            return;
        LoadAll();

        // Register the shared appearance-preview template so PREVIEW_ENTRY (2730) is
        // summonable. Its stored look is only a placeholder — every summon's real
        // appearance comes from the per-player override via OnMirrorImageDataRequest.
        CustomNpc pv;
        pv.entry       = PREVIEW_ENTRY;
        pv.name        = "Appearance Preview";
        pv.race        = RACE_HUMAN;
        pv.gender      = GENDER_MALE;
        pv.baseDisplay = BaseDisplayFor(RACE_HUMAN, GENDER_MALE);
        pv.faction     = 35;
        pv.unitClass   = CLASS_WARRIOR;
        pv.minlevel    = 1;
        pv.maxlevel    = 1;
        RegisterTemplate(pv);
    }
};

class LoomNpcCreatorCommandScript : public CommandScript
{
public:
    LoomNpcCreatorCommandScript() : CommandScript("LoomNpcCreatorCommandScript") {}

    ChatCommandTable GetCommands() const override
    {
        static ChatCommandTable commandTable =
        {
            { "npccreate", HandleNpcCreate, SEC_PLAYER, Console::No },
            { "npcequip",  HandleNpcEquip,  SEC_PLAYER, Console::No },
            { "npcgear",   HandleNpcEquip,  SEC_PLAYER, Console::No },   // alias — opened to players 2026-06-24
        };
        return commandTable;
    }
};

void AddSC_loom_npc_creator()
{
    new LoomNpcCreatorServerScript();
    new LoomNpcCreatorAllCreatureScript();
    new LoomNpcCreatorWorldScript();
    new LoomNpcCreatorCommandScript();
}
