/*
 * CoffingQuest — mod-loom — LoomStronghold.cpp
 *
 * Server responder for the guild-stronghold UI (client CoffingQuest_Stronghold /
 * LoomStronghold.lua). Runs over the shared AAM0x9 / Loom transport (NOT the old
 * bespoke "LMSTRH" prefix) — opcodes 2420-2422.
 *
 * It is a cross-system aggregator + ledger:
 *   • guild level / XP / today / week / Luminant   ← mod-guild-levels (GuildLevelMgr + Luminant)
 *   • Coins / Souls treasury                        ← mod-guild-village (header-only LoomTreasury on gv_currency)
 *   • upgrade / production / expedition catalogs     ← mod-guild-village customs tables
 *   • level-gated guild perks                        ← CoffingPerks milestones (hardcoded to match GuildPerks_Coffing.h)
 *
 * Wire (one SS opcode 2420 carries newline-joined protocol lines; the client
 * splits on '\n' and parses each — the same HDR/BEG/ROW/END/MSG line protocol the
 * client already understood, just delivered over the proven Loom transport which
 * auto-chunks large payloads):
 *
 *   Client -> Server
 *     2420 REQUEST_STRONGHOLD_STATE     ""                 -> full dump
 *     2421 REQUEST_STRONGHOLD_DEPOSIT   "<cur>|<amt>"      cur 1=Coins 2=Souls
 *     2422 REQUEST_STRONGHOLD_ACTION    "UPG|<key>" | "PROD|<id>" | "EXP|<slot>"
 *
 *   Server -> Client (opcode 2420, newline-joined lines)
 *     HDR|<guild>|<level>|<xp>|<xpMax>|<coins>|<souls>|<today>|<week>|<luminant>
 *     BEG|<sect>            sect: upg|prod|exp|perk  (sent in THAT order)
 *     ROW|<sect>|<id>|<name>|<cost>|<state>
 *     END|<sect>           the client commits only after END|perk (the last section)
 *     MSG|<text>
 *
 * Purchasing (UPG/PROD/EXP) is intentionally routed to the in-village steward NPC
 * for now (it requires mod-guild-village's apply logic — spawning trainers, etc.);
 * the panel is the guild's ledger + the member-deposit flow. Because the catalogs
 * were re-costed to Coins (gv_currency.material1) and LoomTreasury reads the same
 * column, the NPC purchase and this panel show/spend the SAME Coins.
 */

#include "Chat.h"
#include "Config.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Guild.h"
#include "GuildMgr.h"
#include "Log.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "ScriptMgr.h"

#include <algorithm>
#include <cstdlib>
#include <optional>
#include <sstream>
#include <string>
#include <unordered_set>
#include <vector>

#include "LoomComm.h"        // AAM0x9 transport (Loom::Send / RegisterHandler)
#include "GuildLevelMgr.h"   // mod-guild-levels: guild level + XP
#include "LuminantMgr.h"     // mod-guild-levels: post-25 Luminant overflow
#include "gv_common.h"       // mod-guild-village: header-only LoomTreasury + Table()

namespace
{
    // Opcodes (mirror LoomComm.h documented values; passed as uint32).
    enum : uint32
    {
        CS_STATE   = 2420,
        CS_DEPOSIT = 2421,
        CS_ACTION  = 2422,
        SS_DUMP    = 2420,
    };

    constexpr uint32 ITEM_COINS = 1297307; // Ser Coffington's Coins (bulk)
    constexpr uint32 ITEM_SOULS = 98462;   // Souls of CoffingQuest (rare)

    // Strip the line-protocol delimiters from free text so a label can't break
    // the framing (fields split on '|', lines on '\n').
    std::string San(std::string s)
    {
        for (char& c : s)
            if (c == '|' || c == '\n' || c == '\r' || c == '\t')
                c = ' ';
        return s;
    }

    void SendDump(Player* p, std::string const& body) { Loom::Send(p, SS_DUMP, body); }
    void SendMsg(Player* p, std::string const& text)   { SendDump(p, "MSG|" + San(text)); }

