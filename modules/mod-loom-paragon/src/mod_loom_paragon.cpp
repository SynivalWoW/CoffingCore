/*
 * mod_loom_paragon.cpp  — LoomParagon (Paragon rebuild on the Design System model)
 *
 * DROP-IN: copy to  mod-synival-paragon/src/  (CMake CollectSourceFiles auto-builds it),
 * then add  AddSC_mod_loom_paragon();  to Addmod_synival_paragonScripts()
 * in mod_paragon_loader.cpp.
 *
 * This file OWNS the new graph-era systems and is self-contained — it reads its own
 * tables and does NOT touch the legacy g_ParagonMap. To avoid double XP interception,
 * disable the legacy core by setting  Paragon.Enable = 0  in mod_synival_paragon.conf
 * (the legacy prestige/guild-hub remain available; they are ported in Phase 4).
 *
 * Responsibilities:
 *   - Rune Embers economy: post-80 XP -> embers (capped), persisted.
 *   - Node stat application: reads character_paragon_alloc (stat_type/value/mode
 *     resolved client-authoritatively by the AIO Lua) and applies via the same
 *     AzerothCore modifier API the legacy engine used (HandleStatFlatModifier /
 *     ApplyStatPctModifier), with an idempotent remove/reapply.
 *   - In-session reconcile: a single `dirty`-flag poll in WorldScript::OnUpdate
 *     re-applies stats right after the Lua writes an allocation (no relog needed).
 *
 * Tables (characters DB) — see loomparagon_characters.sql:
 *   character_paragon_embers(guid, embers, total_earned, capacity, reset_count,
 *                            alloc_version, dirty)
 *   character_paragon_alloc (guid, class_id, node_id, stat_type, stat_value, stat_mode)
 *
 * stat_type follows the legacy ParagonStatType enum: 1=STR 2=AGI 3=STA 4=INT 5=SPI
 *   6=ARMOR 7=CRIT 8=HASTE 9=SPELLPOWER(->INT) 10=AP 11=DODGE 12=PARRY 13=EXP
 *   14=RES 15=SPELLPEN.  stat_mode: 0 = flat, 1 = percent.
 */

#include "ScriptMgr.h"
#include "Player.h"
#include "Config.h"
#include "Chat.h"
#include "ChatCommand.h"
#include "DatabaseEnv.h"
#include "ObjectAccessor.h"
#include "World.h"
#include "Log.h"
#include "DBCStores.h"
#include "Random.h"
#include <unordered_map>
#include <vector>
#include <mutex>

using namespace Acore::ChatCommands;

// ─────────────────────────────────────────────────────────────────────────────
// Config
// ─────────────────────────────────────────────────────────────────────────────
struct LoomConfig
{
    bool   Enable        = true;
    uint32 XPPerEmber    = 500000;   // post-80 XP per 1 Rune Ember
    uint32 EmberCap      = 120;      // default capacity for new characters
    uint32 StartEmbers   = 48;       // starting pool (matches the Design System)
    uint32 KillChance    = 5;        // % chance for a bonus ember on a creature kill at 80
    uint32 ReapplyPollMs = 2000;     // dirty-flag reconcile interval
    uint32 PrestigeMin   = 100;      // lifetime embers required to prestige
    uint32 PrestigeMax   = 10;       // max prestige tiers
    uint32 PrestigeCapBonus = 10;    // ember capacity gained per prestige

    void Load()
    {
        Enable        = sConfigMgr->GetOption<bool>("LoomParagon.Enable", true);
        XPPerEmber     = sConfigMgr->GetOption<uint32>("LoomParagon.XPPerEmber", 500000);
        EmberCap      = sConfigMgr->GetOption<uint32>("LoomParagon.EmberCapacity", 120);
        StartEmbers   = sConfigMgr->GetOption<uint32>("LoomParagon.StartEmbers", 48);
        KillChance    = sConfigMgr->GetOption<uint32>("LoomParagon.KillEmberChance", 5);
        ReapplyPollMs = sConfigMgr->GetOption<uint32>("LoomParagon.ReapplyPollMs", 2000);
        PrestigeMin   = sConfigMgr->GetOption<uint32>("LoomParagon.PrestigeMinEmbers", 100);
        PrestigeMax   = sConfigMgr->GetOption<uint32>("LoomParagon.PrestigeMaxTiers", 10);
        PrestigeCapBonus = sConfigMgr->GetOption<uint32>("LoomParagon.PrestigeCapBonus", 10);
    }
};
static LoomConfig g_CfgCP;

