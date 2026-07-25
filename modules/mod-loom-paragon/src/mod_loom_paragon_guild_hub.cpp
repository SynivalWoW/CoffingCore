/*
 * mod_loom_paragon_guild_hub.cpp — LoomParagon Guild Hub (Phase 4)
 *
 * Port of the legacy guild-hub onto the standalone module:
 *   - Curator NPC (entry 99011): gossip to enter/leave a phased guild hub and
 *     buy guild upgrade tracks (gold-funded).
 *   - 5 upgrade tracks (Crafting / Alchemy / Smithing / Enchanting / Treasury),
 *     tiers 0..MaxTier, persisted in characters.guild_hub_data.
 *   - Periodic guild reward mail (gold scaled by track tiers) to online members.
 *
 * Self-contained: own table, own in-memory cache, own World/Creature scripts.
 * Uses only stock AzerothCore APIs (SetPhaseMask, TeleportTo, ModifyMoney,
 * MailDraft, sWorldSessionMgr, sGuildMgr). No custom BLP art — gossip icons only.
 */

#include "ScriptMgr.h"
#include "Player.h"
#include "Creature.h"
#include "Config.h"
#include "Chat.h"
#include "ScriptedGossip.h"
#include "Mail.h"
#include "Guild.h"
#include "GuildMgr.h"
#include "WorldSessionMgr.h"
#include "World.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include <unordered_map>
#include <mutex>

enum HubTrack { HUB_CRAFTING = 0, HUB_ALCHEMY, HUB_SMITHING, HUB_ENCHANTING, HUB_TREASURY, HUB_TRACK_COUNT };

static const char* HUB_TRACK_NAMES[HUB_TRACK_COUNT] =
{ "Crafting Supply", "Alchemy & Herbalism", "Blacksmithing & Mining", "Enchanting & Tailoring", "Treasury" };

// gold (copper) cost T0->T1 .. T4->T5
static const uint32 UPGRADE_COSTS[5] = { 100000, 250000, 500000, 1000000, 2000000 };

// guild hub location (Dalaran ground) — adjust to taste
static const uint32 HUB_MAP = 571;
static const float  HUB_X = 5770.0f, HUB_Y = 680.0f, HUB_Z = 641.2f, HUB_O = 0.0f;

static const uint32 NPC_CURATOR = 99011;

enum HubGossip { HGA_ENTER = 1001, HGA_LEAVE, HGA_UPGRADES, HGA_BACK, HGA_UPGRADE_BASE = 1100 };

struct GuildHub { uint8 tiers[HUB_TRACK_COUNT] = {0,0,0,0,0}; uint64 lastReward = 0; };
static std::unordered_map<uint32, GuildHub> g_Hubs;   // guildId -> hub
static std::mutex g_HubMutex;

static bool HubEnabled()      { return sConfigMgr->GetOption<bool>("LoomParagon.GuildHub.Enable", true); }
static uint32 HubMaxTier()    { return sConfigMgr->GetOption<uint32>("LoomParagon.GuildHub.MaxTier", 5); }
static float HubIntervalHrs() { return sConfigMgr->GetOption<float>("LoomParagon.GuildHub.RewardIntervalHours", 6.0f); }
static uint32 HubBaseGold()   { return sConfigMgr->GetOption<uint32>("LoomParagon.GuildHub.BaseGoldCopper", 100000); } // 10g

// deterministic phase for a guild (bits 1..30; bit0/default kept for fallback)
static uint32 PhaseFor(uint32 guildId) { return (1u << ((guildId % 30) + 1)) | 1u; }

static GuildHub& GetHub(uint32 guildId)
{
    auto it = g_Hubs.find(guildId);
    if (it != g_Hubs.end()) return it->second;
    GuildHub h;
    if (QueryResult r = CharacterDatabase.Query(
            "SELECT track_crafting, track_alchemy, track_smithing, track_enchanting, track_treasury, last_reward_time "
            "FROM guild_hub_data WHERE guild_id = {}", guildId))
    {
        Field* f = r->Fetch();
        for (uint8 i = 0; i < HUB_TRACK_COUNT; ++i) h.tiers[i] = f[i].Get<uint8>();
        h.lastReward = f[5].Get<uint64>();
    }
    else
    {
        CharacterDatabase.Execute("INSERT IGNORE INTO guild_hub_data (guild_id) VALUES ({})", guildId);
    }
    return g_Hubs.emplace(guildId, h).first->second;
}