    // ── Section builders ─────────────────────────────────────────────────────
    void AppendUpgrades(std::ostringstream& out, uint32 guildId)
    {
        out << "\nBEG|upg";

        std::unordered_set<std::string> owned;
        if (QueryResult o = WorldDatabase.Query(
                "SELECT expansion_key FROM {} WHERE guildId={}",
                GuildVillage::Table("loom_stronghold_upgrades"), guildId))
            do { owned.insert(o->Fetch()[0].Get<std::string>()); } while (o->NextRow());

        if (QueryResult r = WorldDatabase.Query(
                "SELECT id, expansion_key, expansion_key_required, label_en, cost_material1 "
                "FROM {} WHERE enabled=1 ORDER BY sort_order, id",
                GuildVillage::Table("loom_stronghold_upgrade_catalog")))
        {
            do
            {
                Field* f = r->Fetch();
                std::string key   = f[1].Get<std::string>();
                std::string req   = f[2].Get<std::string>();   // NULL -> ""
                std::string label = f[3].Get<std::string>();
                uint32      cost  = f[4].Get<uint32>();
                if (key.empty())
                    continue;
                if (label.empty())
                    label = key;

                bool isOwned = owned.count(key) != 0;
                std::string state = isOwned ? "owned" : "";
                std::string costStr = std::to_string(cost) + " Coins";
                if (!isOwned && !req.empty() && !owned.count(req))
                    costStr = std::to_string(cost) + " Coins (needs " + req + ")";

                // id field = the expansion_key (the client routes "UPG|<key>").
                out << "\nROW|upg|" << San(key) << "|" << San(label) << "|" << San(costStr) << "|" << state;
            } while (r->NextRow());
        }
        out << "\nEND|upg";
    }

    void AppendProduction(std::ostringstream& out)
    {
        out << "\nBEG|prod";
        if (QueryResult r = WorldDatabase.Query(
                "SELECT id, label_en, cost_material1 FROM {} ORDER BY sort_order, id",
                GuildVillage::Table("loom_stronghold_production_catalog")))
        {
            do
            {
                Field* f = r->Fetch();
                uint32      id    = f[0].Get<uint32>();
                std::string label = f[1].Get<std::string>();
                uint32      cost  = f[2].Get<uint32>();
                if (label.empty())
                    label = "Production #" + std::to_string(id);
                out << "\nROW|prod|" << id << "|" << San(label) << "|" << (std::to_string(cost) + " Coins") << "|";
            } while (r->NextRow());
        }
        out << "\nEND|prod";
    }

    void AppendExpeditions(std::ostringstream& out)
    {
        out << "\nBEG|exp";
        if (QueryResult r = WorldDatabase.Query(
                "SELECT slot, label_en, cost_mat1, cost_gold, successChance FROM {} ORDER BY slot",
                GuildVillage::Table("loom_stronghold_expedition_catalog")))
        {
            do
            {
                Field* f = r->Fetch();
                uint32      slot  = f[0].Get<uint32>();
                std::string label = f[1].Get<std::string>();
                uint32      cost  = f[2].Get<uint32>();
                uint32      gold  = f[3].Get<uint32>();
                uint32      succ  = f[4].Get<uint32>();
                if (label.empty())
                    label = "Expedition slot " + std::to_string(slot);
                std::string costStr = std::to_string(cost) + " Coins";
                if (gold)
                    costStr += " + " + std::to_string(gold / 10000) + "g";
                costStr += " · " + std::to_string(succ) + "%";
                out << "\nROW|exp|" << slot << "|" << San(label) << "|" << San(costStr) << "|";
            } while (r->NextRow());
        }
        out << "\nEND|exp";
    }

