#pragma once

#include "Configuration/Config.h"
#include "DataMap.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include "StringFormat.h"

#include <algorithm>
#include <cctype>
#include <optional>
#include <string>
#include <string_view>
#include <unordered_set>
#include <utility>

namespace GuildVillage
{
    namespace LogCategory
    {
        inline constexpr char const* Root = "guildvillage";
        inline constexpr char const* Purchase = "guildvillage.purchase";
        inline constexpr char const* Action = "guildvillage.action";
        inline constexpr char const* Trigger = "guildvillage.trigger";
        inline constexpr char const* Cleanup = "guildvillage.cleanup";
        inline constexpr char const* Command = "guildvillage.command";
        inline constexpr char const* Teleport = "guildvillage.teleport";
        inline constexpr char const* Upgrade = "guildvillage.upgrade";
        inline constexpr char const* GM = "guildvillage.gm";
        inline constexpr char const* Customs = "guildvillage.customs";
    }

    struct GVPhaseData : public DataMap::Base
    {
        uint32 phaseMask = 0;
    };

    inline bool IsSingleBitPhaseMask(uint32 phaseMask)
    {
        return phaseMask && !(phaseMask & (phaseMask - 1));
    }

    inline bool IsUsableVillagePhaseMask(uint32 phaseMask)
    {
        return IsSingleBitPhaseMask(phaseMask) && phaseMask != 1;
    }

    inline uint32 GuildVillagePhaseCapacity()
    {
        return 31;
    }

    inline std::optional<uint32> FindFreeVillagePhaseMask(std::unordered_set<uint32> const& usedMasks)
    {
        for (uint32 bit = 1; bit < 32; ++bit)
        {
            uint32 phaseMask = uint32(1) << bit;
            if (usedMasks.find(phaseMask) == usedMasks.end())
                return phaseMask;
        }

        return std::nullopt;
    }

    inline std::string DatabaseName()
    {
        std::string databaseName =
            sConfigMgr->GetOption<std::string>("LoomStronghold.Database.Name", "customs");

        databaseName.erase(
            std::remove_if(databaseName.begin(), databaseName.end(),
                [](unsigned char ch) { return std::isspace(ch); }),
            databaseName.end());

        if (databaseName.empty())
            return "customs";

        return databaseName;
    }

    inline bool AutoCreateDatabase()
    {
        return sConfigMgr->GetOption<bool>("LoomStronghold.Database.AutoCreate", false);
    }

    // CoffingQuest cross-faction guildhub: when enabled, upgrade purchases and
    // village content ignore the purchaser's faction (every upgrade, including
    // both factions' city portals, is available to any guild member) and stock
    // service NPCs spawned on the village map are made friendly to all (see
    // guild_village_crossfaction.cpp). Pair with AllowTwoSide.Interaction.Guild=1.
    inline bool CrossFactionEnabled()
    {
        return sConfigMgr->GetOption<bool>("LoomStronghold.CrossFaction.Enable", true);
    }

    inline std::string QuoteIdentifier(std::string const& identifier)
    {
        std::string quoted;
        quoted.reserve(identifier.size() + 2);
        quoted.push_back('`');

        for (char ch : identifier)
        {
            if (ch == '`')
                quoted.push_back('`');

            quoted.push_back(ch);
        }

        quoted.push_back('`');
        return quoted;
    }

    inline std::string QuotedDatabaseName()
    {
        return QuoteIdentifier(DatabaseName());
    }

    inline std::string Table(std::string_view tableName)
    {
        return QuotedDatabaseName() + "." + QuoteIdentifier(std::string(tableName));
    }

    // ── LoomStronghold treasury (CoffingQuest model A) ───────────────────────
    // The village's 4-material gv_currency wallet is repurposed in place to a
    // two-currency Ascension economy — material1 = bulk (Ser Coffington's Coins,
    // item 1297307), material2 = rare (Souls of CoffingQuest, item 98462), 3/4
    // unused. This helper is the clean Coins/Souls API the NEW code (member
    // deposit, the LMSTRH responder) uses; the existing village logic keeps using
    // material1..4 directly on the SAME table. uint64 throughout (bulk can exceed
    // 4.29B). Backed by gv_currency so nothing else has to change.
    namespace LoomTreasury
    {
        struct Balance { uint64 bulk = 0; uint64 rare = 0; };

        inline void EnsureRow(uint32 guildId)
        {
            WorldDatabase.Execute(
                "INSERT IGNORE INTO {} (guildId, material1, material2, material3, material4, last_update) "
                "VALUES ({}, 0, 0, 0, 0, NOW())", Table("loom_stronghold_currency"), guildId);
        }

        inline std::optional<Balance> Get(uint32 guildId)
        {
            if (QueryResult q = WorldDatabase.Query(
                    "SELECT material1, material2 FROM {} WHERE guildId={}", Table("loom_stronghold_currency"), guildId))
            {
                Field* f = q->Fetch();
                return Balance{ f[0].Get<uint64>(), f[1].Get<uint64>() };
            }
            return std::nullopt;
        }

        // Atomic spend: BOTH balances must cover their cost or nothing is deducted.
        inline bool Spend(uint32 guildId, uint64 bulkCost, uint64 rareCost)
        {
            std::optional<Balance> bal = Get(guildId);
            if (!bal || bal->bulk < bulkCost || bal->rare < rareCost)
                return false;
            WorldDatabase.Execute(
                "UPDATE {} SET material1 = material1 - {}, material2 = material2 - {}, last_update = NOW() "
                "WHERE guildId = {}", Table("loom_stronghold_currency"), bulkCost, rareCost, guildId);
            return true;
        }

        inline void AddBulk(uint32 guildId, uint64 amount)
        {
            if (!amount) return;
            WorldDatabase.Execute(
                "UPDATE {} SET material1 = material1 + {}, last_update = NOW() WHERE guildId = {}",
                Table("loom_stronghold_currency"), amount, guildId);
        }

        inline void AddRare(uint32 guildId, uint64 amount)
        {
            if (!amount) return;
            WorldDatabase.Execute(
                "UPDATE {} SET material2 = material2 + {}, last_update = NOW() WHERE guildId = {}",
                Table("loom_stronghold_currency"), amount, guildId);
        }

        // Credit bulk but clamp to a cap (cap 0 = uncapped). Returns true if the cap
        // was hit. (The existing per-material loot/production caps still apply too;
        // this is the NEW-code convenience path.)
        inline bool AddBulkCapped(uint32 guildId, uint64 amount, uint64 cap)
        {
            if (!amount) return false;
            if (cap == 0) { AddBulk(guildId, amount); return false; }
            std::optional<Balance> bal = Get(guildId);
            uint64 cur = bal ? bal->bulk : 0;
            if (cur >= cap) return true;
            uint64 add = std::min<uint64>(amount, cap - cur);
            AddBulk(guildId, add);
            return add < amount;
        }

        inline uint64 BulkCap()  { return sConfigMgr->GetOption<uint64>("LoomStronghold.CurrencyCap.Material1", 0); }
        inline uint32 BulkItemId() { return sConfigMgr->GetOption<uint32>("LoomStronghold.BulkItemId", 1297307); }
        inline uint32 RareItemId() { return sConfigMgr->GetOption<uint32>("LoomStronghold.RareItemId", 98462); }
    }

}