static void SaveHub(uint32 guildId, GuildHub const& h)
{
    CharacterDatabase.Execute(
        "REPLACE INTO guild_hub_data (guild_id, track_crafting, track_alchemy, track_smithing, track_enchanting, track_treasury, last_reward_time) "
        "VALUES ({}, {}, {}, {}, {}, {}, {})",
        guildId, h.tiers[0], h.tiers[1], h.tiers[2], h.tiers[3], h.tiers[4], h.lastReward);
}

// ── reward mail ──────────────────────────────────────────────────────────────
static void SendHubGold(Player* p, uint32 copper)
{
    if (copper == 0) return;
    CharacterDatabaseTransaction trans = CharacterDatabase.BeginTransaction();
    MailDraft draft("Guild Hub Dividend", "Your guild's development yields its dividend. — The Curator");
    draft.AddMoney(copper);
    draft.SendMailTo(trans, MailReceiver(p, p->GetGUID().GetCounter()), MailSender(MAIL_NORMAL, 0, MAIL_STATIONERY_GM));
    CharacterDatabase.CommitTransaction(trans);
}

// ── Curator gossip ───────────────────────────────────────────────────────────
class npc_loom_guild_hub_curator : public CreatureScript
{
public:
    npc_loom_guild_hub_curator() : CreatureScript("npc_loom_guild_hub_curator") {}

    bool OnGossipHello(Player* player, Creature* creature) override
    {
        ClearGossipMenuFor(player);
        if (!HubEnabled()) { CloseGossipMenuFor(player); return true; }
        if (!player->GetGuildId())
        {
            AddGossipItemFor(player, GOSSIP_ICON_CHAT, "|cffFF4444You must be in a guild to use the Hub.|r", GOSSIP_SENDER_MAIN, HGA_BACK);
            SendGossipMenuFor(player, DEFAULT_GOSSIP_MESSAGE, creature->GetGUID());
            return true;
        }
        AddGossipItemFor(player, GOSSIP_ICON_TAXI,   "|cff00CCFF[Enter Guild Hub]|r", GOSSIP_SENDER_MAIN, HGA_ENTER);
        AddGossipItemFor(player, GOSSIP_ICON_CHAT,   "|cffFFFFFF[Leave Guild Hub]|r", GOSSIP_SENDER_MAIN, HGA_LEAVE);
        AddGossipItemFor(player, GOSSIP_ICON_VENDOR, "|cffffd700[Guild Upgrades]|r",  GOSSIP_SENDER_MAIN, HGA_UPGRADES);
        SendGossipMenuFor(player, DEFAULT_GOSSIP_MESSAGE, creature->GetGUID());
        return true;
    }

    static void ShowUpgrades(Player* player, Creature* creature)
    {
        ClearGossipMenuFor(player);
        uint32 gid = player->GetGuildId();
        uint32 maxT = HubMaxTier();
        std::lock_guard<std::mutex> lock(g_HubMutex);
        GuildHub& h = GetHub(gid);
        for (uint8 t = 0; t < HUB_TRACK_COUNT; ++t)
        {
            uint8 tier = h.tiers[t];
            if (tier >= maxT)
            {
                AddGossipItemFor(player, GOSSIP_ICON_CHAT,
                    "|cff00ff00[MAX] " + std::string(HUB_TRACK_NAMES[t]) + " (Tier " + std::to_string(tier) + ")|r",
                    GOSSIP_SENDER_MAIN, HGA_BACK);
            }
            else
            {
                uint32 cost = UPGRADE_COSTS[tier];
                AddGossipItemFor(player, GOSSIP_ICON_VENDOR,
                    "|cffffd700" + std::string(HUB_TRACK_NAMES[t]) + " T" + std::to_string(tier) + " -> T" +
                    std::to_string(tier + 1) + "  (" + std::to_string(cost / 10000) + "g)|r",
                    GOSSIP_SENDER_MAIN, HGA_UPGRADE_BASE + t);
            }
        }
        AddGossipItemFor(player, GOSSIP_ICON_CHAT, "<< Back", GOSSIP_SENDER_MAIN, HGA_BACK);
        SendGossipMenuFor(player, DEFAULT_GOSSIP_MESSAGE, creature->GetGUID());
    }

