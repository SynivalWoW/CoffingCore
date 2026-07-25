/*
 * mod-loom — LoomTree0Refund.cpp
 *
 * The Worldsoul tree-0 RETIREMENT refund (the Worldsoul -> Perks flip). The account-wide
 * "Worldsoul" Rune Ember passive tree (tree-0) is retired; in compensation, the FIRST character
 * of each account to log in after the flip receives, ONCE:
 *   - 1 random max-rank (10) Utility perk, free (its committed XP is added to the perk-XP pool so
 *     spendable stays consistent);
 *   - a full Tier-2 raid set + jewelry + weapons, each stamped with the top tier (Ramza's Luminant)
 *     and Ramza-tier affixes (the codebase's real "highest affix rating" — there is no "Sylestrial").
 *
 * The tier/affix stamp reuses mod-loom-loot's `LoomLoot_StampTier` + `LoomLoot_AddOneAffix` (random
 * top-tier affixes — the proven LoomCraft path), called cross-module by forward declaration the way
 * mod-torment calls LoomLoot_AutoSellBags (both modules link static into one `modules.lib`). Gated by
 * Loom.Perks.Enable so it only fires at/after the flip. Idempotent per account via
 * account_loom_tree0_refund (and AC allows only one session per account, so a given account's login
 * is inherently serialized — no concurrent-first-login double-grant).
 */
#include "Chat.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Item.h"
#include "Log.h"
#include "Mail.h"
#include "Player.h"
#include "ScriptMgr.h"
#include <string>
#include <unordered_map>
#include <vector>

// ── cross-module (mod-loom-loot) — forward declarations (resolved at link, same binary) ────────────
enum LootTier : uint8;   // LOOM_TIER_HEROIC = 1 ... LOOM_TIER_RAMZA_LUMINANT = 5
void   LoomLoot_StampTier(Item* item, Player* player, LootTier tier);
uint32 LoomLoot_GetTierAffixCap(LootTier tier);                                          // per-tier affix cap (Ramza = 3)
bool   LoomLoot_AddOneAffix(Player* player, Item* item, LootTier affixTier, std::string& outAffixName);

namespace
{
    bool g_enabled = false;
    constexpr uint64 RANK10_COMMITTED = 3872167969ULL;   // CUMULATIVE committed XP of a rank-10 perk (sum of the
                                                         // 25M x1.5 ladder r1..r9 + the 2B r10 step) — matches the
                                                         // migration's lifetime seed, so the free perk costs nothing spendable
    constexpr uint8  TIER_RAMZA  = 5;                     // LOOM_TIER_RAMZA_LUMINANT (top tier, x2.50)
    constexpr uint8  TIER_HEROIC = 1;                     // LOOM_TIER_HEROIC (affix-fallback floor)

    // Tier-2 raid set (Head/Shoulder/Chest/Hands/Legs/Feet/Wrists/Waist) per class id + shared
    // jewelry (2 rings, 2 trinkets, neck) + a caster + a physical weapon. DK (6) substitutes the
    // Warrior set (no classic T2 DK). Ids verified vs item_template (see PERKS_FLIP_RUNBOOK.md).
    std::unordered_map<uint8, std::vector<uint32>> g_set = {
        { 1,  {16963,16961,16966,16964,16962,16965,16959,16960} },   // Warrior   — Battlegear of Wrath
        { 2,  {16955,16953,16958,16956,16954,16957,16951,16952} },   // Paladin   — Judgement
        { 3,  {16939,16937,16942,16940,16938,16941,16935,16936} },   // Hunter    — Dragonstalker
        { 4,  {16908,16832,16905,16907,16909,16906,16911,16910} },   // Rogue     — Bloodfang
        { 5,  {16921,16924,16923,16920,16922,16919,16926,16925} },   // Priest    — Transcendence
        { 6,  {16963,16961,16966,16964,16962,16965,16959,16960} },   // DK        — (Warrior substitute)
        { 7,  {16947,16945,16950,16948,16946,16949,16943,16944} },   // Shaman    — Ten Storms
        { 8,  {16914,16917,16916,16913,16915,16912,16918,16818} },   // Mage      — Netherwind
        { 9,  {16929,16932,16931,16928,16930,16927,16934,16933} },   // Warlock   — Nemesis
        { 11, {16900,16902,16897,16899,16901,16898,16904,16903} },   // Druid     — Stormrage
    };
    const std::vector<uint32> g_shared = { 18821, 19403, 18820, 18406, 18814, 17103, 17182 };

