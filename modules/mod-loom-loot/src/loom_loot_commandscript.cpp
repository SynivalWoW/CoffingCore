/*
 * mod-loom-loot — GM command suite
 *
 *   .loom loottier <tier 0-8> [target]            (AD-16, primary)
 *   .loomloot settier <tier 0-8> [slot 0-18] [playerName]   (legacy alias)
 *
 *   Force a rarity tier (and a fresh affix roll for that tier) onto an EQUIPPED
 *   item. The item is reversed-then-reapplied so the change is live without a
 *   re-equip; restricting to equipped slots (0-18) keeps the stat math valid
 *   (the apply path is only meaningful for worn gear).
 *
 *   AD-16 — ".loom loottier <0-8> [target]" target resolution:
 *     - SHIFT-CLICKED item link: the GM shift-clicks an item so its
 *       |Hitem:entry:...|h[name]|h link lands in the args. We extract the item
 *       ENTRY from the link and locate the matching EQUIPPED item on the target
 *       player (the link carries the template entry, not the instance GUID, so
 *       a worn item of that entry is the unambiguous referent).
 *     - bare slot number 0-18: applies to that equipment slot directly.
 *     - neither given: defaults to the main-hand slot (15).
 *   In all cases the affected player is the GM's selected player, else the GM.
 *
 *   The legacy ".loomloot settier" form is retained verbatim as an alias.
 *
 *   Both forms re-stamp the tier sentinel and reroll affixes; the reroll path
 *   (LoomLoot_RollAndPersistAffixes) rebuilds the item's PROP-slot stat enchants
 *   from the new tier + affix data and applies them live if equipped (IG-3).
 *   There is no player-stat ledger to maintain — stats live on the item.
 */

#include "mod_loom_loot.h"
#include "ScriptMgr.h"
#include "Chat.h"
#include "ObjectMgr.h"
#include "ObjectAccessor.h"
#include <cstdlib>
#include <cstring>
#include <string>

using namespace Acore::ChatCommands;

class LoomLootCommandScript : public CommandScript
{
public:
    LoomLootCommandScript() : CommandScript("LoomLootCommandScript") {}

    // Shared core: apply tier `t` to `target`'s equipment `slot`, idempotently.
    static bool ApplyTierToSlot(ChatHandler* handler, Player* target, uint8 slot, uint32 tier)
    {
        if (!target)
            return false;

        if (tier >= LOOM_TIER_MAX)
        {
            handler->PSendSysMessage("Tier must be 0-8 (0=Normal,1=Titanforged,2=Lightforged,3=Warforged,4=Doomforged,5=Loomforged,6=Synforged,7=Ramforged,8=Sylestrial).");
            return false;
        }
        if (slot >= EQUIPMENT_SLOT_END)
        {
            handler->PSendSysMessage("Slot must be an equipped slot 0-18 (15 = main hand).");
            return false;
        }

        Item* item = target->GetItemByPos(INVENTORY_SLOT_BAG_0, slot);
        if (!item)
        {
            handler->PSendSysMessage("%s has no item equipped in slot %u.",
                target->GetName().c_str(), uint32(slot));
            return false;
        }

        ItemTemplate const* proto = item->GetTemplate();
        // Shirts (INVTYPE_BODY) of ANY rarity are eligible; all other slots still
        // require Uncommon+ (LoomLoot_ItemCanCarryAffixes centralises the rule).
        if (!proto || !LoomLoot_ItemCanCarryAffixes(proto))
        {
            handler->PSendSysMessage("Item must be Uncommon quality or better to carry a tier (shirts are exempt).");
            return false;
        }

        // Tier lives in PERM_ENCHANTMENT_SLOT as a sentinel (100..100+LOOM_TIER_MAX).
        // Anything else there is a genuine permanent enchant — never overwrite it.
        uint32 permEnch = item->GetEnchantmentId(PERM_ENCHANTMENT_SLOT);
        if (permEnch != 0 && (permEnch < 100 || permEnch >= 100 + LOOM_TIER_MAX))
        {
            handler->PSendSysMessage("Slot %u carries a real permanent enchant; refusing to overwrite it.",
                uint32(slot));
            return false;
        }

        LootTier t = static_cast<LootTier>(tier);

        // IG-3: re-stamp the tier sentinel, then reroll affixes through the
        // multi-affix path. LoomLoot_RollAndPersistAffixes rebuilds the item's
        // PROP-slot stat enchants from the (now-updated) tier + affix data and,
        // if the item is equipped, applies the change live — so there is no
        // separate player-stat apply/reverse to do here (the IG-1 wrappers are
        // gone). StampTier MUST precede the roll so the rebuild sees the new tier.
        LoomLoot_StampTier(item, target, t);
        LoomLoot_RollAndPersistAffixes(target, item, t);
        LoomLoot_UpdateLoomPassives(target);
        LoomLoot_AnnounceEquipBonuses(target, item);

        handler->PSendSysMessage("|cffFFD700[LoomLoot]|r Forced tier |cffffd700%s|r on %s's slot %u.",
            LOOM_TIER_NAMES[t], target->GetName().c_str(), uint32(slot));
        return true;
    }

