/*
 * mod-loom — LoomLootFilter.cpp   (see LoomLootFilter.h)
 *
 * Account-wide Auto-Loot + Loot Filter (the Synastria "Lootfilter", greenfield on CoffingQuest —
 * Synastria's is client-native, so this is a fresh server-authoritative rule engine + a LoomPanel
 * client). When enabled, every item the player loots is classified into a CATEGORY and the account's
 * chosen ACTION for that category is applied immediately (keep / destroy / sell / bank-to-vault).
 *
 * Hook: PlayerScript::OnPlayerLootItem (post-loot — the item is already in bags; we react). True
 * "auto-loot everything" is the client autoloot CVar (the "Loot Enemies" toggle); this engine owns
 * the DISPOSITION (what happens to each looted item).
 *
 * Categories (match the client Lootfilter panel). Standard ones classify from item fields; the
 * CQ-SPECIFIC ones (Attunable / Forged BoE / Mythic BoE / Bounty / Armor Tokens / Hunter Loot) are
 * recognized but INERT here until their owning systems flag items — so their rules never fire yet.
 *
 * Wire (LoomComm.h):
 *   CS 64 REQUEST_LOOTFILTER_STATE  ""                 -> SS 112
 *   CS 65 REQUEST_LOOTFILTER_SET    "<payload>"        save + apply (full-submission, like perks)
 *   SS 112 SEND_LOOTFILTER_STATE    "<payload>"
 *   SS 113 SEND_LOOTFILTER_RESULT   "1,<msg>" | "0,<msg>"
 * payload = "en,lootEnemies,herb,mining,skin,chests,autoRB,showDestroyed,dontDestroy;a1,a2,...,a13"
 *   (9 toggle bits ; 13 per-category actions 0=keep 1=destroy 2=sell 3=bank)
 *
 * Persistence is account-wide in characters.account_loom_lootfilter (one TEXT payload row); the
 * parsed filter is cached per account in memory and consulted on every loot.
 */
#include "LoomLootFilter.h"
#include "LoomLootRouting.h"
#include "LoomItemTracker.h"   // LoomItemTracker_IsTracked() — never auto-dispose a tracked item
#include "LoomAttunement.h"    // Loom::Attunement::IsGateAttunable / IsEntryAttuned — CAT_ATTUNABLE
#include "LoomComm.h"
#include "Chat.h"
#include "Creature.h"
#include "Group.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Item.h"
#include "ItemTemplate.h"
#include "Log.h"
#include "ObjectAccessor.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "World.h"
#include "WorldSession.h"
#include <algorithm>
#include <array>
#include <cstdlib>
#include <sstream>
#include <string>
#include <unordered_map>
#include <vector>

namespace
{
    bool g_enabled = true;
    // Master gate for the player-own-kill auto-loot path. DEFAULT ON, but it only ever fires when the
    // account's per-account `lootEnemies` Loot-Filter bit is ALSO on (and that bit defaults OFF), so no
    // one's looting changes unless they opt in. This knob lets an admin hard-disable the whole feature.
    bool g_playerAutoLoot = true;

    enum Category : uint8 {
        CAT_NONE = 0, CAT_QUEST = 1, CAT_PROFESSION = 2, CAT_ATTUNABLE = 3, CAT_BOUNTY = 4,
        CAT_ARMOR_TOKEN = 5, CAT_RECIPE = 6, CAT_LOCKBOX = 7, CAT_FORGED_BOE = 8, CAT_MYTHIC_BOE = 9,
        CAT_KEYS = 10, CAT_LEGENDARY = 11, CAT_SELL_JUNK = 12, CAT_HUNTER_LOOT = 13, CAT_MAX = 14
    };
    enum Action : uint8 { ACT_KEEP = 0, ACT_DESTROY = 1, ACT_SELL = 2, ACT_BANK = 3 };