    bool OnGossipSelect(Player* player, Creature* creature, uint32 /*sender*/, uint32 action) override
    {
        ChatHandler ch(player->GetSession());
        uint32 gid = player->GetGuildId();

        if (action == HGA_ENTER)
        {
            CloseGossipMenuFor(player);
            if (gid) { player->SetPhaseMask(PhaseFor(gid), true); player->TeleportTo(HUB_MAP, HUB_X, HUB_Y, HUB_Z, HUB_O);
                       ch.PSendSysMessage("|cff00CCFF[Guild Hub]|r You phase into your guild's hall."); }
            return true;
        }
        if (action == HGA_LEAVE)
        {
            CloseGossipMenuFor(player);
            player->SetPhaseMask(1u, true);
            ch.PSendSysMessage("|cff00CCFF[Guild Hub]|r You return to the world.");
            return true;
        }
        if (action == HGA_UPGRADES) { ShowUpgrades(player, creature); return true; }
        if (action == HGA_BACK)     { OnGossipHello(player, creature); return true; }

        if (action >= HGA_UPGRADE_BASE && action < HGA_UPGRADE_BASE + HUB_TRACK_COUNT)
        {
            uint8 track = uint8(action - HGA_UPGRADE_BASE);
            uint32 maxT = HubMaxTier();
            {
                std::lock_guard<std::mutex> lock(g_HubMutex);
                GuildHub& h = GetHub(gid);
                if (h.tiers[track] >= maxT) { ch.PSendSysMessage("|cffFF4444Already at max tier.|r"); }
                else
                {
                    uint32 cost = UPGRADE_COSTS[h.tiers[track]];
                    if (player->GetMoney() < cost) { ch.PSendSysMessage("|cffFF4444Not enough gold (need %ug).|r", cost / 10000); }
                    else
                    {
                        player->ModifyMoney(-int32(cost));
                        h.tiers[track]++;
                        SaveHub(gid, h);
                        ch.PSendSysMessage("|cff00ff00[Guild Hub]|r %s upgraded to Tier %u!", HUB_TRACK_NAMES[track], h.tiers[track]);
                    }
                }
            }
            ShowUpgrades(player, creature);
            return true;
        }
        CloseGossipMenuFor(player);
        return true;
    }
};

// ── WorldScript: load hubs + periodic reward mail ────────────────────────────
class LoomGuildHubWorldScript : public WorldScript
{
public:
    LoomGuildHubWorldScript() : WorldScript("LoomGuildHubWorldScript") {}

    void OnStartup() override
    {
        std::lock_guard<std::mutex> lock(g_HubMutex);
        g_Hubs.clear();
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT guild_id, track_crafting, track_alchemy, track_smithing, track_enchanting, track_treasury, last_reward_time FROM guild_hub_data"))
        {
            do
            {
                Field* f = r->Fetch();
                GuildHub h;
                for (uint8 i = 0; i < HUB_TRACK_COUNT; ++i) h.tiers[i] = f[1 + i].Get<uint8>();
                h.lastReward = f[7].Get<uint64>();
                g_Hubs[f[0].Get<uint32>()] = h;
            } while (r->NextRow());
        }
        LOG_INFO("module", "LoomParagon GuildHub: loaded {} guild hubs.", uint32(g_Hubs.size()));
    }

    void OnUpdate(uint32 diff) override
    {
        if (!HubEnabled()) return;
        _timer += diff;
        uint32 intervalMs = uint32(HubIntervalHrs() * 3600.0f * 1000.0f);
        if (_timer < intervalMs) return;
        _timer = 0;
        DistributeRewards();
    }

private:
    uint32 _timer = 0;

    void DistributeRewards()
    {
        // snapshot hub tiers per guild
        std::unordered_map<uint32, uint32> goldByGuild;
        {
            std::lock_guard<std::mutex> lock(g_HubMutex);
            for (auto& [gid, h] : g_Hubs)
            {
                uint32 tierSum = 0;
                for (uint8 i = 0; i < HUB_TRACK_COUNT; ++i) tierSum += h.tiers[i];
                uint32 treasury = h.tiers[HUB_TREASURY];
                // gold = base + 1g per non-treasury tier + 5g per treasury tier
                uint32 gold = HubBaseGold() + tierSum * 10000 + treasury * 40000;
                if (gold > 0) goldByGuild[gid] = gold;
            }
        }
        if (goldByGuild.empty()) return;

        WorldSessionMgr::SessionMap const& sessions = sWorldSessionMgr->GetAllSessions();
        for (auto const& [id, session] : sessions)
        {
            Player* p = session ? session->GetPlayer() : nullptr;
            if (!p || !p->IsInWorld() || !p->GetGuildId()) continue;
            auto it = goldByGuild.find(p->GetGuildId());
            if (it != goldByGuild.end()) SendHubGold(p, it->second);
        }
        LOG_INFO("module", "LoomParagon GuildHub: distributed dividends to {} guild(s).", uint32(goldByGuild.size()));
    }
};

void AddSC_mod_loom_paragon_guild_hub()
{
    new npc_loom_guild_hub_curator();
    new LoomGuildHubWorldScript();
}
