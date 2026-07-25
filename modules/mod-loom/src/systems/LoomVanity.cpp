/*
 * mod-loom — LoomVanity.cpp
 *
 * AD-22: unified VANITY COLLECTION aggregator. The four vanity domains used to be
 * siloed — transmog/illusion (LoomCollections), companions + toys (LoomEmporium
 * ledgers account_loom_companions / account_loom_toys), and mounts (LoomMounts,
 * now account-scoped via account_loom_mounts). This unit READS the companion/toy/
 * mount ledgers + the Emporium catalog (the curated companion/toy universe) and
 * pushes ONE owned-set + progress counts to the CoffingQuest_Vanity grid. It owns
 * no state and applies nothing — acquisition stays in the Emporium/Bazaar/loot
 * hooks, summon/use stays client-side; this is a read-only collection surface.
 *
 *   CS 2006 REQUEST_VANITY_COLLECTION  ""  ->  SS 2006 SEND_VANITY_COLLECTION
 *     "<compOwned>/<compTotal>,<toyOwned>/<toyTotal>,<mountOwned>|"
 *     "C:<entry>:<0|1> ...;T:<entry>:<0|1> ...;M:<spellId> ..."
 *   C/T = full catalog entry + owned flag (so the grid shows owned AND unowned);
 *   M   = the account's owned mount spell ids (client resolves name/icon).
 */
#include "LoomComm.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Item.h"
#include "Log.h"
#include "ObjectGuid.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "WorldSession.h"
#include <sstream>
#include <string>
#include <unordered_set>
#include <vector>

namespace
{
    bool g_enabled = true;

    // Cached curated companion/toy item universes (Emporium catalog cat 7 / 6), for
    // the O(1) earn-from-loot membership test. Loaded once at startup.
    std::unordered_set<uint32> g_companionItems;
    std::unordered_set<uint32> g_toyItems;

    uint32 Acct(Player* p) { return p->GetSession()->GetAccountId(); }

    // The curated companion/toy universe = the Emporium catalog rows for a category
    // (6 Toys / 7 Companions; mounts come from account_loom_mounts, category 5 is
    // reserved/unshipped). cosmetic_id is the item entry that lands in
    // account_loom_companions / _toys on acquisition.
    std::vector<uint32> CatalogEntries(uint8 category)
    {
        std::vector<uint32> out;
        if (QueryResult r = WorldDatabase.Query(
                "SELECT cosmetic_id FROM mod_loom_emporium_catalog WHERE category = {} "
                "ORDER BY sort_order, entry", uint32(category)))
            do { out.push_back(r->Fetch()[0].Get<uint32>()); } while (r->NextRow());
        return out;
    }

    std::unordered_set<uint32> OwnedItems(char const* table, uint32 account)
    {
        std::unordered_set<uint32> s;
        // table is a compile-time literal (never client input) — safe to format.
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT item_entry FROM {} WHERE account = {}", table, account))
            do { s.insert(r->Fetch()[0].Get<uint32>()); } while (r->NextRow());
        return s;
    }

    std::vector<uint32> OwnedMounts(uint32 account)
    {
        std::vector<uint32> out;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT spell_id FROM account_loom_mounts WHERE account = {} ORDER BY spell_id", account))
            do { out.push_back(r->Fetch()[0].Get<uint32>()); } while (r->NextRow());
        return out;
    }

    void PushVanity(Player* p)
    {
        if (!p || !p->GetSession())
            return;
        uint32 account = Acct(p);

        std::vector<uint32> comps  = CatalogEntries(7);
        std::vector<uint32> toys   = CatalogEntries(6);
        std::unordered_set<uint32> ownComp = OwnedItems("account_loom_companions", account);
        std::unordered_set<uint32> ownToy  = OwnedItems("account_loom_toys", account);
        std::vector<uint32> mounts = OwnedMounts(account);

        uint32 compOwned = 0, toyOwned = 0;
        std::ostringstream cBody, tBody, mBody;
        for (uint32 e : comps) { bool o = ownComp.count(e) != 0; if (o) ++compOwned; cBody << e << ':' << (o ? 1 : 0) << ' '; }
        for (uint32 e : toys)  { bool o = ownToy.count(e)  != 0; if (o) ++toyOwned;  tBody << e << ':' << (o ? 1 : 0) << ' '; }
        for (uint32 s : mounts) mBody << s << ' ';

        std::ostringstream body;
        body << compOwned << '/' << comps.size() << ','
             << toyOwned  << '/' << toys.size()  << ','
             << mounts.size() << '|'
             << "C:" << cBody.str() << ';'
             << "T:" << tBody.str() << ';'
             << "M:" << mBody.str();
        Loom::Send(p, 2006, body.str());
    }

    void OnVanityReq(Player* p, std::string const&) { if (p) PushVanity(p); }

    void LoadCatalogs()
    {
        g_companionItems.clear();
        g_toyItems.clear();
        for (uint32 e : CatalogEntries(7)) g_companionItems.insert(e);
        for (uint32 e : CatalogEntries(6)) g_toyItems.insert(e);
        LOG_INFO("module", "mod-loom: vanity catalogs loaded ({} companions, {} toys).",
                 uint32(g_companionItems.size()), uint32(g_toyItems.size()));
    }

    // AD-22 earn-from-loot: when a player acquires a curated companion/toy ITEM
    // (loot/store/craft/quest), record it account-wide so it lights up in the
    // vanity grid — the loot mirror of the Emporium purchase path. Mounts earn via
    // the LoomMounts OnPlayerLearnSpell hook.
    void CollectVanityItem(Player* player, Item* item)
    {
        if (!g_enabled || !player || !player->GetSession() || !item)
            return;
        uint32 entry = item->GetEntry();
        char const* table = nullptr;
        if (g_companionItems.count(entry))
            table = "account_loom_companions";
        else if (g_toyItems.count(entry))
            table = "account_loom_toys";
        if (!table)
            return;
        uint32 account = Acct(player);
        CharacterDatabase.Execute(
            "INSERT IGNORE INTO {} (account, item_entry) VALUES ({}, {})", table, account, entry);
        PushVanity(player);   // refresh the grid (newly-owned)
    }
}

// Push the unified vanity collection on login (the panel also requests on open).
class LoomVanityPlayerScript : public PlayerScript
{
public:
    LoomVanityPlayerScript() : PlayerScript("LoomVanityPlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (g_enabled && player)
            PushVanity(player);
    }

    // Earn-from-loot: record curated companion/toy items on any acquisition path.
    void OnPlayerStoreNewItem(Player* player, Item* item, uint32 /*count*/) override   { CollectVanityItem(player, item); }
    void OnPlayerLootItem(Player* player, Item* item, uint32 /*count*/, ObjectGuid)     override { CollectVanityItem(player, item); }
    void OnPlayerCreateItem(Player* player, Item* item, uint32 /*count*/) override      { CollectVanityItem(player, item); }
    void OnPlayerQuestRewardItem(Player* player, Item* item, uint32 /*count*/) override { CollectVanityItem(player, item); }
};

class LoomVanityWorldScript : public WorldScript
{
public:
    LoomVanityWorldScript() : WorldScript("LoomVanityWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.Vanity.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        LOG_INFO("module", "mod-loom: vanity collection {}.", g_enabled ? "ENABLED" : "DISABLED");
        if (!g_enabled)
            return;
        Loom::RegisterHandler(2006, OnVanityReq);
    }

    void OnStartup() override
    {
        if (g_enabled)
            LoadCatalogs();
    }
};

void AddSC_loom_vanity()
{
    new LoomVanityPlayerScript();
    new LoomVanityWorldScript();
}