    void AppendPerks(std::ostringstream& out, uint32 guildLevel)
    {
        // Mirrors GuildPerks_Coffing.h milestones (CoffingPerks namespace).
        struct PerkInfo { uint32 level; char const* name; char const* effect; };
        static PerkInfo const PERKS[] = {
            {  3, "Industrious Halls",    "Stronghold production +10%" },
            {  7, "Stormwardens",         "Manastorm affix damage -10%" },
            {  9, "Attuned Forge",        "Mystic Catalyst tier-ups -15%" },
            { 11, "Resonant Bloodline",   "Echo drop rate +15% in Manastorm" },
            { 12, "Tempest Tithe",        "10% of members' Manastorm income feeds the treasury" },
            { 13, "Shared Codex",         "Ability/Talent Essence -10%" },
            { 17, "Veteran Expeditioners","Expedition success +10" },
            { 19, "Guild Collectors",     "25% chance a Vanity unlock shares guild-wide" },
            { 21, "War Chest",            "Daily Coins stipend (level x50) into the treasury" },
            { 23, "Echo Surge",           "Guild members gain bonus Perk XP siphon" },
            { 24, "Master Enchanters",    "10% chance a Catalyst tier-up grants +2" },
        };
        // Echo Surge's effect text reflects the configured siphon bonus % (Loom.Stronghold.EchoSurge.SiphonBonusPct,
        // the same key LoomPerks reads). Built once so the panel matches whatever the server is actually granting.
        int echoSurgePct = int(sConfigMgr->GetOption<float>("Loom.Stronghold.EchoSurge.SiphonBonusPct", 5.0f) + 0.5f);
        std::string echoSurgeEffect = "Guild members gain +" + std::to_string(echoSurgePct) + "% Perk XP siphon";
        out << "\nBEG|perk";
        for (PerkInfo const& p : PERKS)
        {
            char const* effect = (p.level == 23) ? echoSurgeEffect.c_str() : p.effect;
            std::string cost  = "Lv " + std::to_string(p.level) + " · " + effect;
            std::string state = (guildLevel >= p.level) ? "unlocked" : "locked";
            out << "\nROW|perk|" << p.level << "|" << San(p.name) << "|" << San(cost) << "|" << state;
        }
        out << "\nEND|perk";
    }

    // ── Full state dump ──────────────────────────────────────────────────────
    void SendState(Player* player)
    {
        if (!player)
            return;
        uint32 guildId = player->GetGuildId();
        // P1.1 diagnostic (INFO so it prints without a debug logger): the next
        // /stronghold in-game will print exactly which branch ran + the dump size.
        LOG_INFO("module", "[Stronghold] SendState player={} guildId={}", player->GetName(), guildId);
        if (!guildId)
        {
            LOG_INFO("module", "[Stronghold] no-guild branch -> MSG only (panel will be empty)");
            SendMsg(player, "You must be in a guild to access the Stronghold.");
            return;
        }

        std::string guildName = "—";
        if (Guild* g = sGuildMgr->GetGuildById(guildId))
            guildName = g->GetName();

        sGuildLevelMgr->EnsureProgressRow(guildId);
        GuildProgressState st{};
        sGuildLevelMgr->LoadProgress(guildId, st);

        uint32 level    = st.level;
        uint32 luminant = (Luminant::Enabled() ? Luminant::OverflowLevel(st.xp) : 0u);
        uint64 xpCur    = 0;
        uint64 xpMax    = 1;
        if (luminant > 0)
        {
            level = 25;                              // pinned at cap; overflow drives Luminant
            xpCur = Luminant::XpIntoLuminant(st.xp);
            xpMax = std::max<uint64>(1, Luminant::XpForNextLuminant());
        }
        else
        {
            uint64 base = GuildLevelMgr::CumulativeXpForLevel(uint8(level));
            uint64 next = GuildLevelMgr::CumulativeXpForLevel(uint8(level + 1));
            xpCur = (st.xp > base) ? (st.xp - base) : 0;
            xpMax = (next > base) ? (next - base) : 1;
        }

        GuildVillage::LoomTreasury::EnsureRow(guildId);
        std::optional<GuildVillage::LoomTreasury::Balance> bal = GuildVillage::LoomTreasury::Get(guildId);
        uint64 coins = bal ? bal->bulk : 0;
        uint64 souls = bal ? bal->rare : 0;

        std::ostringstream out;
        out << "HDR|" << San(guildName) << "|" << level << "|" << xpCur << "|" << xpMax
            << "|" << coins << "|" << souls << "|" << st.todayXp << "|" << st.weekXp << "|" << luminant;

        AppendUpgrades(out, guildId);
        AppendProduction(out);
        AppendExpeditions(out);
        AppendPerks(out, level);

        std::string dump = out.str();
        LOG_INFO("module", "[Stronghold] dump guildId={} {} bytes, {} lines", guildId,
                 uint32(dump.size()), uint32(std::count(dump.begin(), dump.end(), '\n') + 1));
        SendDump(player, dump);
    }