    struct Filter
    {
        bool loaded = false;
        bool enabled = false;
        bool lootEnemies = true, herb = true, mining = true, skinning = true, chests = true;
        bool autoRB = true, showDestroyed = true, dontDestroy = false;
        std::array<uint8, CAT_MAX> action{};   // per-category action; default below
        Filter() { action.fill(ACT_KEEP); }
    };

    std::unordered_map<uint32, Filter> g_cache;   // accountId -> parsed filter

    uint32 AccountOf(Player* p) { return p && p->GetSession() ? p->GetSession()->GetAccountId() : 0; }

    // Documented DEFAULT actions (user-approved): poor junk auto-sells; trade goods auto-bank to the
    // vault when Auto-RB is on; everything else is kept. CQ-specific cats default to KEEP (inert).
    Filter DefaultFilter()
    {
        Filter f;
        f.enabled = false;            // opt-in; off until the player enables it in the panel
        f.action[CAT_SELL_JUNK]  = ACT_SELL;
        f.action[CAT_PROFESSION] = ACT_BANK;   // honored only while autoRB is on (see Apply)
        return f;
    }

    std::string Serialize(Filter const& f)
    {
        std::ostringstream o;
        o << (f.enabled?1:0) << ',' << (f.lootEnemies?1:0) << ',' << (f.herb?1:0) << ','
          << (f.mining?1:0) << ',' << (f.skinning?1:0) << ',' << (f.chests?1:0) << ','
          << (f.autoRB?1:0) << ',' << (f.showDestroyed?1:0) << ',' << (f.dontDestroy?1:0) << ';';
        for (uint8 c = 1; c < CAT_MAX; ++c) { if (c > 1) o << ','; o << uint32(f.action[c]); }
        return o.str();
    }

    Filter Parse(std::string const& payload)
    {
        Filter f = DefaultFilter();
        auto semi = payload.find(';');
        std::string toggles = (semi == std::string::npos) ? payload : payload.substr(0, semi);
        std::string acts    = (semi == std::string::npos) ? "" : payload.substr(semi + 1);

        std::vector<int> t;
        { std::stringstream ss(toggles); std::string v; while (std::getline(ss, v, ',')) t.push_back(atoi(v.c_str())); }
        auto bit = [&](size_t i, bool& dst) { if (i < t.size()) dst = (t[i] != 0); };
        bit(0, f.enabled); bit(1, f.lootEnemies); bit(2, f.herb); bit(3, f.mining); bit(4, f.skinning);
        bit(5, f.chests); bit(6, f.autoRB); bit(7, f.showDestroyed); bit(8, f.dontDestroy);

        uint8 c = 1;
        std::stringstream ss(acts); std::string v;
        while (std::getline(ss, v, ',') && c < CAT_MAX) { f.action[c++] = uint8(std::min(3, std::max(0, atoi(v.c_str())))); }
        f.loaded = true;
        return f;
    }

    Filter& GetFilter(uint32 accountId)
    {
        auto it = g_cache.find(accountId);
        if (it != g_cache.end() && it->second.loaded)
            return it->second;
        Filter f;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT payload FROM account_loom_lootfilter WHERE account_id = {}", accountId))
            f = Parse(r->Fetch()[0].Get<std::string>());
        else
            { f = DefaultFilter(); f.loaded = true; }
        return (g_cache[accountId] = f);
    }

    // classify an item into a filter category. Standard cats only; CQ-specific cats stay inert.
    uint8 Classify(ItemTemplate const* p)
    {
        if (!p) return CAT_NONE;
        if (p->Class == ITEM_CLASS_QUEST)               return CAT_QUEST;
        if (p->Class == ITEM_CLASS_KEY)                 return CAT_KEYS;
        if (p->Class == ITEM_CLASS_RECIPE)              return CAT_RECIPE;
        if (p->LockID != 0 && p->Class == ITEM_CLASS_MISC) return CAT_LOCKBOX;
        if (p->Quality == ITEM_QUALITY_LEGENDARY)       return CAT_LEGENDARY;
        if (p->Class == ITEM_CLASS_TRADE_GOODS || p->Class == ITEM_CLASS_GEM) return CAT_PROFESSION;
        if (p->Quality == ITEM_QUALITY_POOR)            return CAT_SELL_JUNK;
        return CAT_NONE;
    }