// ─────────────────────────────────────────────────────────────────────────────
// Applied-stat bookkeeping (so we can remove exactly what we added)
// ─────────────────────────────────────────────────────────────────────────────
struct AppliedStat { UnitMods mod; bool pct; float value; };
static std::unordered_map<ObjectGuid, std::vector<AppliedStat>> g_Applied;
static std::unordered_map<ObjectGuid, std::vector<uint32>>      g_AppliedSpells; // bespoke node procs (auras)
static std::unordered_map<ObjectGuid, uint32>                   g_EmberAcc;   // XP accumulator (runtime)
static std::mutex                                               g_CPMutex;

// stat_type -> (UnitMods, forceFlat).  Mirrors the legacy ApplySingleNodeStat proxies.
static bool StatToMod(uint8 statType, UnitMods& outMod, bool& forceFlat)
{
    forceFlat = false;
    switch (statType)
    {
        case 1:  outMod = UNIT_MOD_STAT_STRENGTH;  return true;  // STR
        case 2:  outMod = UNIT_MOD_STAT_AGILITY;   return true;  // AGI
        case 3:  outMod = UNIT_MOD_STAT_STAMINA;   return true;  // STA
        case 4:  outMod = UNIT_MOD_STAT_INTELLECT; return true;  // INT
        case 5:  outMod = UNIT_MOD_STAT_SPIRIT;    return true;  // SPI
        case 6:  outMod = UNIT_MOD_ARMOR;          return true;  // ARMOR
        case 9:  outMod = UNIT_MOD_STAT_INTELLECT; return true;  // SPELL POWER -> INT (safe in WotLK)
        case 10: outMod = UNIT_MOD_ATTACK_POWER;   return true;  // ATTACK POWER
        case 11: outMod = UNIT_MOD_STAT_AGILITY;   return true;  // DODGE -> AGI
        case 12: outMod = UNIT_MOD_STAT_STRENGTH;  return true;  // PARRY -> STR
        // rating-like stats: proxy to agility, flat only
        case 7: case 8: case 13: case 14: case 15:
            outMod = UNIT_MOD_STAT_AGILITY; forceFlat = true; return true;
        default: return false;   // 0 / flavor-only -> no stat
    }
}

// ── bespoke node procs: (class_id, node_id) -> aura spell id, loaded from world DB ──
static std::unordered_map<std::string, uint32> g_NodeSpells;
static std::string NSKey(uint8 classId, std::string const& nodeId) { return std::to_string(classId) + "|" + nodeId; }
static void LoadNodeSpells()
{
    g_NodeSpells.clear();
    QueryResult r = WorldDatabase.Query("SELECT class_id, node_id, spell_id FROM mod_loom_paragon_node_spells");
    if (r)
    {
        do
        {
            Field* f = r->Fetch();
            g_NodeSpells[NSKey(f[0].Get<uint8>(), f[1].Get<std::string>())] = f[2].Get<uint32>();
        } while (r->NextRow());
    }
    LOG_INFO("module", "LoomParagon: loaded {} node proc spells.", uint32(g_NodeSpells.size()));
}

static void RemoveApplied(Player* player)
{
    ObjectGuid guid = player->GetGUID();
    std::vector<AppliedStat> list;
    std::vector<uint32> spells;
    {
        std::lock_guard<std::mutex> lock(g_CPMutex);
        auto it = g_Applied.find(guid);
        if (it != g_Applied.end()) { list = it->second; g_Applied.erase(it); }
        auto sit = g_AppliedSpells.find(guid);
        if (sit != g_AppliedSpells.end()) { spells = sit->second; g_AppliedSpells.erase(sit); }
    }
    for (auto const& a : list)
    {
        if (a.pct) player->ApplyStatPctModifier(a.mod, TOTAL_PCT, -a.value);
        else       player->HandleStatFlatModifier(a.mod, TOTAL_VALUE, a.value, false);
    }
    for (uint32 spellId : spells)
        player->RemoveAura(spellId);
}

