/*
 * mod-loom — LoomCoA.cpp
 *
 * Conquest of Azeroth classless World-Soul grid (see LoomCoA.h).
 *   • CoA Point currency (grind; modelled on Rune Embers).
 *   • Node unlock/spend validation against `mod_loom_coa_nodes`.
 *   • Spell granting on first rank (passives apply as DBC auras; script-driven
 *     nodes get the spell, behaviour via spell_script_names).
 *   • UI opcodes: CS 2500 (request) / 2501 (learn) / 2502 (reset);
 *                 SS 2500 (data) / 2501 (result).
 */
#include "LoomCoA.h"
#include "LoomComm.h"
#include "Chat.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "SpellMgr.h"
#include <cstdlib>
#include <sstream>
#include <string>
#include <unordered_map>

namespace
{
    // ── opcodes (next free hundred after Manastorm 2400) ─────────────────────
    constexpr uint32 CS_COA_DATA  = 2500;
    constexpr uint32 CS_COA_LEARN = 2501;
    constexpr uint32 CS_COA_RESET = 2502;
    constexpr uint32 SS_COA_DATA   = 2500;
    constexpr uint32 SS_COA_RESULT = 2501;

    // hub node ids referenced by AspectMult
    constexpr uint32 NODE_ATTUNEMENT     = 260902;  // +1% all-aspect per rank
    constexpr uint32 NODE_CONDUIT        = 260903;  // +5% CoA Point gain per rank
    constexpr uint32 NODE_WORLDSOUL_SURGE = 260904; // +25% all-aspect (passive)

    bool   g_enabled     = true;
    uint32 g_gainPerKill = 1;

    struct Node
    {
        std::string aspect;
        uint8  tier      = 1;
        uint8  maxRank   = 1;
        uint32 cost      = 1;   // CoA Points per rank
        uint32 reqPoints = 0;   // points spent in this aspect to unlock
        std::string name;
    };

    std::unordered_map<uint32, Node> g_nodes;   // spell_id -> node

    void LoadCatalog()
    {
        g_nodes.clear();
        if (QueryResult r = WorldDatabase.Query(
                "SELECT aspect, tier, spell_id, max_rank, cost_per_rank, req_points, node_name "
                "FROM mod_loom_coa_nodes"))
        {
            do
            {
                Field* f = r->Fetch();
                Node n;
                n.aspect    = f[0].Get<std::string>();
                n.tier      = f[1].Get<uint8>();
                uint32 sid  = f[2].Get<uint32>();
                n.maxRank   = f[3].Get<uint8>();
                n.cost      = f[4].Get<uint32>();
                n.reqPoints = f[5].Get<uint32>();
                n.name      = f[6].Get<std::string>();
                g_nodes[sid] = std::move(n);
            } while (r->NextRow());
        }
        LOG_INFO("module", "mod-loom: CoA catalog loaded ({} nodes).", g_nodes.size());
    }

    // per-character learned ranks: spell_id -> rank
    std::unordered_map<uint32, uint8> LoadLearned(uint32 guid)
    {
        std::unordered_map<uint32, uint8> out;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT spell_id, `rank` FROM character_loom_coa WHERE guid = {}", guid))
        {
            do
            {
                Field* f = r->Fetch();
                out[f[0].Get<uint32>()] = f[1].Get<uint8>();
            } while (r->NextRow());
        }
        return out;
    }

    uint64 ComputeSpent(std::unordered_map<uint32, uint8> const& learned)
    {
        uint64 spent = 0;
        for (auto const& kv : learned)
        {
            auto it = g_nodes.find(kv.first);
            if (it != g_nodes.end())
                spent += uint64(kv.second) * it->second.cost;
        }
        return spent;
    }

    // points spent in an aspect == sum of ranks of that aspect's learned nodes
    uint32 PointsInAspect(std::unordered_map<uint32, uint8> const& learned,
                          std::string const& aspect)
    {
        uint32 pts = 0;
        for (auto const& kv : learned)
        {
            auto it = g_nodes.find(kv.first);
            if (it != g_nodes.end() && it->second.aspect == aspect)
                pts += kv.second;
        }
        return pts;
    }

    std::string BuildData(Player* player)
    {
        uint32 guid = player->GetGUID().GetCounter();
        auto learned = LoadLearned(guid);
        uint64 lifetime = Loom::CoA::Lifetime(guid);
        uint64 spent    = ComputeSpent(learned);
        uint64 spendable = lifetime > spent ? lifetime - spent : 0;

        // format: "<spendable>;<lifetime>~<catalog>~<learned>"
        //   catalog row: aspect,tier,spell,maxRank,cost,reqPoints;
        //   learned row: spell,rank;
        std::ostringstream ss;
        ss << spendable << ';' << lifetime << '~';
        for (auto const& kv : g_nodes)
        {
            Node const& n = kv.second;
            ss << n.aspect << ',' << uint32(n.tier) << ',' << kv.first << ','
               << uint32(n.maxRank) << ',' << n.cost << ',' << n.reqPoints << ';';
        }
        ss << '~';
        for (auto const& kv : learned)
            ss << kv.first << ',' << uint32(kv.second) << ';';
        return ss.str();
    }

    void SendData(Player* player)
    {
        if (player)
            Loom::Send(player, SS_COA_DATA, BuildData(player));
    }