    // ── Handlers ─────────────────────────────────────────────────────────────
    void OnReqState(Player* player, std::string const& /*body*/)
    {
        SendState(player);
    }

    // "<cur>|<amt>" — deposit the member's own Coins/Souls into the treasury.
    void OnDeposit(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 guildId = player->GetGuildId();
        if (!guildId)
        {
            SendMsg(player, "You must be in a guild to deposit.");
            return;
        }

        std::vector<std::string> p = Loom::Split(body, '|');
        uint32 cur = (p.size() > 0) ? uint32(strtoul(p[0].c_str(), nullptr, 10)) : 0;
        uint32 amt = (p.size() > 1) ? uint32(strtoul(p[1].c_str(), nullptr, 10)) : 0;
        if (cur != 1 && cur != 2) { SendMsg(player, "Unknown currency."); return; }
        if (amt == 0)             { SendMsg(player, "Nothing to deposit."); return; }

        uint32 itemId = (cur == 1) ? ITEM_COINS : ITEM_SOULS;
        char const* label = (cur == 1) ? "Coins" : "Souls";
        uint32 have = player->GetItemCount(itemId, false);
        if (have < amt)
        {
            SendMsg(player, std::string("You only have ") + std::to_string(have) + " " + label + ".");
            SendState(player);
            return;
        }

        player->DestroyItemCount(itemId, amt, true);
        GuildVillage::LoomTreasury::EnsureRow(guildId);
        if (cur == 1) GuildVillage::LoomTreasury::AddBulk(guildId, amt);
        else          GuildVillage::LoomTreasury::AddRare(guildId, amt);

        LOG_INFO("module", "LoomStronghold: {} deposited {} {} to guild {}.",
                 player->GetName(), amt, label, guildId);
        SendMsg(player, std::string("Deposited ") + std::to_string(amt) + " " + label + " to the treasury.");
        SendState(player);
    }

    // "UPG|<key>" / "PROD|<id>" / "EXP|<slot>" — purchasing is routed to the in-
    // village steward NPC for now (needs the village apply logic). Acknowledge +
    // refresh so the panel stays a coherent ledger.
    void OnAction(Player* player, std::string const& /*body*/)
    {
        if (!player)
            return;
        SendMsg(player, "Build upgrades, production and expeditions at your stronghold's steward NPC — "
                        "this panel is your guild's ledger, perks and the member-deposit. (In-panel "
                        "purchasing is coming.)");
        SendState(player);
    }

    class LoomStrongholdWorldScript : public WorldScript
    {
    public:
        LoomStrongholdWorldScript() : WorldScript("LoomStrongholdWorldScript") {}

        void OnStartup() override
        {
            Loom::RegisterHandler(CS_STATE,   OnReqState);
            Loom::RegisterHandler(CS_DEPOSIT, OnDeposit);
            Loom::RegisterHandler(CS_ACTION,  OnAction);
            LOG_INFO("module", "LoomStronghold: AAM0x9 handlers registered (2420 state / 2421 deposit / 2422 action).");
        }
    };
}

void AddSC_loom_stronghold()
{
    new LoomStrongholdWorldScript();
}
