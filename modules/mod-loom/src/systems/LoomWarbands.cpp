/*
 * mod-loom — LoomWarbands.cpp   (see LoomWarbands.h)
 *
 * Warbands Phase 1: shared account-wide gold ledger + Realm Bank tab-purchase
 * gate. Everything else the Warbands panel shows (Vault, Realm Bank contents)
 * is read straight off the existing CS 60-63/SS 110-111 and CS 50-55/SS 105-107
 * opcode bands — this file does not duplicate that state.
 *
 * Wire:
 *   CS 2026 REQUEST_WARBAND_GOLD_STATE     ""                 -> SS 2036
 *   CS 2027 REQUEST_WARBAND_GOLD_DEPOSIT   "<copper>"         -> SS 2040 + SS 2036 resync
 *   CS 2028 REQUEST_WARBAND_GOLD_WITHDRAW  "<copper>"         -> SS 2040 + SS 2036 resync
 *   CS 2029 REQUEST_WARBAND_TAB_PURCHASE   "<tab_index>"      -> SS 2040 + SS 2036 resync
 *   SS 2036 SEND_WARBAND_GOLD_STATE        "<copper>,<tabsUnlocked>,<nextTabCostCopper|0>"
 *   SS 2040 SEND_WARBAND_RESULT            "1,<msg>" | "0,<msg>"  (shared toast)
 *
 * Warbands Phase 3 (2026-07-02): Warband Currency — a general "account-shared
 * currency" mechanism. DP/Embers are deliberately NOT re-pointed through this
 * (per the plan's explicit recommendation — don't risk two stable shipped
 * systems for naming purity). This ships as new currencies only, content-
 * authored via mod_loom_warband_currency_defs (world DB, empty by default —
 * seeding actual currencies is a content task, not an engine task).
 *
 *   CS 2030 REQUEST_WARBAND_CURRENCY_STATE ""                 -> SS 2037
 *   SS 2037 SEND_WARBAND_CURRENCY_STATE    "<key>,<amount>;..."  (only keys present in the defs table)
 *
 * Warbands Phase 4 (2026-07-02): XP mentor bonus. +5% XP per max-level (80)
 * character on the account, capped at 5 alts (+25%). Applied as an ADDITIONAL
 * multiplier at the SAME OnPlayerGiveXP hook LoomPerks' XP siphon already uses
 * (mod-loom convention: one hook, many PlayerScripts). Ordering matters and is
 * enforced by loader.cpp's REGISTRATION order (AddSC_loom_perks() runs before
 * AddSC_loom_warbands() — PlayerScript hooks fire in registration order): Perks'
 * siphon reads `amount` FIRST (computing its 10% cut off the pre-bonus value),
 * THEN this hook inflates `amount` for the player's own gain — so the mentor
 * bonus boosts the player's leveling speed WITHOUT inflating the Perks siphon
 * draw, per the plan's explicit balance goal. If loader.cpp's call order is ever
 * reshuffled, re-verify this ordering holds.
 *
 * Alt count is cached per-account (recomputed on login; a level-up mid-session
 * on a DIFFERENT simultaneously-logged-in account character won't invalidate an
 * already-cached count until that other character's own next login — acceptable
 * v1 staleness, not a correctness bug for the common single-active-character case).
 *
 *   CS 2032 REQUEST_WARBAND_XP_BONUS_STATE ""                 -> SS 2039
 *   SS 2039 SEND_WARBAND_XP_BONUS_STATE    "<altCount>,<pct>"
 *
 * Gold ledger discipline mirrors every other Loom system that touches player
 * money (LoomAttunement/LoomEconomy/LoomEnchants/LoomManastorm/LoomObjectives —
 * none of them wrap Player::ModifyMoney in a DB transaction; it's an in-memory
 * change persisted on the player's normal save cycle, same as stock AC). The
 * account_loom_warband_gold row itself is written with DirectExecute so a
 * resync's SELECT always sees the just-written value, matching the Realm/
 * Resource Bank precedent.
 *
 * TAB COST CURVE — LOCKED 2026-07-03 (user decision): tab 1 costs 200g; each
 * subsequent tab costs 25% more than the previous (tab2=250g, tab3=312.5g,
 * tab4=390.625g, tab5=488.28125g, rounded to whole copper). Implemented as a
 * formula (base cost + compounding growth %), not a hardcoded list, so it's
 * conf-retunable without a recompile: Loom.Warbands.TabBaseCostCopper (default
 * 2,000,000 = 200g) and Loom.Warbands.TabCostGrowthPct (default 25). ALL 5
 * tabs now cost gold — tab 1 is no longer free (superseding the overnight-
 * build placeholder, which gave tab 1 away and only charged for tabs 2-5).
 */