    // ── AD-16 — ".loom loottier <tier 0-8> [target]" ─────────────────────────
    // target = a shift-clicked item link (find the matching equipped item),
    //          OR a bare equipment slot 0-18,
    //          OR omitted (defaults to main hand).
    // Affected player = the GM's selected player, else the GM.
    static bool HandleLootTier(ChatHandler* handler, char const* args)
    {
        Player* gm = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!gm)
            return false;

        if (!args || !*args)
        {
            handler->PSendSysMessage("Usage: .loom loottier <tier 0-8> [target]");
            handler->PSendSysMessage("  tier: 0=Normal 1=Titanforged 2=Lightforged 3=Warforged 4=Doomforged 5=Loomforged 6=Synforged 7=Ramforged 8=Sylestrial");
            handler->PSendSysMessage("  target: shift-click an item, or a slot 0-18; defaults to main hand (15).");
            return false;
        }

        // Mutable working copy for strtok / extractKeyFromLink.
        std::string buf(args);
        char* p = &buf[0];

        char* tierStr = strtok(p, " ");
        if (!tierStr)
        {
            handler->PSendSysMessage("Usage: .loom loottier <tier 0-8> [target]");
            return false;
        }
        uint32 tier = static_cast<uint32>(atoi(tierStr));
        if (tier >= LOOM_TIER_MAX)
        {
            handler->PSendSysMessage("Tier must be 0-8 (0=Normal,1=Titanforged,2=Lightforged,3=Warforged,4=Doomforged,5=Loomforged,6=Synforged,7=Ramforged,8=Sylestrial).");
            return false;
        }

        // Affected player: GM's selected player if any, else the GM himself.
        Player* target = gm;
        if (Player* sel = handler->getSelectedPlayer())
            target = sel;

        // Remaining args (after the tier token) = the target descriptor: either
        // an item link or a bare slot. strtok left the rest in `buf` after the
        // first NUL; recover it by scanning past the tier token.
        char* rest = strtok(nullptr, "");   // everything after "<tier> "
        while (rest && (*rest == ' ' || *rest == '\t')) ++rest;

        uint8 slot = static_cast<uint8>(EQUIPMENT_SLOT_MAINHAND);

        if (rest && *rest)
        {
            if (*rest == '|')
            {
                // Shift-clicked item link: |c..|Hitem:ENTRY:...|h[name]|h|r.
                // extractKeyFromLink returns the first key after "Hitem:" = the
                // item template ENTRY (not the instance GUID).
                char* entryStr = handler->extractKeyFromLink(rest, "Hitem");
                if (!entryStr)
                {
                    handler->PSendSysMessage("Could not read the shift-clicked item link.");
                    return false;
                }
                uint32 entry = static_cast<uint32>(atoi(entryStr));
                if (!entry)
                {
                    handler->PSendSysMessage("Shift-clicked link did not contain a valid item.");
                    return false;
                }

                // Locate the EQUIPPED item of this entry on the target.
                int found = -1;
                for (uint8 s = EQUIPMENT_SLOT_START; s < EQUIPMENT_SLOT_END; ++s)
                {
                    Item* it = target->GetItemByPos(INVENTORY_SLOT_BAG_0, s);
                    if (it && it->GetEntry() == entry) { found = s; break; }
                }
                if (found < 0)
                {
                    handler->PSendSysMessage("%s has no equipped item matching that link.",
                        target->GetName().c_str());
                    return false;
                }
                slot = static_cast<uint8>(found);
            }
            else
            {
                // Bare slot number.
                char* slotTok = strtok(rest, " ");
                int s = slotTok ? atoi(slotTok) : -1;
                if (s < 0 || s >= EQUIPMENT_SLOT_END)
                {
                    handler->PSendSysMessage("Target must be a shift-clicked item or a slot 0-18 (15 = main hand).");
                    return false;
                }
                slot = static_cast<uint8>(s);
            }
        }

