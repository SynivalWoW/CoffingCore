/*
 * mod-loom-loot — AD-23 affix-purchase castable spell
 *
 *   A real, castable, scripted spell the player aims at an ITEM in their bags or
 *   equipped. On cast it ADDS one affix of the spell's tier to that item — up to
 *   the item's rarity-tier affix cap (g_LoomConfig.TierAffixCount[itemTier]) —
 *   charging gold by tier:
 *
 *       Tier 1  →  25g     spell 600300
 *       Tier 2  →  50g     spell 600301
 *       Tier 3  →  75g     spell 600302
 *       Tier 4  → 100g     spell 600303
 *       Tier 5  → 200g     spell 600304
 *
 *   ONE SpellScript class (spell_loom_affix_purchase) is bound to all five spell
 *   ids; the spell id selects the tier + gold cost from a static table. The
 *   client affix panel casts the right spell id per the price it shows the
 *   player (panel = separate follow-up task; this file is server spell + script).
 *
 *   DBC SHAPE (data/sql/db-world/mod_loom_loot_affixpurchase_spell_dbc.sql):
 *     Effect_1 = 53 (SPELL_EFFECT_ENCHANT_ITEM), ImplicitTargetA_1 = 26
 *     (TARGET_GAMEOBJECT_ITEM_TARGET). Effect 53 + target 26 is what makes the
 *     client show the item-target cursor and lets the spell resolve against an
 *     item in the bags/equipped. EffectMiscValue_1 = 0 (a harmless no-op enchant)
 *     — this script intercepts in the effect handler and PreventHitDefaultEffect
 *     so the real enchant never applies; all the work is the affix add below.
 *
 *   REQUIRED SQL: spell_script_names binds 600300-600304 → 'spell_loom_affix_
 *   purchase'. Without those rows RegisterSpellScript silently no-ops.
 */

#include "mod_loom_loot.h"
#include "ScriptMgr.h"
#include "SpellScript.h"
#include "SpellInfo.h"
#include "Spell.h"
#include "Player.h"
#include "Item.h"
#include "Chat.h"
#include <array>

// ── Spell id range (mod-loom-loot namespace; clear of 60010/60011, the
//    600100-600105 cosmetics, and the 610xxx craft range). ──────────────────
enum LoomAffixPurchaseSpells : uint32
{
    SPELL_LOOM_AFFIX_BUY_T1 = 600300,
    SPELL_LOOM_AFFIX_BUY_T2 = 600301,
    SPELL_LOOM_AFFIX_BUY_T3 = 600302,
    SPELL_LOOM_AFFIX_BUY_T4 = 600303,
    SPELL_LOOM_AFFIX_BUY_T5 = 600304,
};

// Per-spell tier + gold cost (cost is in COPPER; 1g = 10000c).
struct LoomAffixPurchaseDef
{
    uint32   spellId;
    LootTier affixTier;
    uint32   goldCost;   // gold; converted to copper at charge time
};

// NOTE: the 5 buyable affix-purchase spells cover the first five forged tiers.
// The full 8-tier set is offered through the data-driven Affix Collection panel
// (opcode 2602); these legacy castable spells were not expanded to 8.
static constexpr std::array<LoomAffixPurchaseDef, 5> kAffixPurchaseDefs =
{{
    { SPELL_LOOM_AFFIX_BUY_T1, LOOM_TIER_TITANFORGED, 25  },  // Tier 1 →  25g
    { SPELL_LOOM_AFFIX_BUY_T2, LOOM_TIER_LIGHTFORGED, 50  },  // Tier 2 →  50g
    { SPELL_LOOM_AFFIX_BUY_T3, LOOM_TIER_WARFORGED,   75  },  // Tier 3 →  75g
    { SPELL_LOOM_AFFIX_BUY_T4, LOOM_TIER_DOOMFORGED,  100 },  // Tier 4 → 100g
    { SPELL_LOOM_AFFIX_BUY_T5, LOOM_TIER_LOOMFORGED,  150 },  // Tier 5 → 150g
}};

static LoomAffixPurchaseDef const* FindAffixPurchaseDef(uint32 spellId)
{
    for (auto const& d : kAffixPurchaseDefs)
        if (d.spellId == spellId)
            return &d;
    return nullptr;
}

// 1 gold = 100 silver = 10000 copper.
static constexpr uint32 LOOM_COPPER_PER_GOLD = 10000u;

class spell_loom_affix_purchase : public SpellScript
{
    PrepareSpellScript(spell_loom_affix_purchase);

