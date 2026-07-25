/*
 * mod-loom — LoomLootRouting.cpp   (see LoomLootRouting.h)
 *
 * The shared corpse auto-loot routing helper. The body of LoomLoot_TransferCorpse below is the
 * former LoomPetBehavior::TransferLoot (+ its DepositToResourceBank vault upsert and MailItemToOwner
 * Postmaster overflow) lifted here, so pet/guardian auto-loot routes identically and the
 * player-own-kill auto-loot (LoomLootFilter.cpp) reuses the exact same routing + guards.
 * ONE addition since the lift: every item is gated through the per-character loot-filter
 * RULE engine (LoomLootRules_ShouldAutoLoot) — a "Don't loot" match leaves the item on the
 * corpse for manual looting, same treatment as FFA/quest-conditioned drops.
 */
#include "LoomLootRouting.h"
#include "LoomLootRules.h"   // per-character loot-filter RULE gate — same predicate as the mod-loom-loot sites
#include "DatabaseEnv.h"
#include "Creature.h"
#include "Item.h"
#include "ItemTemplate.h"
#include "LootMgr.h"
#include "Mail.h"
#include "ObjectGuid.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "SharedDefines.h"
#include "WorldSession.h"
#include <unordered_set>

namespace
{
    uint32 AccountOf(Player* p) { return p && p->GetSession() ? p->GetSession()->GetAccountId() : 0; }

    bool IsCraftingMat(ItemTemplate const* t)
    {
        return t && t->Class == ITEM_CLASS_TRADE_GOODS;
    }

    // Deposit a crafting-mat stack into the Loom Resource Bank vault (account_loom_vault — the same
    // table + upsert LoomResourceBank::AddToBank uses; DirectExecute so it commits synchronously).
    void DepositToResourceBank(uint32 accountId, ItemTemplate const* t, uint32 count)
    {
        if (!accountId || !t || !count) return;
        CharacterDatabase.DirectExecute(
            "INSERT INTO account_loom_vault (account_id, item_entry, item_class, subclass, count) "
            "VALUES ({}, {}, {}, {}, {}) ON DUPLICATE KEY UPDATE count = count + {}",
            accountId, t->ItemId, uint32(t->Class), uint32(t->SubClass), count, count);
    }

    // Mail one item stack to the owner via the Postmaster (bags-full fallback).
    void MailItemToOwner(Player* owner, uint32 entry, uint32 count)
    {
        if (!owner || !entry || !count) return;
        Item* item = Item::CreateItem(entry, count, owner);
        if (!item) return;
        CharacterDatabaseTransaction trans = CharacterDatabase.BeginTransaction();
        item->SaveToDB(trans);
        MailDraft("Pet Loot", "Your companion recovered loot your bags could not hold.")
            .AddItem(item)
            .SendMailTo(trans, MailReceiver(owner), MailSender(MAIL_CREATURE, 0));
        CharacterDatabase.CommitTransaction(trans);
    }

    // Shared per-corpse de-dup set (was LoomPetBehavior::g_looted). Routed corpses live here until
    // OnCreatureRemoveWorld purges them via LoomLoot_ForgetCorpse.
    std::unordered_set<ObjectGuid> g_routed;
}

bool LoomLoot_AlreadyRouted(ObjectGuid const& corpseGuid)
{
    return g_routed.count(corpseGuid) != 0;
}

void LoomLoot_MarkRouted(ObjectGuid const& corpseGuid)
{
    g_routed.insert(corpseGuid);
}

void LoomLoot_ForgetCorpse(ObjectGuid const& corpseGuid)
{
    g_routed.erase(corpseGuid);
}

// Transfer one resolved kill's loot from a creature corpse to the owner, then clear the corpse.
void LoomLoot_TransferCorpse(Player* owner, Creature* corpse)
{
    if (!owner || !corpse) return;
    Loot* loot = &corpse->loot;
    uint32 accountId = AccountOf(owner);

    // gold
    if (loot->gold)
    {
        owner->ModifyMoney(int32(loot->gold));
        loot->gold = 0;
    }

    // items
    bool unhandledRemain = false;   // any item we deliberately left on the corpse (FFA/quest-conditioned/rule-skipped)
    for (LootItem& li : loot->items)
    {
        if (li.is_looted || li.count == 0)
            continue;
        // FFA / quest-conditioned drops are per-looter; do NOT silently destroy them by auto-routing.
        // Leave them on the corpse (and skip the clear below) so they remain lootable.
        if (li.freeforall || li.needs_quest)
        {
            unhandledRemain = true;
            continue;
        }
        // Loot-filter RULE gate (per item, auto-loot only): the OWNER's rules, same
        // first-match-wins evaluation as the mod-loom-loot sites. A "Don't loot" match
        // leaves the item on the corpse EXACTLY like the FFA/quest case above — the
        // corpse is then NOT cleared below, so the item stays manually lootable
        // (never forfeited). Idempotent with the mod-loom-loot auto-loot drain: if
        // that engine later touches the same corpse, the same rules skip the same
        // items again, and li.is_looted prevents any double-delivery either way.
        if (!LoomLootRules_ShouldAutoLoot(owner, li.itemid))
        {
            unhandledRemain = true;
            continue;
        }
        ItemTemplate const* t = sObjectMgr->GetItemTemplate(li.itemid);
        if (!t) { li.is_looted = true; continue; }

        if (IsCraftingMat(t))
        {
            DepositToResourceBank(accountId, t, li.count);   // mats -> Resource Bank vault
            li.is_looted = true;
            continue;
        }

        // normal items -> bags, bags-full -> Postmaster.
        ItemPosCountVec dest;
        InventoryResult msg = owner->CanStoreNewItem(NULL_BAG, NULL_SLOT, dest, li.itemid, li.count);
        if (msg == EQUIP_ERR_OK)
        {
            if (Item* stored = owner->StoreNewItem(dest, li.itemid, true, li.randomPropertyId))
                owner->SendNewItem(stored, li.count, false, false, true);
        }
        else
            MailItemToOwner(owner, li.itemid, li.count);
        li.is_looted = true;
    }

    // If FFA/quest/rule-skipped items still sit on the corpse, do NOT clear or drop the tap — leave
    // the corpse lootable so those items are not destroyed (rule-skipped loot stays available for
    // MANUAL looting). Otherwise clear it so a player can't re-loot the auto-routed gold/items, and
    // drop the recipient tap.
    if (!unhandledRemain)
    {
        loot->clear();
        corpse->SetLootRecipient(nullptr);
        corpse->AllLootRemovedFromCorpse();
    }
}