        return ApplyTierToSlot(handler, target, slot, tier);
    }

    // ── Legacy alias — ".loomloot settier <tier> [slot] [playerName]" ────────
    static bool HandleSetTier(ChatHandler* handler, char const* args)
    {
        Player* gm = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!gm)
            return false;

        if (!args || !*args)
        {
            handler->PSendSysMessage("Usage: .loomloot settier <tier 0-8> [slot 0-18] [playerName]");
            handler->PSendSysMessage("  tier: 0=Normal 1=Titanforged 2=Lightforged 3=Warforged 4=Doomforged 5=Loomforged 6=Synforged 7=Ramforged 8=Sylestrial");
            handler->PSendSysMessage("  slot defaults to main hand (15); player defaults to your target/self.");
            handler->PSendSysMessage("  (alias of .loom loottier)");
            return false;
        }

        std::string buf(args);
        char* tierStr = strtok(&buf[0], " ");
        char* slotStr = strtok(nullptr, " ");
        char* nameStr = strtok(nullptr, " ");

        if (!tierStr)
        {
            handler->PSendSysMessage("Usage: .loomloot settier <tier 0-8> [slot 0-18] [playerName]");
            return false;
        }

        uint32 tier = static_cast<uint32>(atoi(tierStr));
        if (tier >= LOOM_TIER_MAX)
        {
            handler->PSendSysMessage("Tier must be 0-8 (0=Normal,1=Titanforged,2=Lightforged,3=Warforged,4=Doomforged,5=Loomforged,6=Synforged,7=Ramforged,8=Sylestrial).");
            return false;
        }

        uint8 slot = slotStr ? static_cast<uint8>(atoi(slotStr)) : static_cast<uint8>(EQUIPMENT_SLOT_MAINHAND);
        if (slot >= EQUIPMENT_SLOT_END)
        {
            handler->PSendSysMessage("Slot must be an equipped slot 0-18 (15 = main hand).");
            return false;
        }

        // Resolve target: explicit name, else the GM's selected unit if it's a
        // player, else the GM. Online only (we mutate live stats + cache).
        Player* target = gm;
        if (nameStr && *nameStr)
        {
            std::string name = nameStr;
            if (!normalizePlayerName(name))
            {
                handler->PSendSysMessage("Invalid player name '%s'.", nameStr);
                return false;
            }
            target = ObjectAccessor::FindPlayerByName(name, false);
            if (!target)
            {
                handler->PSendSysMessage("Player '%s' is not online.", nameStr);
                return false;
            }
        }
        else if (Player* sel = handler->getSelectedPlayer())
        {
            target = sel;
        }

        return ApplyTierToSlot(handler, target, slot, tier);
    }

    ChatCommandTable GetCommands() const override
    {
        // Legacy root ".loomloot settier ...".
        static ChatCommandTable loomlootTable =
        {
            { "settier", HandleSetTier, SEC_GAMEMASTER, Console::No },
        };
        // New AD-16 subcommand merged into the existing ".loom" root (mod-loom
        // owns ".loom"; the chat-command loader merges sub-tables that share a
        // root token, so "loottier" sits alongside "prestige"/"hardcore"/etc.).
        static ChatCommandTable loomTable =
        {
            { "loottier", HandleLootTier, SEC_GAMEMASTER, Console::No },
        };
        static ChatCommandTable commandTable =
        {
            { "loomloot", loomlootTable },
            { "loom",     loomTable },
        };
        return commandTable;
    }
};

void AddSC_loom_loot_commandscript()
{
    new LoomLootCommandScript();
}