    // deposit to the account vault (account_loom_vault — shared with the Resource Bank).
    void VaultDeposit(uint32 accountId, ItemTemplate const* p, uint32 count)
    {
        if (!accountId || !p || !count) return;
        CharacterDatabase.DirectExecute(
            "INSERT INTO account_loom_vault (account_id, item_entry, item_class, subclass, count) "
            "VALUES ({}, {}, {}, {}, {}) ON DUPLICATE KEY UPDATE count = count + {}",
            accountId, p->ItemId, uint32(p->Class), uint32(p->SubClass), count, count);
    }

    void Result(Player* player, bool ok, std::string const& msg)
    {
        Loom::Send(player, Loom::SS::SEND_LOOTFILTER_RESULT, (ok ? "1," : "0,") + msg);
    }

    // Deferred disposition. Destroying / selling a looted item INSIDE OnPlayerLootItem frees the Item*
    // that sibling loot hooks (JoAT, Item Tracker, ...) still hold for the SAME dispatch -> use-after-free
    // crash. So OnLoot only DECIDES and queues the mutation by entry; the world tick applies it after the
    // loot dispatch has fully unwound (same thread, so no locking).
    struct PendingDisp { ObjectGuid guid; uint32 entry; uint32 count; uint8 act; bool showMsg; };
    std::vector<PendingDisp> g_pending;

    void FlushPending()
    {
        if (g_pending.empty()) return;
        std::vector<PendingDisp> work;
        work.swap(g_pending);
        for (PendingDisp const& d : work)
        {
            Player* player = ObjectAccessor::FindPlayer(d.guid);
            if (!player || !player->GetSession()) continue;
            ItemTemplate const* p = sObjectMgr->GetItemTemplate(d.entry);
            if (!p) continue;
            uint32 n = std::min<uint32>(d.count, player->GetItemCount(d.entry, false));
            if (!n) continue;
            // Item Tracker safety guard (defer-side re-check): if the item became tracked between the
            // OnLoot decision and this tick, still never sell/destroy it. Read-only; BANK is left alone.
            if ((d.act == ACT_SELL || d.act == ACT_DESTROY) &&
                LoomItemTracker_IsTracked(player->GetSession()->GetAccountId(), d.entry))
                continue;
            if (d.act == ACT_SELL)
            {
                if (p->SellPrice == 0) continue;
                player->ModifyMoney(int32(p->SellPrice * n));
                player->DestroyItemCount(d.entry, n, true);
                if (d.showMsg)
                    ChatHandler(player->GetSession()).PSendSysMessage("|cffaaaaaa[Loot]|r sold %ux %s.", n, p->Name1.c_str());
            }
            else if (d.act == ACT_BANK)
            {
                VaultDeposit(player->GetSession()->GetAccountId(), p, n);
                player->DestroyItemCount(d.entry, n, true);
            }
            else if (d.act == ACT_DESTROY)
            {
                player->DestroyItemCount(d.entry, n, true);
                if (d.showMsg)
                    ChatHandler(player->GetSession()).PSendSysMessage("|cffaaaaaa[Loot]|r destroyed %ux %s.", n, p->Name1.c_str());
            }
        }
    }