#include "LoomWarbands.h"
#include "LoomComm.h"
#include "Chat.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "DBCStores.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "World.h"
#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <string>
#include <unordered_map>

namespace
{
    bool g_enabled = true;

    // Loom.Warbands.TabBaseCostCopper — cost of tab 1. Loom.Warbands.TabCostGrowthPct
    // — percent more each subsequent tab costs than the previous (compounding).
    uint64 g_tabBaseCostCopper  = 2000000;   // 200g
    double g_tabCostGrowthPct   = 25.0;

    constexpr uint32 MAX_TABS = 5;   // matches LoomRealmBank's MAX_TABS

    // Phase 4: XP mentor bonus constants.
    constexpr uint32 MENTOR_MAX_LEVEL_CHAR = 80;   // WotLK 3.3.5 level cap
    constexpr uint32 MENTOR_ALT_CAP        = 5;    // stacks up to 5 max-level alts
    constexpr double MENTOR_PCT_PER_ALT    = 5.0;  // +5% XP per max-level alt

    // account_id -> cached max-level-alt count, recomputed on each login of any
    // character on that account (see LoomWarbandsPlayerScript::OnPlayerLogin).
    std::unordered_map<uint32, uint32> g_altCountCache;

    uint32 AccountOf(Player* p) { return p && p->GetSession() ? p->GetSession()->GetAccountId() : 0; }

    // Warbands achievements (2026-07-03, custom Achievement.dbc ids 10000-10007,
    // category 20000 "Warbands"). Direct-grant, zero criteria — AzerothCore's
    // Player::CompletedAchievement() already no-ops via its own HasAchieved()
    // check if the character already has it, so callers don't need their own
    // idempotency guard. Achievements are inherently per-CHARACTER in this era's
    // client (no account-wide achievement concept in 3.3.5) — granted to
    // whichever character actually performed the triggering action.
    void GrantAchievement(Player* player, uint32 achievementId)
    {
        if (!player)
            return;
        if (AchievementEntry const* ach = sAchievementStore.LookupEntry(achievementId))
            player->CompletedAchievement(ach);
    }

    uint64 GoldRow(uint32 accountId)
    {
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT copper FROM account_loom_warband_gold WHERE account_id = {}", accountId))
            return r->Fetch()[0].Get<uint64>();
        return 0;
    }

    uint32 TabsUnlockedRow(uint32 accountId)
    {
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT tabs_unlocked FROM account_loom_warband_bank_tabs WHERE account_id = {}", accountId))
            return r->Fetch()[0].Get<uint8>();
        return 0;   // no row yet = no tabs purchased (tab 1 costs gold too — 2026-07-03 decision)
    }

    // Cost to unlock the NEXT tab beyond tabsUnlocked (1-indexed tab number =
    // tabsUnlocked+1). 0 = already maxed (5 tabs). cost(tab N) = base *
    // growth^(N-1), so cost(tab 1) = base, cost(tab 2) = base*growth, etc.
    uint64 NextTabCost(uint32 tabsUnlocked)
    {
        if (tabsUnlocked >= MAX_TABS)
            return 0;
        double mult = std::pow(1.0 + g_tabCostGrowthPct / 100.0, double(tabsUnlocked));
        return uint64(std::llround(double(g_tabBaseCostCopper) * mult));
    }

    void SendGoldState(Player* player)
    {
        uint32 accountId = AccountOf(player);
        if (!accountId)
            return;
        uint32 tabsUnlocked = TabsUnlockedRow(accountId);
        Loom::Send(player, Loom::SS::SEND_WARBAND_GOLD_STATE,
                   std::to_string(GoldRow(accountId)) + "," + std::to_string(tabsUnlocked) + "," +
                   std::to_string(NextTabCost(tabsUnlocked)));
    }

    void Result(Player* player, bool ok, std::string const& msg)
    {
        Loom::Send(player, Loom::SS::SEND_WARBAND_RESULT, (ok ? "1," : "0,") + msg);
    }

    // ── Phase 3: Warband Currency ───────────────────────────────────────────────

