/*
 * mod-guild-levels — Path to Luminant implementation.
 */

#include "LuminantMgr.h"
#include "GuildLevelMgr.h"

#include "Config.h"
#include "DatabaseEnv.h"
#include "Item.h"
#include "Log.h"
#include "Mail.h"
#include "ObjectAccessor.h"
#include "ObjectGuid.h"
#include "Player.h"
#include "Random.h"

#include <utility>
#include <vector>

namespace
{
    enum LumRewardType : uint8 { LRT_GOLD = 0, LRT_CURRENCY = 1, LRT_COSMETIC = 2 };

    struct LumReward
    {
        uint8  type;        // LumRewardType
        uint32 refEntry;    // currency item / cosmetic item (ignored for gold)
        uint32 minAmount;
        uint32 maxAmount;
        uint32 weight;
        uint32 minLuminant;
    };

    std::vector<LumReward> g_catalog;

    uint32 CfgU(char const* key, uint32 def) { return sConfigMgr->GetOption<uint32>(key, def); }

    // weighted pick among catalog rows of a type unlocked at <= lumLevel
    LumReward const* PickWeighted(uint8 type, uint32 lumLevel)
    {
        uint32 total = 0;
        for (auto const& r : g_catalog)
            if (r.type == type && r.minLuminant <= lumLevel)
                total += r.weight;
        if (!total)
            return nullptr;

        uint32 roll = urand(1, total);
        for (auto const& r : g_catalog)
        {
            if (r.type == type && r.minLuminant <= lumLevel)
            {
                if (roll <= r.weight)
                    return &r;
                roll -= r.weight;
            }
        }
        return nullptr;
    }

    uint32 RollGold(uint32 lumLevel)
    {
        // config base copper per level + up to +50% jitter; "fluctuating"
        uint32 base = CfgU("LoomGuild.Luminant.GoldBaseCopper", 50000); // 5g
        uint32 flat = base * lumLevel;
        return flat + urand(0, flat / 2);
    }

    std::pair<uint32, uint32> RollCurrency(uint32 lumLevel)
    {
        if (LumReward const* r = PickWeighted(LRT_CURRENCY, lumLevel))
            return { r->refEntry, urand(r->minAmount, std::max(r->minAmount, r->maxAmount)) };
        return { 0, 0 };
    }

    uint32 RollCosmetic(uint32 lumLevel)
    {
        // chance scales with depth, capped; only then pick from the cosmetic pool
        uint32 chance = std::min<uint32>(CfgU("LoomGuild.Luminant.CosmeticBaseChance", 10) + lumLevel, 50);
        if (urand(1, 100) > chance)
            return 0;
        if (LumReward const* r = PickWeighted(LRT_COSMETIC, lumLevel))
            return r->refEntry;
        return 0;
    }

    void AttachItem(MailDraft& draft, CharacterDatabaseTransaction trans, uint32 entry, uint32 count)
    {
        if (!entry || !count)
            return;
        if (Item* it = Item::CreateItem(entry, count, nullptr))
        {
            it->SaveToDB(trans);
            draft.AddItem(it);
        }
    }

    // roll + mail ONE Luminant cache to every member, from the guild leader
    void GrantLuminantCache(uint32 guildId, uint32 lumLevel)
    {
        QueryResult lr = CharacterDatabase.Query("SELECT leaderguid FROM guild WHERE guildid = {}", guildId);
        if (!lr)
            return;
        ObjectGuid::LowType leaderLow = (*lr)[0].Get<uint32>();

        QueryResult mr = CharacterDatabase.Query("SELECT guid FROM guild_member WHERE guildid = {}", guildId);
        if (!mr)
            return;

        uint32 gold                    = RollGold(lumLevel);
        std::pair<uint32, uint32> cur  = RollCurrency(lumLevel);
        uint32 cosmetic                = RollCosmetic(lumLevel);

        std::string subject = "Path to Luminant " + std::to_string(lumLevel);
        std::string body    = "The guild's ascension yields a Luminant Cache. Spoils within.";

        CharacterDatabaseTransaction trans = CharacterDatabase.BeginTransaction();
        do
        {
            ObjectGuid::LowType memberLow = (*mr)[0].Get<uint32>();

            MailDraft draft(subject, body);
            if (gold)
                draft.AddMoney(gold);
            AttachItem(draft, trans, cur.first, cur.second);
            AttachItem(draft, trans, cosmetic, 1);

            ObjectGuid memberGuid = ObjectGuid::Create<HighGuid::Player>(memberLow);
            Player* online = ObjectAccessor::FindConnectedPlayer(memberGuid);
            MailReceiver receiver = online ? MailReceiver(online, memberLow) : MailReceiver(memberLow);

            draft.SendMailTo(trans, receiver,
                             MailSender(MAIL_NORMAL, leaderLow, MAIL_STATIONERY_DEFAULT),
                             MAIL_CHECK_MASK_COPIED);
        } while (mr->NextRow());
        CharacterDatabase.CommitTransaction(trans);

        LOG_INFO("module.guildlevels", "Luminant: guild {} reached Luminant {} (caches mailed)", guildId, lumLevel);
    }
}