    // ── the engine: react to a freshly-looted item ───────────────────────────────
    void OnLoot(Player* player, Item* item, uint32 count)
    {
        if (!g_enabled || !player || !item) return;
        uint32 accountId = AccountOf(player);
        if (!accountId) return;
        Filter const& f = GetFilter(accountId);
        if (!f.enabled) return;

        ItemTemplate const* p = item->GetTemplate();
        uint8 cat = Classify(p);
        // CAT_ATTUNABLE (2026-07-17): was declared in the enum but never produced. Classify's specific
        // categories win (quest/key/legendary/profession/junk); an otherwise-uncategorized item that is
        // gate-attunable AND this character has NOT yet fully attuned is CAT_ATTUNABLE ("keep to grind").
        // Already-attuned items fall through to CAT_NONE = kept (never force-disposed), so the filter
        // neither nukes grind material nor keeps re-flagging what you're finished with.
        if (cat == CAT_NONE
            && Loom::Attunement::IsGateAttunable(p)
            && !Loom::Attunement::IsEntryAttuned(player, p->ItemId))
            cat = CAT_ATTUNABLE;
        if (cat == CAT_NONE) return;
        uint8 act = f.action[cat];

        // Auto-RB override: trade goods route to the vault only while Auto-Resource-Bank is on;
        // otherwise a "bank" action degrades to keep.
        if (act == ACT_BANK && !f.autoRB) act = ACT_KEEP;
        if (act == ACT_KEEP) return;

        uint32 entry = p->ItemId;
        // Item Tracker safety guard: never auto-DISPOSE (sell/destroy) an item the player is actively
        // tracking. Read-only in-memory lookup (no Item* deref, no mutation) — safe to run here before
        // anything is queued. A tracked item may still BANK or be kept; only SELL/DESTROY are forced KEEP.
        if ((act == ACT_SELL || act == ACT_DESTROY) && LoomItemTracker_IsTracked(accountId, entry))
            return;
        // Decide now (item + filter valid), mutate later (FlushPending, after the dispatch unwinds).
        if (act == ACT_SELL)
        {
            if (p->SellPrice == 0) return;               // no vendor value -> keep (never destroy for free)
            g_pending.push_back({ player->GetGUID(), entry, count, ACT_SELL, f.showDestroyed });
        }
        else if (act == ACT_BANK)
        {
            g_pending.push_back({ player->GetGUID(), entry, count, ACT_BANK, false });
        }
        else if (act == ACT_DESTROY)
        {
            if (f.dontDestroy) return;
            g_pending.push_back({ player->GetGUID(), entry, count, ACT_DESTROY, f.showDestroyed });
        }
    }

    // ── player-own-kill auto-loot ────────────────────────────────────────────────
    // OPT-IN (default OFF): fires only when the account has the Loot Filter ENABLED and the `lootEnemies`
    // bit ON — both default to a no-fire state (enabled=false on a fresh account) — and ONLY for a kill
    // the player tapped SOLO. Routes the corpse through the SAME shared helper the pet path uses
    // (gold/mats->vault/bags/Postmaster; per-item FFA + quest drops are left on the corpse). De-dup is
    // the shared g_routed set, so a corpse a pet already auto-looted is never double-routed.
    //
    // SAFETY (never strip another tapper's or a quest's loot):
    //   • own kill, sole recipient: killed->GetLootRecipient() == killer.
    //   • NOT a group-tapped corpse: GetLootRecipientGroupGUID() == 0  → no round-robin / group-loot /
    //     master-loot / FFA-in-group sharing exists, so no other player is entitled to this corpse.
    //   • belt-and-braces: if the killer is in a group, require the group not to own the tap (covered by
    //     the group-GUID==0 check) — solo-tapped mobs while grouped (e.g. a stray add) still qualify.
    //   • per-item FFA / needs_quest drops are skipped inside LoomLoot_TransferCorpse (corpse stays
    //     lootable for them), identical to the pet path.
    void OnPlayerKill(Player* killer, Creature* killed)
    {
        if (!g_enabled || !g_playerAutoLoot || !killer || !killed) return;
        if (LoomLoot_AlreadyRouted(killed->GetGUID())) return;       // shared de-dup (pet may have routed it)

        uint32 accountId = AccountOf(killer);
        if (!accountId) return;
        Filter const& f = GetFilter(accountId);
        // DEFAULT OFF: a no-row account gets DefaultFilter() with enabled=false, so this never fires
        // until the player turns the Loot Filter ON *and* leaves the "Loot Enemies" bit on. (`lootEnemies`
        // is true in the struct default, but it is gated behind `enabled` — which defaults false — exactly
        // like the OnLoot disposition path, so no one's looting changes unless they opt in.)
        if (!f.enabled || !f.lootEnemies) return;

        // own kill, sole recipient — and NOT tapped to a group (no other tapper is entitled).
        if (killed->GetLootRecipient() != killer) return;
        if (killed->GetLootRecipientGroupGUID() != 0) return;

        LoomLoot_MarkRouted(killed->GetGUID());
        LoomLoot_TransferCorpse(killer, killed);
    }