    // Only currencies registered in the world-DB defs table are ever sent to the
    // client — an account row for a since-unregistered key is simply skipped
    // (inert, not deleted; if the key is re-registered later its balance is
    // still there).
    void SendCurrencyState(Player* player)
    {
        uint32 accountId = AccountOf(player);
        if (!accountId)
            return;
        std::string body;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT currency_key, amount FROM account_loom_warband_currency WHERE account_id = {}", accountId))
        {
            do
            {
                Field* f = r->Fetch();
                std::string key = f[0].Get<std::string>();
                if (!WorldDatabase.Query("SELECT 1 FROM mod_loom_warband_currency_defs WHERE currency_key = '{}'", key))
                    continue;   // key no longer registered — skip, don't send
                if (!body.empty())
                    body += ";";
                body += key + "," + std::to_string(f[1].Get<uint64>());
            } while (r->NextRow());
        }
        Loom::Send(player, Loom::SS::SEND_WARBAND_CURRENCY_STATE, body);
    }

    void OnCurrencyState(Player* player, std::string const& /*body*/)
    {
        if (!player)
            return;
        SendCurrencyState(player);
    }

    // ── Phase 4: XP mentor bonus ────────────────────────────────────────────────

    uint32 RecomputeAltCount(uint32 accountId)
    {
        uint32 count = 0;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT COUNT(*) FROM characters WHERE account = {} AND level >= {}",
                accountId, MENTOR_MAX_LEVEL_CHAR))
            count = r->Fetch()[0].Get<uint32>();
        g_altCountCache[accountId] = count;
        return count;
    }

    uint32 CachedAltCount(uint32 accountId)
    {
        auto it = g_altCountCache.find(accountId);
        return it != g_altCountCache.end() ? it->second : RecomputeAltCount(accountId);
    }

    uint32 MentorBonusPct(uint32 altCount)
    {
        return uint32(std::min(altCount, MENTOR_ALT_CAP) * uint32(MENTOR_PCT_PER_ALT));
    }

    void SendXpBonusState(Player* player)
    {
        uint32 accountId = AccountOf(player);
        if (!accountId)
            return;
        uint32 alts = CachedAltCount(accountId);
        Loom::Send(player, Loom::SS::SEND_WARBAND_XP_BONUS_STATE,
                   std::to_string(alts) + "," + std::to_string(MentorBonusPct(alts)));
    }

    void OnXpBonusState(Player* player, std::string const& /*body*/)
    {
        if (!player)
            return;
        SendXpBonusState(player);
    }

    // ── opcode handlers ─────────────────────────────────────────────────────────

    void OnGoldState(Player* player, std::string const& /*body*/)
    {
        if (!player)
            return;
        SendGoldState(player);
    }

    // CS 2027 "<copper>" — move copper FROM the character's own money INTO the
    // account-wide warband gold ledger.
    void OnGoldDeposit(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 accountId = AccountOf(player);
        if (!accountId)
            return;

        uint64 want = uint64(strtoull(body.c_str(), nullptr, 10));
        if (!want)
        {
            Result(player, false, "Enter an amount to deposit.");
            return;
        }
        // Player::GetMoney()/ModifyMoney() are uint32/int32 (stock AC); clamp so
        // the negation below can never overflow, even though a single deposit
        // this large is not realistically reachable (player money itself is
        // capped at uint32 range).
        want = std::min<uint64>(want, uint64(INT32_MAX));
        if (want > uint64(player->GetMoney()))
        {
            Result(player, false, "You don't have that much gold.");
            return;
        }

        player->ModifyMoney(-int32(want));
        CharacterDatabase.DirectExecute(
            "INSERT INTO account_loom_warband_gold (account_id, copper, lifetime_deposited) "
            "VALUES ({}, {}, {}) "
            "ON DUPLICATE KEY UPDATE copper = copper + {}, lifetime_deposited = lifetime_deposited + {}",
            accountId, want, want, want, want);

        Result(player, true, "Deposited to the Warband Bank.");
        SendGoldState(player);

        // Achievements: "Opening the Vault" (10000, any deposit) always fires —
        // CompletedAchievement() no-ops if this character already has it.
        // "Warband Treasurer" (10001, 10,000g lifetime) needs the just-updated
        // lifetime total, so it's a fresh SELECT rather than reusing `want`.
        GrantAchievement(player, 10000);
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT lifetime_deposited FROM account_loom_warband_gold WHERE account_id = {}", accountId))
        {
            if (r->Fetch()[0].Get<uint64>() >= 100000000)   // 10,000g
                GrantAchievement(player, 10001);
        }
    }

    // CS 2028 "<copper>" — move copper FROM the account-wide ledger back onto
    // the acting character.
    void OnGoldWithdraw(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 accountId = AccountOf(player);
        if (!accountId)
            return;

        uint64 want = uint64(strtoull(body.c_str(), nullptr, 10));
        if (!want)
        {
            Result(player, false, "Enter an amount to withdraw.");
            return;
        }
        // Clamp BEFORE the have-check (not after) — clamping after would silently
        // debit the ledger for the full `want` while only crediting the character
        // INT32_MAX, losing the difference.
        want = std::min<uint64>(want, uint64(INT32_MAX));
        uint64 have = GoldRow(accountId);
        if (want > have)
        {
            Result(player, false, "The Warband Bank doesn't hold that much.");
            return;
        }

        // DirectExecute the debit FIRST — if the server crashes between the two
        // writes, the failure mode is "gold vanished from the ledger" (bad, but
        // recoverable via `.modify money` support ticket) rather than "gold
        // duped onto the character AND still sitting in the ledger."
        CharacterDatabase.DirectExecute(
            "UPDATE account_loom_warband_gold SET copper = copper - {} WHERE account_id = {}",
            want, accountId);
        player->ModifyMoney(int32(want));

        Result(player, true, "Withdrawn from the Warband Bank.");
        SendGoldState(player);
    }

    // CS 2029 "<tab_index>" — purchase the NEXT Realm Bank tab (must equal
    // tabsUnlocked+1; no skipping). Debits the warband gold ledger, not the
    // character's own money — tab unlocks are an account-wide purchase.
    void OnTabPurchase(Player* player, std::string const& body)
    {
        if (!player)
            return;
        uint32 accountId = AccountOf(player);
        if (!accountId)
            return;

        uint32 wantTab = uint32(strtoul(body.c_str(), nullptr, 10));
        uint32 tabsUnlocked = TabsUnlockedRow(accountId);
        if (wantTab != tabsUnlocked + 1 || wantTab > MAX_TABS)
        {
            Result(player, false, "Invalid tab.");
            return;
        }

        uint64 cost = NextTabCost(tabsUnlocked);
        uint64 have = GoldRow(accountId);
        if (cost > have)
        {
            Result(player, false, "Not enough Warband gold — deposit more first.");
            return;
        }

        CharacterDatabase.DirectExecute(
            "UPDATE account_loom_warband_gold SET copper = copper - {} WHERE account_id = {}",
            cost, accountId);
        CharacterDatabase.DirectExecute(
            "INSERT INTO account_loom_warband_bank_tabs (account_id, tabs_unlocked) VALUES ({}, {}) "
            "ON DUPLICATE KEY UPDATE tabs_unlocked = {}",
            accountId, wantTab, wantTab);

        Result(player, true, "Unlocked Realm Bank tab " + std::to_string(wantTab) + ".");
        SendGoldState(player);

        if (wantTab == MAX_TABS)
            GrantAchievement(player, 10002);   // "Fully Stocked"
    }
}