    void EnsureTable()
    {
        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `account_loom_tree0_refund` ("
            "`account` INT UNSIGNED NOT NULL,"
            "`done` TINYINT UNSIGNED NOT NULL DEFAULT 1,"
            "PRIMARY KEY (`account`)"
            ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
    }

    void GrantRandomUtilityPerk(uint32 account)
    {
        QueryResult r = WorldDatabase.Query(
            "SELECT perk_id FROM mod_loom_perks WHERE category = 'Utility' AND class_mask = 0 "
            "ORDER BY RAND() LIMIT 1");
        if (!r)
            return;
        uint32 perkId = r->Fetch()[0].Get<uint32>();
        CharacterDatabase.Execute(
            "INSERT INTO account_loom_perk_ranks (account, perk_id, `rank`) VALUES ({}, {}, 10) "
            "ON DUPLICATE KEY UPDATE `rank` = GREATEST(`rank`, 10)", account, perkId);
        CharacterDatabase.Execute(
            "INSERT INTO account_loom_perk_xp (account, lifetime, siphon) VALUES ({}, {}, 1) "
            "ON DUPLICATE KEY UPDATE lifetime = lifetime + {}", account, RANK10_COMMITTED, RANK10_COMMITTED);
    }

    // Stamp top tier + fill the tier's affix cap with random TOP-tier affixes (the codebase's
    // "highest affix rating"), falling back to lower tiers if a band is sparse — exactly the
    // proven LoomCraft path (LoomCraft.cpp). Works on any owned item with a GUID.
    void StampItem(Player* player, Item* item)
    {
        LoomLoot_StampTier(item, player, LootTier(TIER_RAMZA));
        uint32 cap = LoomLoot_GetTierAffixCap(LootTier(TIER_RAMZA));   // 3 at Ramza
        for (uint32 n = 0; n < cap; ++n)
        {
            std::string affixName;
            for (int t = TIER_RAMZA; t >= TIER_HEROIC; --t)
                if (LoomLoot_AddOneAffix(player, item, LootTier(t), affixName))
                    break;
        }
    }

    void GrantGear(Player* player)
    {
        std::vector<uint32> entries;
        if (auto it = g_set.find(player->getClass()); it != g_set.end())
            entries = it->second;
        entries.insert(entries.end(), g_shared.begin(), g_shared.end());

        // Bags first (the proven in-inventory stamp path; the 15-item set fits a 16-slot backpack).
        // Anything that doesn't fit is stamped + MAILED so nothing is ever lost.
        std::vector<Item*> overflow;
        for (uint32 entry : entries)
        {
            ItemPosCountVec dest;
            if (player->CanStoreNewItem(NULL_BAG, NULL_SLOT, dest, entry, 1) == EQUIP_ERR_OK)
            {
                if (Item* item = player->StoreNewItem(dest, entry, true))
                    StampItem(player, item);
            }
            else if (Item* item = Item::CreateItem(entry, 1, player))
            {
                StampItem(player, item);
                overflow.push_back(item);
            }
        }

        for (size_t i = 0; i < overflow.size(); i += MAX_MAIL_ITEMS)
        {
            CharacterDatabaseTransaction trans = CharacterDatabase.BeginTransaction();
            MailDraft draft("Worldsoul Retirement Refund",
                            "Your bags were full \xE2\x80\x94 the rest of your top-tier Tier-2 set is enclosed.");
            for (size_t j = i; j < overflow.size() && j < i + MAX_MAIL_ITEMS; ++j)
            {
                overflow[j]->SaveToDB(trans);
                draft.AddItem(overflow[j]);
            }
            draft.SendMailTo(trans, MailReceiver(player), MailSender(player));
            CharacterDatabase.CommitTransaction(trans);
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomTree0RefundPlayerScript : public PlayerScript
{
public:
    LoomTree0RefundPlayerScript() : PlayerScript("LoomTree0RefundPlayerScript", { PLAYERHOOK_ON_LOGIN }) {}

    void OnPlayerLogin(Player* player) override
    {
        if (!g_enabled || !player)
            return;
        uint32 acct = player->GetSession()->GetAccountId();
        if (CharacterDatabase.Query("SELECT 1 FROM account_loom_tree0_refund WHERE account = {}", acct))
            return;   // this account already got its Worldsoul retirement refund
        CharacterDatabase.DirectExecute("INSERT IGNORE INTO account_loom_tree0_refund (account) VALUES ({})", acct);

        GrantRandomUtilityPerk(acct);   // applies on next perk re-apply (login)
        GrantGear(player);
        ChatHandler(player->GetSession()).PSendSysMessage(
            "|cff00ff00[CoffingQuest]|r Worldsoul has been retired \xE2\x80\x94 your Rune Embers are refunded as a "
            "free max-rank Utility perk and a full top-tier Tier-2 set. Welcome to the Perks system!");
    }
};

class LoomTree0RefundWorldScript : public WorldScript
{
public:
    LoomTree0RefundWorldScript() : WorldScript("LoomTree0RefundWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        // Fire ONLY at/after the ACTUAL flip: Perks live AND the Worldsoul tree retired. Gating on
        // Loom.SkillTree.Enable==false (not just Loom.Perks.Enable) is critical: during the pre-flip
        // coexistence window Loom.Perks.Enable is already 1 (perks run alongside the live Worldsoul
        // tree), so keying the refund on it alone would hand every account a free T2 set on the next
        // login the moment the server is rebuilt — BEFORE the migration and before the operator
        // intends the flip. Worldsoul being disabled is the unambiguous "the flip happened" signal.
        g_enabled = sConfigMgr->GetOption<bool>("Loom.Perks.Enable", false) &&
                    !sConfigMgr->GetOption<bool>("Loom.SkillTree.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        if (!g_enabled)
            return;
        EnsureTable();
        LOG_INFO("module", "mod-loom: tree-0 retirement refund ARMED (first login per account).");
    }
};

void AddSC_loom_tree0_refund()
{
    new LoomTree0RefundPlayerScript();
    new LoomTree0RefundWorldScript();
}