static void ApplyFromDB(Player* player)
{
    ObjectGuid guid = player->GetGUID();
    uint8 classId = player->getClass();

    QueryResult res = CharacterDatabase.Query(
        "SELECT node_id, stat_type, stat_value, stat_mode FROM character_paragon_alloc "
        "WHERE guid = {} AND class_id = {}", guid.GetCounter(), uint32(classId));

    std::vector<AppliedStat> applied;
    std::vector<uint32> spells;
    if (res)
    {
        do
        {
            Field* f          = res->Fetch();
            std::string nodeId = f[0].Get<std::string>();
            uint8 sType       = f[1].Get<uint8>();
            float sValue      = f[2].Get<float>();
            uint8 sMode       = f[3].Get<uint8>();   // 0 flat, 1 pct

            // stat component
            if (sType != 0 && sValue != 0.0f)
            {
                UnitMods mod; bool forceFlat;
                if (StatToMod(sType, mod, forceFlat))
                {
                    bool pct = (sMode == 1) && !forceFlat;
                    if (pct) player->ApplyStatPctModifier(mod, TOTAL_PCT, sValue);
                    else     player->HandleStatFlatModifier(mod, TOTAL_VALUE, sValue, true);
                    applied.push_back({ mod, pct, sValue });
                }
            }

            // bespoke proc component: allocated node -> real in-game aura
            auto sit = g_NodeSpells.find(NSKey(classId, nodeId));
            if (sit != g_NodeSpells.end() && sit->second && player->AddAura(sit->second, player))
                spells.push_back(sit->second);
        } while (res->NextRow());
    }

    {
        std::lock_guard<std::mutex> lock(g_CPMutex);
        g_Applied[guid] = std::move(applied);
        g_AppliedSpells[guid] = std::move(spells);
    }
    player->UpdateAllStats();
}

static void Reapply(Player* player)
{
    if (!player) return;
    RemoveApplied(player);
    ApplyFromDB(player);
}

// ── Prestige ─────────────────────────────────────────────────────────────────
// Respec the board, raise ember capacity, and award an in-game title per tier.
// Example CharTitles.dbc ids (guarded by LookupEntry — unknown ids simply skip).
static const uint32 PRESTIGE_TITLE_IDS[] = { 47, 42, 164, 144, 177, 130, 171, 168, 159, 148 };