    // ── Pre-validation. Runs before the spell consumes anything, so we can fail
    //    cleanly with a chat message and a do-not-report cast result. Checks:
    //    target is a valid item, item is Uncommon+, item is below its tier affix
    //    cap, and the caster can afford the tier's gold cost. ─────────────────
    SpellCastResult CheckCast()
    {
        Unit* casterUnit = GetCaster();
        Player* player = casterUnit ? casterUnit->ToPlayer() : nullptr;
        if (!player)
            return SPELL_FAILED_DONT_REPORT;

        LoomAffixPurchaseDef const* def = FindAffixPurchaseDef(GetSpellInfo()->Id);
        if (!def)
            return SPELL_FAILED_DONT_REPORT;

        Item* item = GetExplTargetItem();
        if (!item)
        {
            Msg(player, "You must target an item to imbue with an affix.");
            return SPELL_FAILED_DONT_REPORT;
        }

        ItemTemplate const* proto = item->GetTemplate();
        if (!LoomLoot_ItemCanCarryAffixes(proto))   // Uncommon+ OR shirt
        {
            Msg(player, "Only Uncommon-quality items or better can hold an affix (shirts are exempt).");
            return SPELL_FAILED_DONT_REPORT;
        }

        LootTier itemTier = LoomLoot_GetItemTier(item);
        uint32 cap   = LoomLoot_GetTierAffixCap(itemTier);
        uint32 count = LoomLoot_GetItemAffixCount(item);
        if (cap == 0)
        {
            Msg(player, "That item's rarity tier cannot hold any affixes. Raise its tier first.");
            return SPELL_FAILED_DONT_REPORT;
        }
        if (count >= cap)
        {
            Msg(player, "That item is already at its affix cap (" +
                        std::to_string(count) + "/" + std::to_string(cap) + ").");
            return SPELL_FAILED_DONT_REPORT;
        }

        uint32 costCopper = def->goldCost * LOOM_COPPER_PER_GOLD;
        if (!player->HasEnoughMoney(costCopper))
        {
            Msg(player, "You cannot afford this affix (" + std::to_string(def->goldCost) + "g).");
            return SPELL_FAILED_DONT_REPORT;
        }

        return SPELL_CAST_OK;
    }

    // ── Effect resolution. CheckCast already verified affordability/cap; here we
    //    debit the gold, add the affix, and message the result. The real ENCHANT
    //    effect (a harmless miscvalue-0 enchant) is suppressed so it never lands
    //    on the item. We re-validate defensively in case state changed between
    //    CheckCast and resolution (e.g. spent gold mid-cast). ──────────────────
    void HandleEnchant(SpellEffIndex effIndex)
    {
        // Suppress the dummy ENCHANT_ITEM default effect regardless of outcome.
        PreventHitDefaultEffect(effIndex);

        Unit* casterUnit = GetCaster();
        Player* player = casterUnit ? casterUnit->ToPlayer() : nullptr;
        if (!player)
            return;

        LoomAffixPurchaseDef const* def = FindAffixPurchaseDef(GetSpellInfo()->Id);
        if (!def)
            return;

        Item* item = GetExplTargetItem();
        if (!item)
            return;

        ItemTemplate const* proto = item->GetTemplate();
        if (!LoomLoot_ItemCanCarryAffixes(proto))   // Uncommon+ OR shirt
            return;

        // Re-check the cap (state could have changed since CheckCast).
        LootTier itemTier = LoomLoot_GetItemTier(item);
        uint32 cap   = LoomLoot_GetTierAffixCap(itemTier);
        uint32 count = LoomLoot_GetItemAffixCount(item);
        if (count >= cap)
        {
            Msg(player, "That item is already at its affix cap.");
            return;
        }

        uint32 costCopper = def->goldCost * LOOM_COPPER_PER_GOLD;
        if (!player->HasEnoughMoney(costCopper))
        {
            Msg(player, "You can no longer afford this affix (" + std::to_string(def->goldCost) + "g).");
            return;
        }

        // Add the affix FIRST; only charge gold if it actually applied. If the
        // pool has no distinct-stat candidate at this tier, AddOneAffix returns
        // false and we charge nothing.
        std::string affixName;
        if (!LoomLoot_AddOneAffix(player, item, def->affixTier, affixName))
        {
            Msg(player, "No new affix could be applied to that item right now.");
            return;
        }

        // Affix applied — debit the gold (negative int32 == spend).
        player->ModifyMoney(-static_cast<int32>(costCopper));

        std::string nice = affixName.empty() ? std::string("an affix") : ("|cffFFD700" + affixName + "|r");
        Msg(player, "Imbued " + std::string(proto->Name1) + " with " + nice +
                    " for " + std::to_string(def->goldCost) + "g. (" +
                    std::to_string(count + 1) + "/" + std::to_string(cap) + " affixes)");
    }

    static void Msg(Player* player, std::string const& text)
    {
        if (player && player->GetSession())
            ChatHandler(player->GetSession()).PSendSysMessage("|cff00FF96[Affix]|r {}", text);
    }

    void Register() override
    {
        OnCheckCast += SpellCheckCastFn(spell_loom_affix_purchase::CheckCast);
        OnEffectHitTarget += SpellEffectFn(
            spell_loom_affix_purchase::HandleEnchant, EFFECT_0, SPELL_EFFECT_ENCHANT_ITEM);
    }
};

void AddSC_loom_loot_affixpurchase()
{
    RegisterSpellScript(spell_loom_affix_purchase);
}