uint32 LoomWarbands_TabsUnlocked(uint32 accountId)
{
    return accountId ? TabsUnlockedRow(accountId) : 0;
}

uint32 LoomWarbands_GetCachedAltCount(uint32 accountId)
{
    return accountId ? CachedAltCount(accountId) : 0;
}

uint64 LoomWarbands_GetNextTabCost(uint32 tabsUnlocked)
{
    return NextTabCost(tabsUnlocked);
}

uint32 LoomWarbands_GetMentorBonusPct(uint32 altCount)
{
    return MentorBonusPct(altCount);
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomWarbandsWorldScript : public WorldScript
{
public:
    LoomWarbandsWorldScript() : WorldScript("LoomWarbandsWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.Warbands.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
        g_tabBaseCostCopper = sConfigMgr->GetOption<uint32>("Loom.Warbands.TabBaseCostCopper", 2000000);
        g_tabCostGrowthPct  = double(sConfigMgr->GetOption<float>("Loom.Warbands.TabCostGrowthPct", 25.0f));

        LOG_INFO("module", "mod-loom: warbands {} (tab curve: base {}c, +{}%/tab).",
                 g_enabled ? "ENABLED" : "DISABLED", g_tabBaseCostCopper, g_tabCostGrowthPct);
        if (!g_enabled)
            return;

        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `account_loom_warband_gold` ("
            "`account_id` INT UNSIGNED NOT NULL,"
            "`copper` BIGINT UNSIGNED NOT NULL DEFAULT 0,"
            "`lifetime_deposited` BIGINT UNSIGNED NOT NULL DEFAULT 0,"
            "PRIMARY KEY (`account_id`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
        // Belt-and-suspenders: an account whose row already existed before this
        // column was added (e.g. from tonight's overnight build) needs the ALTER
        // too — CREATE TABLE IF NOT EXISTS is a no-op on an existing table.
        // NOTE: "ADD COLUMN IF NOT EXISTS" is not supported by this server's
        // MySQL/MariaDB version (real boot failure, [1064] syntax error) — probe
        // INFORMATION_SCHEMA first instead, same guarded pattern already proven
        // in LoomObjectives.cpp's EnsureColumn().
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT COUNT(*) FROM INFORMATION_SCHEMA.COLUMNS "
                "WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'account_loom_warband_gold' "
                "AND COLUMN_NAME = 'lifetime_deposited'"))
        {
            if ((*r)[0].Get<uint64>() == 0)
                CharacterDatabase.DirectExecute(
                    "ALTER TABLE `account_loom_warband_gold` "
                    "ADD COLUMN `lifetime_deposited` BIGINT UNSIGNED NOT NULL DEFAULT 0");
        }
        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `account_loom_warband_bank_tabs` ("
            "`account_id` INT UNSIGNED NOT NULL,"
            "`tabs_unlocked` TINYINT UNSIGNED NOT NULL DEFAULT 1,"
            "PRIMARY KEY (`account_id`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `account_loom_warband_currency` ("
            "`account_id` INT UNSIGNED NOT NULL,"
            "`currency_key` VARCHAR(32) NOT NULL,"
            "`amount` BIGINT UNSIGNED NOT NULL DEFAULT 0,"
            "PRIMARY KEY (`account_id`,`currency_key`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
        WorldDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `mod_loom_warband_currency_defs` ("
            "`currency_key` VARCHAR(32) NOT NULL,"
            "`display_name` VARCHAR(64) NOT NULL,"
            "`icon` VARCHAR(128) NOT NULL DEFAULT '',"
            "PRIMARY KEY (`currency_key`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        Loom::RegisterHandler(Loom::CS::REQUEST_WARBAND_GOLD_STATE,    OnGoldState);
        Loom::RegisterHandler(Loom::CS::REQUEST_WARBAND_GOLD_DEPOSIT,  OnGoldDeposit);
        Loom::RegisterHandler(Loom::CS::REQUEST_WARBAND_GOLD_WITHDRAW, OnGoldWithdraw);
        Loom::RegisterHandler(Loom::CS::REQUEST_WARBAND_TAB_PURCHASE,  OnTabPurchase);
        Loom::RegisterHandler(Loom::CS::REQUEST_WARBAND_CURRENCY_STATE, OnCurrencyState);
        Loom::RegisterHandler(Loom::CS::REQUEST_WARBAND_XP_BONUS_STATE, OnXpBonusState);
    }
};

// Phase 4: recomputes the alt-count cache on login, applies the mentor bonus on
// every XP gain. Registered AFTER LoomPerksPlayerScript in loader.cpp — see the
// file header comment for why that ordering is load-bearing.
class LoomWarbandsPlayerScript : public PlayerScript
{
public:
    LoomWarbandsPlayerScript() : PlayerScript("LoomWarbandsPlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (!g_enabled || !player)
            return;
        uint32 accountId = AccountOf(player);
        if (!accountId)
            return;
        uint32 alts = RecomputeAltCount(accountId);
        if (alts >= MENTOR_ALT_CAP)
            GrantAchievement(player, 10007);   // "Elder of the Warband"
    }

    void OnPlayerGiveXP(Player* player, uint32& amount, Unit* /*victim*/, uint8 /*xpSource*/) override
    {
        if (!g_enabled || !player || amount == 0)
            return;
        uint32 accountId = AccountOf(player);
        if (!accountId)
            return;
        uint32 pct = MentorBonusPct(CachedAltCount(accountId));
        if (!pct)
            return;
        // Integer scale-up; a few XP of rounding loss on tiny gains is immaterial.
        amount = uint32((uint64(amount) * (100 + pct)) / 100);
    }
};

void AddSC_loom_warbands()
{
    new LoomWarbandsWorldScript();
    new LoomWarbandsPlayerScript();
}