static bool DoPrestige(Player* player, ChatHandler* handler)
{
    if (!player) return false;
    ObjectGuid guid = player->GetGUID();
    uint8 classId = player->getClass();

    QueryResult r = CharacterDatabase.Query(
        "SELECT total_earned, capacity, reset_count FROM character_paragon_embers WHERE guid = {}",
        guid.GetCounter());
    if (!r) { handler->PSendSysMessage("|cffffb24a[Paragon]|r You have no Rune Embers yet."); return true; }

    Field* f      = r->Fetch();
    uint32 total  = f[0].Get<uint32>();
    uint32 cap    = f[1].Get<uint32>();
    uint32 resets = f[2].Get<uint32>();

    if (resets >= g_CfgCP.PrestigeMax)
    { handler->PSendSysMessage("|cffffb24a[Paragon]|r You have reached the maximum prestige (%u).", g_CfgCP.PrestigeMax); return true; }
    if (total < g_CfgCP.PrestigeMin)
    { handler->PSendSysMessage("|cffffb24a[Paragon]|r Prestige requires |cffffd700%u|r lifetime Rune Embers (you have %u).", g_CfgCP.PrestigeMin, total); return true; }

    uint32 newResets = resets + 1;
    uint32 newCap    = cap + g_CfgCP.PrestigeCapBonus;

    // respec the whole board for this class; refund embers up to the new (raised) cap
    CharacterDatabase.Execute("DELETE FROM character_paragon_alloc  WHERE guid = {} AND class_id = {}", guid.GetCounter(), uint32(classId));
    CharacterDatabase.Execute("DELETE FROM character_paragon_glyphs WHERE guid = {} AND class_id = {}", guid.GetCounter(), uint32(classId));
    CharacterDatabase.Execute(
        "UPDATE character_paragon_embers SET reset_count = {}, capacity = {}, embers = LEAST(total_earned, {}), dirty = 1 WHERE guid = {}",
        newResets, newCap, newCap, guid.GetCounter());

    // award an in-game title for the new tier (guarded; unknown ids skip safely)
    uint32 idx = (newResets <= 10) ? (newResets - 1) : 9;
    if (CharTitlesEntry const* title = sCharTitlesStore.LookupEntry(PRESTIGE_TITLE_IDS[idx]))
        player->SetTitle(title);

    Reapply(player);  // board is wiped -> clears stats/auras immediately
    handler->PSendSysMessage("|cffffb24a[Paragon]|r |cffffd700Prestige %u!|r Board respec'd; ember capacity is now %u. The Archive marks your ascent.", newResets, newCap);
    return true;
}

// ensure an embers row exists for this character
static void EnsureEmberRow(ObjectGuid guid)
{
    CharacterDatabase.Execute(
        "INSERT IGNORE INTO character_paragon_embers (guid, embers, total_earned, capacity, reset_count, alloc_version, dirty) "
        "VALUES ({}, {}, {}, {}, 0, 0, 0)",
        guid.GetCounter(), g_CfgCP.StartEmbers, g_CfgCP.StartEmbers, g_CfgCP.EmberCap);
}

// mint embers from post-80 XP
static void MintEmbers(Player* player, uint32 xpGained)
{
    if (xpGained == 0) return;
    ObjectGuid guid = player->GetGUID();
    uint32 gained = 0;
    {
        std::lock_guard<std::mutex> lock(g_CPMutex);
        uint32& acc = g_EmberAcc[guid];
        acc += xpGained;
        while (acc >= g_CfgCP.XPPerEmber) { acc -= g_CfgCP.XPPerEmber; ++gained; }
    }
    if (gained == 0) return;

    // capped insert: total_earned always grows; spendable embers clamp to capacity
    CharacterDatabase.Execute(
        "UPDATE character_paragon_embers "
        "SET total_earned = total_earned + {}, "
        "    embers = LEAST(embers + {}, capacity), "
        "    dirty = 1 "
        "WHERE guid = {}", gained, gained, guid.GetCounter());

    ChatHandler(player->GetSession()).PSendSysMessage(
        "|cffffb24a[Paragon]|r You gathered |cffffd700{}|r Rune Ember(s).", gained);
}

// ─────────────────────────────────────────────────────────────────────────────
// PlayerScript
// ─────────────────────────────────────────────────────────────────────────────
class LoomParagonPlayerScript : public PlayerScript
{
public:
    LoomParagonPlayerScript() : PlayerScript("LoomParagonPlayerScript") {}

    void OnPlayerGiveXP(Player* player, uint32& amount, Unit* victim, uint8 /*xpSource*/) override
    {
        if (!g_CfgCP.Enable || player->GetLevel() < sWorld->getIntConfig(CONFIG_MAX_PLAYER_LEVEL)) return;

        if (victim && victim->GetTypeId() == TYPEID_UNIT && g_CfgCP.KillChance > 0 &&
            roll_chance_i(int32(g_CfgCP.KillChance)))
        {
            CharacterDatabase.Execute(
                "UPDATE character_paragon_embers SET total_earned = total_earned + 1, "
                "embers = LEAST(embers + 1, capacity), dirty = 1 WHERE guid = {}",
                player->GetGUID().GetCounter());
        }

        uint32 xpGained = amount;
        amount = 0;                 // post-cap XP converts entirely to embers
        MintEmbers(player, xpGained);
    }