    void HandleLearn(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 spell = uint32(strtoul(body.c_str(), nullptr, 10));
        auto nit = g_nodes.find(spell);
        if (nit == g_nodes.end())
            return;
        Node const& n = nit->second;
        uint32 guid = player->GetGUID().GetCounter();
        auto learned = LoadLearned(guid);

        uint8 cur = 0;
        if (auto lit = learned.find(spell); lit != learned.end())
            cur = lit->second;

        if (cur >= n.maxRank)            { Loom::Send(player, SS_COA_RESULT, "0;maxed");  return; }
        if (PointsInAspect(learned, n.aspect) < n.reqPoints)
                                         { Loom::Send(player, SS_COA_RESULT, "0;locked"); return; }

        uint64 lifetime = Loom::CoA::Lifetime(guid);
        uint64 spent    = ComputeSpent(learned);
        uint64 spendable = lifetime > spent ? lifetime - spent : 0;
        if (spendable < n.cost)          { Loom::Send(player, SS_COA_RESULT, "0;points"); return; }

        uint8 newRank = cur + 1;
        CharacterDatabase.Execute(
            "INSERT INTO character_loom_coa (guid, spell_id, `rank`) VALUES ({}, {}, {}) "
            "ON DUPLICATE KEY UPDATE `rank` = {}", guid, spell, newRank, newRank);

        if (cur == 0 && !player->HasSpell(spell))
            player->learnSpell(spell);   // grant on first rank

        Loom::Send(player, SS_COA_RESULT, "1;ok");
        SendData(player);
    }

    void HandleReset(Player* player)
    {
        if (!player)
            return;
        uint32 guid = player->GetGUID().GetCounter();
        for (auto const& kv : LoadLearned(guid))
            player->removeSpell(kv.first, false, false);
        CharacterDatabase.Execute("DELETE FROM character_loom_coa WHERE guid = {}", guid);
        Loom::Send(player, SS_COA_RESULT, "1;reset");
        SendData(player);
    }
}

namespace Loom
{
    namespace CoA
    {
        bool Enabled() { return g_enabled; }

        void Ensure(uint32 guidLow)
        {
            CharacterDatabase.Execute(
                "INSERT IGNORE INTO character_loom_coa_wallet (guid, lifetime) VALUES ({}, 0)", guidLow);
        }

        uint64 Lifetime(uint32 guidLow)
        {
            if (QueryResult r = CharacterDatabase.Query(
                    "SELECT lifetime FROM character_loom_coa_wallet WHERE guid = {}", guidLow))
                return r->Fetch()[0].Get<uint64>();
            return 0;
        }

        uint64 Spent(uint32 guidLow)    { return ComputeSpent(LoadLearned(guidLow)); }

        uint64 Spendable(uint32 guidLow)
        {
            uint64 lt = Lifetime(guidLow), sp = Spent(guidLow);
            return lt > sp ? lt - sp : 0;
        }

        void Grant(Player* player, uint64 amount)
        {
            if (!g_enabled || !player || !amount)
                return;
            uint32 guid = player->GetGUID().GetCounter();
            // Conduit (260903): +5% CoA Point gain per rank.
            auto learned = LoadLearned(guid);
            if (auto it = learned.find(NODE_CONDUIT); it != learned.end())
                amount += amount * 5u * uint64(it->second) / 100u;
            Ensure(guid);
            CharacterDatabase.Execute(
                "UPDATE character_loom_coa_wallet SET lifetime = lifetime + {} WHERE guid = {}",
                amount, guid);
        }

        float AspectMult(Player* player)
        {
            if (!player)
                return 1.0f;
            auto learned = LoadLearned(player->GetGUID().GetCounter());
            float mult = 1.0f;
            if (auto it = learned.find(NODE_ATTUNEMENT); it != learned.end())
                mult += 0.01f * float(it->second);          // +1% / rank
            if (learned.count(NODE_WORLDSOUL_SURGE))
                mult += 0.25f;                              // Worldsoul Surge
            return mult;
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomCoAPlayerScript : public PlayerScript
{
public:
    LoomCoAPlayerScript() : PlayerScript("LoomCoAPlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (!g_enabled || !player)
            return;
        uint32 guid = player->GetGUID().GetCounter();
        Loom::CoA::Ensure(guid);
        // Re-apply learned node spells so passives are active after relog.
        // Guard against phantom ids that have no backing Spell.dbc record (e.g. 600105):
        // skip them silently instead of spamming "Non-existed in SpellStore" in the core log.
        for (auto const& kv : LoadLearned(guid))
            if (sSpellMgr->GetSpellInfo(kv.first) && !player->HasSpell(kv.first))
                player->learnSpell(kv.first);
    }

    void OnPlayerCreatureKill(Player* player, Creature* /*killed*/) override
    {
        if (!g_enabled || !player)
            return;
        Loom::CoA::Grant(player, g_gainPerKill);
    }
};

class LoomCoAWorldScript : public WorldScript
{
public:
    LoomCoAWorldScript() : WorldScript("LoomCoAWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled     = sConfigMgr->GetOption<bool>("Loom.CoA.Enable", true) &&
                        sConfigMgr->GetOption<bool>("Loom.Enable", true);
        g_gainPerKill = sConfigMgr->GetOption<uint32>("Loom.CoA.GainPerKill", 1);
        if (!g_enabled)
        {
            LOG_INFO("module", "mod-loom: CoA DISABLED.");
            return;
        }
        LoadCatalog();
        Loom::RegisterHandler(CS_COA_DATA,  [](Player* p, std::string const&)      { SendData(p); });
        Loom::RegisterHandler(CS_COA_LEARN, [](Player* p, std::string const& b)    { HandleLearn(p, b); });
        Loom::RegisterHandler(CS_COA_RESET, [](Player* p, std::string const&)      { HandleReset(p); });
        LOG_INFO("module", "mod-loom: CoA ENABLED ({} nodes, gain/kill={}).",
                 g_nodes.size(), g_gainPerKill);
    }
};

void AddSC_loom_coa()
{
    new LoomCoAPlayerScript();
    new LoomCoAWorldScript();
}