namespace Luminant
{
    bool Enabled() { return CfgU("LoomGuild.Luminant.Enable", 1) != 0; }

    uint32 XpPerLevel()
    {
        return std::max<uint32>(1, CfgU("LoomGuild.Luminant.XpPerLevel", 5000000));
    }

    uint32 OverflowLevel(uint64 totalXp)
    {
        uint64 cap = GuildLevelMgr::CumulativeXpForLevel(GuildLevelMgr::MaxGuildLevel());
        if (totalXp <= cap)
            return 0;
        return static_cast<uint32>((totalXp - cap) / XpPerLevel());
    }

    uint64 XpIntoLuminant(uint64 totalXp)
    {
        uint64 cap = GuildLevelMgr::CumulativeXpForLevel(GuildLevelMgr::MaxGuildLevel());
        if (totalXp <= cap)
            return 0;
        return (totalXp - cap) % XpPerLevel();
    }

    uint64 XpForNextLuminant() { return XpPerLevel(); }

    void ProcessGuildXp(uint32 guildId)
    {
        if (!Enabled())
            return;

        GuildProgressState st;
        if (!sGuildLevelMgr->LoadProgress(guildId, st))
            return;
        if (st.level < GuildLevelMgr::MaxGuildLevel())
            return; // not at the cap yet — nothing to do

        uint32 newLum = OverflowLevel(st.xp);

        uint32 prevLum = 0;
        if (QueryResult q = CharacterDatabase.Query(
                "SELECT luminant_level FROM loom_guild_progress WHERE guildid = {}", guildId))
            prevLum = (*q)[0].Get<uint32>();

        if (newLum <= prevLum)
            return;

        // Mail at most MaxCatchup caches in one event (avoids a mail flood on a
        // big XP injection); the counter still advances to the true level.
        uint32 cap  = std::max<uint32>(1, CfgU("LoomGuild.Luminant.MaxCatchup", 5));
        uint32 to   = newLum;
        uint32 from = prevLum + 1;
        if (to - from + 1 > cap)
            from = to - cap + 1;

        for (uint32 lvl = from; lvl <= to; ++lvl)
            GrantLuminantCache(guildId, lvl);

        CharacterDatabase.Execute(
            "UPDATE loom_guild_progress SET luminant_level = {} WHERE guildid = {}", newLum, guildId);
    }

    void ReloadCatalog()
    {
        g_catalog.clear();
        QueryResult res = WorldDatabase.Query(
            "SELECT reward_type, ref_entry, min_amount, max_amount, weight, min_luminant "
            "FROM luminant_reward_catalog WHERE enabled = 1");
        if (!res)
            return;
        do
        {
            Field* f = res->Fetch();
            LumReward r;
            r.type        = f[0].Get<uint8>();
            r.refEntry    = f[1].Get<uint32>();
            r.minAmount   = f[2].Get<uint32>();
            r.maxAmount   = f[3].Get<uint32>();
            r.weight      = f[4].Get<uint32>();
            r.minLuminant = f[5].Get<uint32>();
            if (r.weight)
                g_catalog.push_back(r);
        } while (res->NextRow());

        LOG_INFO("module.guildlevels", "Luminant: loaded {} reward catalog rows", g_catalog.size());
    }
}