    void OnPlayerLogin(Player* player) override
    {
        if (!g_CfgCP.Enable) return;
        EnsureEmberRow(player->GetGUID());
        Reapply(player);
        ChatHandler(player->GetSession()).PSendSysMessage(
            "|cffffb24a[Paragon]|r The Archive remembers your path. Type |cffffd700/paragon|r in-game to open the board.");
    }

    void OnPlayerLogout(Player* player) override
    {
        std::lock_guard<std::mutex> lock(g_CPMutex);
        g_Applied.erase(player->GetGUID());
        g_EmberAcc.erase(player->GetGUID());
    }
};

// ─────────────────────────────────────────────────────────────────────────────
// WorldScript — dirty-flag reconcile (one query per tick window)
// ─────────────────────────────────────────────────────────────────────────────
class LoomParagonWorldScript : public WorldScript
{
public:
    LoomParagonWorldScript() : WorldScript("LoomParagonWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_CfgCP.Load();
        LoadNodeSpells();
        LOG_INFO("module", "LoomParagon (graph rebuild): {}.", g_CfgCP.Enable ? "ENABLED" : "DISABLED");
    }

    void OnUpdate(uint32 diff) override
    {
        if (!g_CfgCP.Enable) return;
        _timer += diff;
        if (_timer < g_CfgCP.ReapplyPollMs) return;
        _timer = 0;

        QueryResult res = CharacterDatabase.Query("SELECT guid FROM character_paragon_embers WHERE dirty = 1");
        if (!res) return;
        do
        {
            uint32 low = res->Fetch()[0].Get<uint32>();
            if (Player* p = ObjectAccessor::FindPlayerByLowGUID(low))
                Reapply(p);
            CharacterDatabase.Execute("UPDATE character_paragon_embers SET dirty = 0 WHERE guid = {}", low);
        } while (res->NextRow());
    }

private:
    uint32 _timer = 0;
};

// ─────────────────────────────────────────────────────────────────────────────
// Commands:  .cparagon embers | reapply
// ─────────────────────────────────────────────────────────────────────────────
class LoomParagonCommandScript : public CommandScript
{
public:
    LoomParagonCommandScript() : CommandScript("LoomParagonCommandScript") {}

    ChatCommandTable GetCommands() const override
    {
        static ChatCommandTable table =
        {
            { "embers",   HandleEmbers,   SEC_PLAYER, Console::No },
            { "reapply",  HandleReapply,  SEC_PLAYER, Console::No },
            { "prestige", HandlePrestige, SEC_PLAYER, Console::No },
        };
        static ChatCommandTable root =
        {
            { "cparagon", table },
        };
        return root;
    }

    static bool HandleEmbers(ChatHandler* handler)
    {
        Player* p = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!p) return false;
        QueryResult r = CharacterDatabase.Query(
            "SELECT embers, total_earned, capacity FROM character_paragon_embers WHERE guid = {}",
            p->GetGUID().GetCounter());
        if (!r) { handler->PSendSysMessage("|cffffb24a[Paragon]|r No Rune Embers yet."); return true; }
        Field* f = r->Fetch();
        handler->PSendSysMessage("|cffffb24a[Paragon]|r Rune Embers: |cffffd700{}|r / {}  (lifetime {})",
            f[0].Get<uint32>(), f[2].Get<uint32>(), f[1].Get<uint32>());
        return true;
    }

    static bool HandleReapply(ChatHandler* handler)
    {
        Player* p = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!p) return false;
        Reapply(p);
        handler->PSendSysMessage("|cffffb24a[Paragon]|r Board stats re-applied.");
        return true;
    }

    static bool HandlePrestige(ChatHandler* handler)
    {
        Player* p = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!p) return false;
        return DoPrestige(p, handler);
    }
};

// ─────────────────────────────────────────────────────────────────────────────
void AddSC_mod_loom_paragon()
{
    new LoomParagonPlayerScript();
    new LoomParagonWorldScript();
    new LoomParagonCommandScript();
}
