/*
 * mod-loom — LoomMounts.cpp
 *
 * Server side of the CoffingQuest_Mounts panel's GM-only "Grant All Mounts"
 * button. The panel itself is pure client Lua (it reads the player's known
 * mounts via the stock companion API). The only thing it needs from the server
 * is a single GM-gated "learn every mount" action — this unit provides it.
 *
 * Opcode (clean 2604 slot; canonical registry mod-loom/src/LoomComm.h):
 *   CS 2604 REQUEST_MOUNT_GRANT_ALL  ""  ->  SS 2604 SEND_MOUNT_GRANT_ALL_RESULT
 *                                                "1,<count>" | "0,<reason>"
 *
 * Mount enumeration: a mount is a spell that is an ability of the SKILL_MOUNTS
 * (777) skill line — the same classification the core uses (Player.cpp checks
 * `SkillLine == SKILL_MOUNTS` for flyer detection) and that the client's
 * GetCompanionInfo("MOUNT") surface ultimately reflects. We iterate the spell
 * store once, learn every valid SKILL_MOUNTS spell the player doesn't already
 * know, and reply with the number newly learned. learnSpell() pushes the
 * COMPANION_LEARNED events the client grid listens on, so the panel repaints
 * itself with no extra traffic.
 *
 * GM gate: GetSecurity() >= SEC_GAMEMASTER, mirroring the affix grant-all
 * handler (mod-loom-loot/src/loom_loot_affixcollection.cpp). The button is also
 * hidden client-side for non-GMs, so this is the authoritative re-check.
 */

#include "LoomComm.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "SharedDefines.h"
#include "SpellInfo.h"
#include "SpellMgr.h"
#include "WorldSession.h"
#include <string>

namespace
{
    bool g_enabled = true;

    // A mount = a spell that is an ability of the SKILL_MOUNTS(777) skill line
    // (the same classification grant-all + the client GetCompanionInfo use).
    bool IsMountSpell(uint32 spellId)
    {
        SpellInfo const* info = sSpellMgr->GetSpellInfo(spellId);
        return info && SpellMgr::IsSpellValid(info) && info->IsAbilityOfSkillType(SKILL_MOUNTS);
    }

    // AD-22 vanity: account-wide mount ledger. Mounts were per-character (learned
    // spells); this makes them ACCOUNT-scoped (roam to every char) + earnable +
    // readable by the unified vanity collection (LoomVanity).
    void EnsureMountSchema()
    {
        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `account_loom_mounts` ("
            "`account` INT UNSIGNED NOT NULL,"
            "`spell_id` INT UNSIGNED NOT NULL,"
            "PRIMARY KEY (`account`, `spell_id`),"
            "KEY `idx_account` (`account`)"
            ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
    }

    void RecordMount(uint32 account, uint32 spellId)
    {
        CharacterDatabase.Execute(
            "INSERT IGNORE INTO account_loom_mounts (account, spell_id) VALUES ({}, {})", account, spellId);
    }

    // CS 2604 REQUEST_MOUNT_GRANT_ALL — GM only. Learn every SKILL_MOUNTS spell.
    //   1. GM gate: GetSecurity() >= SEC_GAMEMASTER, else "0,perm".
    //   2. Iterate the spell store; learn each valid SKILL_MOUNTS spell the
    //      player doesn't already have. learnSpell() fires COMPANION_LEARNED.
    //   3. Reply "1,<newlyLearnedCount>".
    void OnRequestMountGrantAll(Player* player, std::string const& /*body*/)
    {
        if (!player || !player->GetSession() || !g_enabled)
            return;

        auto reply = [&](std::string const& msg)
        { Loom::Send(player, Loom::SS::SEND_MOUNT_GRANT_ALL_RESULT, msg); };

        if (player->GetSession()->GetSecurity() < SEC_GAMEMASTER)
        {
            reply("0,perm");
            return;
        }

        uint32 learned = 0;
        uint32 const storeSize = sSpellMgr->GetSpellInfoStoreSize();
        for (uint32 spellId = 1; spellId < storeSize; ++spellId)
        {
            SpellInfo const* spellInfo = sSpellMgr->GetSpellInfo(spellId);
            if (!spellInfo || !SpellMgr::IsSpellValid(spellInfo))
                continue;

            // A mount is an ability of the Mounts (777) skill line.
            if (!spellInfo->IsAbilityOfSkillType(SKILL_MOUNTS))
                continue;

            if (player->HasSpell(spellId))
                continue;

            player->learnSpell(spellId);
            ++learned;
        }

        LOG_INFO("module", "mod-loom: Grant All Mounts by account {} (char {}) — {} new.",
                 player->GetSession()->GetAccountId(), player->GetName(), learned);

        reply("1," + std::to_string(learned));
    }
}

// ============================================================================
// PlayerScript (AD-22) — account-wide mount ledger.
//   • OnPlayerLearnSpell: record any newly-learned mount into the account ledger
//     (covers grant-all, drops, vendor mounts, item teaches — all route through
//     learnSpell -> OnPlayerLearnSpell).
//   • OnPlayerLogin: backfill this char's known mounts into the ledger, then
//     auto-learn every account mount this char still lacks (so mounts roam).
// ============================================================================
class LoomMountsPlayerScript : public PlayerScript
{
public:
    LoomMountsPlayerScript() : PlayerScript("LoomMountsPlayerScript") {}

    void OnPlayerLearnSpell(Player* player, uint32 spellID) override
    {
        if (!g_enabled || !player || !player->GetSession())
            return;
        if (IsMountSpell(spellID))
            RecordMount(player->GetSession()->GetAccountId(), spellID);
    }

    void OnPlayerLogin(Player* player) override
    {
        if (!g_enabled || !player || !player->GetSession())
            return;
        uint32 account = player->GetSession()->GetAccountId();
        // 1. backfill: record every mount this char already knows.
        for (auto const& kv : player->GetSpellMap())
        {
            if (kv.second->State == PLAYERSPELL_REMOVED)
                continue;
            if (IsMountSpell(kv.first))
                RecordMount(account, kv.first);
        }
        // 2. auto-learn: grant every account mount this char is missing.
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT spell_id FROM account_loom_mounts WHERE account = {}", account))
            do {
                uint32 spellId = r->Fetch()[0].Get<uint32>();
                if (sSpellMgr->GetSpellInfo(spellId) && !player->HasSpell(spellId))
                    player->learnSpell(spellId);
            } while (r->NextRow());
    }
};

// ============================================================================
// WorldScript — handler registration + schema self-heal.
// ============================================================================
class LoomMountsWorldScript : public WorldScript
{
public:
    LoomMountsWorldScript() : WorldScript("LoomMountsWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.Mounts.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);

        LOG_INFO("module", "mod-loom: mounts {}.", g_enabled ? "ENABLED" : "DISABLED");
        if (!g_enabled)
            return;

        Loom::RegisterHandler(Loom::CS::REQUEST_MOUNT_GRANT_ALL, OnRequestMountGrantAll);
    }

    void OnStartup() override
    {
        if (g_enabled)
            EnsureMountSchema();
    }
};

void AddSC_loom_mounts()
{
    new LoomMountsPlayerScript();
    new LoomMountsWorldScript();
}