    void OnState(Player* player, std::string const& /*body*/)
    {
        if (!player) return;
        Loom::Send(player, Loom::SS::SEND_LOOTFILTER_STATE, Serialize(GetFilter(AccountOf(player))));
    }

    void OnSet(Player* player, std::string const& body)
    {
        if (!player) return;
        uint32 accountId = AccountOf(player);
        if (!accountId) return;
        // The payload is a fixed charset (digits + ',' + ';'); reject anything else so the raw value
        // can never break out of the SQL string literal below (the {} formatter does NOT escape).
        if (body.size() > 200 || body.find_first_not_of("0123456789,;") != std::string::npos)
        {
            Result(player, false, "Invalid loot filter payload.");
            return;
        }
        g_cache[accountId] = Parse(body);
        CharacterDatabase.Execute(
            "INSERT INTO account_loom_lootfilter (account_id, payload) VALUES ({}, '{}') "
            "ON DUPLICATE KEY UPDATE payload = '{}'", accountId, body, body);
        Result(player, true, "Loot filter saved.");
        Loom::Send(player, Loom::SS::SEND_LOOTFILTER_STATE, Serialize(g_cache[accountId]));
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomLootFilterPlayerScript : public PlayerScript
{
public:
    LoomLootFilterPlayerScript() : PlayerScript("LoomLootFilterPlayerScript") {}

    void OnPlayerLootItem(Player* player, Item* item, uint32 count, ObjectGuid /*lootguid*/) override
    {
        OnLoot(player, item, count);
    }

    // Player-own-kill auto-loot (opt-in via the `lootEnemies` filter bit; solo-tap only). This is a KILL
    // hook (post-combat), NOT inside the loot-dispatch hot path, so routing the corpse here is safe.
    void OnPlayerCreatureKill(Player* killer, Creature* killed) override
    {
        OnPlayerKill(killer, killed);
    }

    void OnPlayerLogout(Player* player) override
    {
        if (player) g_cache.erase(AccountOf(player));   // drop cache; reloads on next request
    }
};

class LoomLootFilterWorldScript : public WorldScript
{
public:
    LoomLootFilterWorldScript() : WorldScript("LoomLootFilterWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.LootFilter.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        g_playerAutoLoot = sConfigMgr->GetOption<bool>("Loom.LootFilter.PlayerAutoLoot", true);
        LOG_INFO("module", "mod-loom: loot filter {} (player auto-loot {}).",
                 g_enabled ? "ENABLED" : "DISABLED",
                 g_playerAutoLoot ? "available, opt-in" : "force-disabled");
        if (!g_enabled) return;

        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `account_loom_lootfilter` ("
            "`account_id` INT UNSIGNED NOT NULL,"
            "`payload` TEXT,"
            "PRIMARY KEY (`account_id`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        Loom::RegisterHandler(Loom::CS::REQUEST_LOOTFILTER_STATE, OnState);
        Loom::RegisterHandler(Loom::CS::REQUEST_LOOTFILTER_SET,   OnSet);
    }

    // Apply queued sell/bank/destroy one tick after loot — never inside the OnPlayerLootItem dispatch.
    void OnUpdate(uint32 /*diff*/) override
    {
        if (g_enabled) FlushPending();
    }
};

void AddSC_loom_loot_filter()
{
    new LoomLootFilterPlayerScript();
    new LoomLootFilterWorldScript();
}
