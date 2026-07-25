/*
 * mod-loom — LoomPrestige.cpp
 *
 * Account-wide prestige system (see LoomPrestige.h). Provides:
 *   • the prestige action  — `.loom prestige` : at max level, reset the
 *     character to level 1, +1 account rank, grant a Token of Prestige.
 *     (Death does NOT prestige and does NOT reset level — prestige is the
 *     only voluntary level-1 reset; normal death is a standard corpse run.)
 *   • GM commands          — `.loom hardcore grant|revoke <char> [tier]`,
 *                            `.loom prestige set <char> <rank>`,
 *                            `.loom prestige status [char]`.
 *   • lookups for LoomTorment — GetRank / GetGrantedTier / RequiredForTier.
 *
 * Tables (characters DB, account-keyed):
 *   account_loom_prestige        (account, prestige_rank)
 *   account_loom_hardcore_grant  (account, max_tier)
 */
#include "LoomPrestige.h"
#include "LoomComm.h"
#include "LoomEconomy.h"
#include "LoomCoA.h"
#include "LoomPerkEffects.h"   // LoomPerkEffects_Recompute — re-sync perk stat ledgers after the level-1 reset
#include "Chat.h"
#include "CharacterCache.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include "ObjectMgr.h"
#include "Pet.h"               // Pet::SynchronizeLevelWithOwner — level reset must re-sync the pet
#include "Player.h"
#include "ScriptMgr.h"
#include "World.h"
#include <cstdlib>
#include <string>

using namespace Acore::ChatCommands;

namespace
{
    bool   g_enabled    = true;
    uint32 g_tokenItem  = 90004;   // Ascension "Token of Prestige" (PrestigeMode.lua CURRENCY)
    uint32 g_minLevel   = 0;       // 0 = use the server's max player level
    // Prestige required per hardcore tier. [2..4] = HC1-3; [5] (HC4) is NOT
    // prestige-gated — it requires clearing all dungeons on HC3 (see LoomTorment).
    uint32 g_req[6]     = {0, 0, 2, 5, 7, 0}; // index by tier; [2..4] used

    uint32 PrestigeMinLevel()
    {
        return g_minLevel ? g_minLevel : sWorld->getIntConfig(CONFIG_MAX_PLAYER_LEVEL);
    }

    void EnsureRow(uint32 account)
    {
        CharacterDatabase.Execute(
            "INSERT IGNORE INTO account_loom_prestige (account, prestige_rank) VALUES ({}, 0)", account);
    }

    // Resolve a character name to its owning account id (0 if unknown).
    uint32 AccountByCharName(std::string const& name)
    {
        ObjectGuid guid = sCharacterCache->GetCharacterGuidByName(name);
        if (!guid)
            return 0;
        return sCharacterCache->GetCharacterAccountIdByGuid(guid);
    }

    // ── Core-faithful character level reset ───────────────────────────────────────────────────────
    // Mirrors the core's own `.reset level` (cs_reset.cpp HandleResetLevelCommand) EXACTLY.
    //
    // This module previously hardcoded `SetLevel(1)` and skipped most of the core's sequence, which
    // was a real bug set:
    //   • A DEATH KNIGHT who prestiged landed at level 1 instead of CONFIG_START_HEROIC_PLAYER_LEVEL (55).
    //   • No _ApplyAllLevelScaleItemMods(false/true) bracket -> heirloom/level-scaled item mods desynced.
    //   • No InitTalentForLevel() -> spent talents survived at level 1.
    //   • No InitRunes/InitTaxiNodesForLevel/InitGlyphsForLevel, no pet re-sync.
    //   • No sScriptMgr->OnPlayerLevelChanged() -> no other module was notified of the level change.
    // Fixed 2026-07-17 and shared by BOTH the real prestige and Dual-Class activation.
    void ResetToStartLevel(Player* player)
    {
        uint8 oldLevel = player->GetLevel();

        uint32 startLevel = !player->IsClass(CLASS_DEATH_KNIGHT, CLASS_CONTEXT_INIT)
                            ? sWorld->getIntConfig(CONFIG_START_PLAYER_LEVEL)
                            : sWorld->getIntConfig(CONFIG_START_HEROIC_PLAYER_LEVEL);

        player->_ApplyAllLevelScaleItemMods(false);
        player->SetLevel(startLevel);
        player->InitRunes();
        player->InitStatsForLevel(true);
        player->InitTaxiNodesForLevel();
        player->InitGlyphsForLevel();
        player->InitTalentForLevel();
        player->SetUInt32Value(PLAYER_XP, 0);
        player->_ApplyAllLevelScaleItemMods(true);

        player->UpdateAllStats();
        player->SetFullHealth();

        if (Pet* pet = player->GetPet())
            pet->SynchronizeLevelWithOwner();

        sScriptMgr->OnPlayerLevelChanged(player, oldLevel);
    }

    // Perform the prestige on a live player. Returns false (with a reason sent)
    // if the player is not eligible.
    bool DoPrestige(Player* player, ChatHandler* handler)
    {
        uint32 minLvl = PrestigeMinLevel();
        if (player->GetLevel() < minLvl)
        {
            handler->PSendSysMessage("|cffff4444[Prestige]|r You must be level {} to prestige.", minLvl);
            return false;
        }
        if (player->IsInCombat())
        {
            handler->PSendSysMessage("|cffff4444[Prestige]|r You cannot prestige while in combat.");
            return false;
        }
        if (!player->IsAlive())
        {
            handler->PSendSysMessage("|cffff4444[Prestige]|r You cannot prestige while dead.");
            return false;
        }

        uint32 account = player->GetSession()->GetAccountId();
        EnsureRow(account);

        // Prestige banks all pending Rune Embers for free (the no-gold path of
        // "earn -> bank on prestige or with gold -> spend in the Skill Tree").
        if (Loom::Economy::GetPending(player->GetGUID().GetCounter()) > 0)
            Loom::Economy::Bank(player, /*payGold=*/false);

        // Reset the character back to level 1.
        //
        // ── ACCOUNT-WIDE PRESERVATION INVARIANT (design default) ───────────────────────────────────
        // A prestige resets ONLY this CHARACTER (level -> class start level, XP -> 0, base stats
        // re-initialized). It MUST NOT wipe or desync any ACCOUNT-WIDE progression:
        //   • Perks       — account_loom_perk_xp + account_loom_perk_ranks (lifetime XP + ranks)
        //   • Collections / wallets (mounts, appearances, toys, companions, currencies)
        // The only account-table write a prestige makes is the prestige-rank bump below; a PRESTIGE
        // performs no DELETE against any account_loom_* table. Do not add one here — it would orphan
        // account-wide unlocks every time any character on the account prestiges.
        //
        // SCOPE UPDATE 2026-07-17 (user-reviewed, this invariant said "user-reviewable"):
        //   • Attunement is no longer account-wide — it was re-keyed PER-CHARACTER to
        //     `character_loom_attunement` (see LoomAttunement.cpp). It is still NOT touched by a
        //     prestige.
        //   • Dual-Class ACTIVATION is a separate, deliberately DESTRUCTIVE path that DOES wipe the
        //     activating character's attunements. That wipe is sanctioned and lives with the
        //     Dual-Class code — not here. A prestige still wipes nothing.
        ResetToStartLevel(player);

        // ── RE-SYNC RUNTIME STAT LEDGERS AFTER THE RESET ──────────────────────────────────────────
        // InitStatsForLevel(true) + UpdateAllStats() re-derive the character's base stats from scratch.
        // Two account-wide systems hold a runtime, reversible stat ledger keyed by the live Player that
        // is only (re)computed at LOGIN / equip / rank-up — so a mid-session prestige leaves them stale:
        //   • Perks (Armor Mastery + the Hunter perk rating/pet ledgers): re-applied here via the
        //     exported LoomPerkEffects_Recompute. It is remove-before-add + idempotent, so calling it now
        //     reverses the pre-reset grant and re-applies it against the freshly re-initialized stats.
        //   • Attunement dividend (account_loom_attunement -> g_applied snapshot): its recompute lives in
        //     LoomAttunement.cpp's anonymous namespace and is NOT exported, so it cannot be driven from
        //     here without that module exposing an entry point. DESIGN DECISION: the dividend is left to
        //     the NEXT-LOGIN path — LoomAttunementPlayerScript::OnPlayerLogin calls RecomputeDividend on
        //     every login, which fully re-applies the (preserved, account-wide) dividend. The dividend is
        //     therefore intact account-wide; it is simply not re-applied to THIS character until relog.
        //     If a same-session re-apply is wanted, the attunement owner should export an
        //     `LoomAttunement_Recompute(Player*)` and we would call it right here (one line).
        LoomPerkEffects_Recompute(player);

        // Bump the account-wide prestige rank.
        CharacterDatabase.Execute(
            "UPDATE account_loom_prestige SET prestige_rank = prestige_rank + 1 WHERE account = {}", account);
        uint32 newRank = Loom::Prestige::GetRank(account);

        // Grant the Token of Prestige (best-effort; item may not be defined yet).
        if (g_tokenItem && sObjectMgr->GetItemTemplate(g_tokenItem))
            player->AddItem(g_tokenItem, 1);

        ChatHandler(player->GetSession()).PSendSysMessage(
            "|cff33ff99[Prestige]|r You have prestiged! Account prestige rank is now |cffffd700{}|r.", newRank);
        LOG_INFO("module", "mod-loom: account {} prestiged to rank {} (char {}).",
                 account, newRank, player->GetName());
        return true;
    }

    // ── command handlers ─────────────────────────────────────────────────────
    bool HandlePrestigeSelf(ChatHandler* handler, char const* /*args*/)
    {
        if (!g_enabled)
        {
            handler->PSendSysMessage("|cffff4444[Prestige]|r Prestige is disabled.");
            return true;
        }
        Player* p = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!p)
            return false;
        DoPrestige(p, handler);
        return true;
    }

    bool HandlePrestigeSet(ChatHandler* handler, char const* args)
    {
        if (!*args)
            return false;
        char* nameTok = strtok((char*)args, " ");
        char* rankTok = strtok(nullptr, " ");
        if (!nameTok || !rankTok)
            return false;
        std::string name = nameTok;
        uint32 rank = uint32(strtoul(rankTok, nullptr, 10));
        uint32 account = AccountByCharName(name);
        if (!account)
        {
            handler->PSendSysMessage("|cffff4444[Prestige]|r No character named '{}'.", name);
            return true;
        }
        EnsureRow(account);
        CharacterDatabase.Execute(
            "UPDATE account_loom_prestige SET prestige_rank = {} WHERE account = {}", rank, account);
        handler->PSendSysMessage("|cff33ff99[Prestige]|r Set account prestige rank for '{}' to {}.", name, rank);
        return true;
    }

    bool HandlePrestigeStatus(ChatHandler* handler, char const* args)
    {
        uint32 account = 0;
        std::string who;
        if (*args)
        {
            who = strtok((char*)args, " ");
            account = AccountByCharName(who);
            if (!account)
            {
                handler->PSendSysMessage("|cffff4444[Prestige]|r No character named '{}'.", who);
                return true;
            }
        }
        else if (handler->GetSession())
        {
            account = handler->GetSession()->GetAccountId();
            who = "you";
        }
        else
            return false;

        uint32 rank = Loom::Prestige::GetRank(account);
        uint32 granted = Loom::Prestige::GetGrantedTier(account);
        // HC4 dungeon-clear progress is tracked by the standalone mod-torment
        // module in account_loom_hardcore_dungeon (a table this module still owns).
        // Read the count directly so prestige stays decoupled from torment's code.
        uint32 dDone = 0;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT COUNT(*) FROM account_loom_hardcore_dungeon WHERE account = {}", account))
            dDone = r->Fetch()[0].Get<uint32>();
        handler->PSendSysMessage(
            "|cff33ff99[Prestige]|r {}: rank |cffffd700{}|r. Hardcore unlocks — "
            "HC1@{}p HC2@{}p HC3@{}p; HC4 = clear all dungeons on HC3 ({} cleared){}.",
            who, rank, g_req[2], g_req[3], g_req[4], dDone,
            granted ? (" [GM grant T" + std::to_string(granted) + "]") : std::string());
        return true;
    }

    bool HandleHardcoreGrant(ChatHandler* handler, char const* args)
    {
        if (!*args)
            return false;
        char* nameTok = strtok((char*)args, " ");
        char* tierTok = strtok(nullptr, " ");
        if (!nameTok)
            return false;
        std::string name = nameTok;
        uint32 tier = tierTok ? uint32(strtoul(tierTok, nullptr, 10)) : 5; // default: all tiers
        if (tier < 2) tier = 2;
        if (tier > 5) tier = 5;
        uint32 account = AccountByCharName(name);
        if (!account)
        {
            handler->PSendSysMessage("|cffff4444[Hardcore]|r No character named '{}'.", name);
            return true;
        }
        CharacterDatabase.Execute(
            "INSERT INTO account_loom_hardcore_grant (account, max_tier) VALUES ({}, {}) "
            "ON DUPLICATE KEY UPDATE max_tier = {}", account, tier, tier);
        handler->PSendSysMessage(
            "|cff33ff99[Hardcore]|r Granted account of '{}' hardcore access up to tier {}.", name, tier);
        return true;
    }

    bool HandleHardcoreRevoke(ChatHandler* handler, char const* args)
    {
        if (!*args)
            return false;
        std::string name = strtok((char*)args, " ");
        uint32 account = AccountByCharName(name);
        if (!account)
        {
            handler->PSendSysMessage("|cffff4444[Hardcore]|r No character named '{}'.", name);
            return true;
        }
        CharacterDatabase.Execute(
            "DELETE FROM account_loom_hardcore_grant WHERE account = {}", account);
        handler->PSendSysMessage("|cff33ff99[Hardcore]|r Revoked hardcore grant for account of '{}'.", name);
        return true;
    }

    // ── GM admin grants (gated SEC_GAMEMASTER in the command table) ──────────
    bool HandleGmGiveEmbers(ChatHandler* handler, char const* args)
    {
        Player* p = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!p) return false;
        uint64 amount = (args && *args) ? strtoull(args, nullptr, 10) : 0;
        if (!amount)
        {
            handler->PSendSysMessage("|cffff4444[Loom]|r Usage: .loom give embers <amount>");
            return true;
        }
        Loom::Economy::Grant(p, amount);  // honors the banking model — bank with /embers bank
        return true;
    }

    bool HandleGmGivePoints(ChatHandler* handler, char const* args)
    {
        Player* p = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!p) return false;
        uint64 amount = (args && *args) ? strtoull(args, nullptr, 10) : 0;
        if (!amount)
        {
            handler->PSendSysMessage("|cffff4444[Loom]|r Usage: .loom give points <amount>");
            return true;
        }
        Loom::CoA::Grant(p, amount);
        handler->PSendSysMessage("|cff33ff99[Loom]|r Granted |cffffd700{}|r Ascendance Points.", amount);
        return true;
    }

    // ── client UI transport: feeds the CoffingQuest prestige panel (WS4) ─────
    void SendPrestigeData(Player* player)
    {
        if (!player)
            return;
        uint32 acct = player->GetSession()->GetAccountId();
        // "<rank>;<grantedTier>;<req2>;<req3>;<req4>;<minLevel>;<curLevel>"
        Loom::Send(player, Loom::SS::SEND_PRESTIGE_DATA,
            std::to_string(Loom::Prestige::GetRank(acct)) + ";" +
            std::to_string(Loom::Prestige::GetGrantedTier(acct)) + ";" +
            std::to_string(g_req[2]) + ";" + std::to_string(g_req[3]) + ";" +
            std::to_string(g_req[4]) + ";" + std::to_string(PrestigeMinLevel()) + ";" +
            std::to_string(player->GetLevel()));
    }

    void OnRequestPrestigeData(Player* player, std::string const& /*body*/)
    {
        SendPrestigeData(player);
    }

    void OnRequestPrestigeDo(Player* player, std::string const& /*body*/)
    {
        if (!g_enabled || !player)
            return;
        ChatHandler handler(player->GetSession());
        if (DoPrestige(player, &handler))
            SendPrestigeData(player);   // refresh the panel after a successful prestige
    }
}

namespace Loom
{
    namespace Prestige
    {
        uint32 GetRank(uint32 account)
        {
            if (QueryResult r = CharacterDatabase.Query(
                    "SELECT prestige_rank FROM account_loom_prestige WHERE account = {}", account))
                return r->Fetch()[0].Get<uint32>();
            return 0;
        }

        uint32 GetGrantedTier(uint32 account)
        {
            if (QueryResult r = CharacterDatabase.Query(
                    "SELECT max_tier FROM account_loom_hardcore_grant WHERE account = {}", account))
                return r->Fetch()[0].Get<uint32>();
            return 0;
        }

        uint32 RequiredForTier(uint32 tier)
        {
            // Only HC1-3 (tiers 2-4) are prestige-gated; HC4 uses the dungeon gate.
            return (tier >= 2 && tier <= 4) ? g_req[tier] : 0;
        }

        // See the header for the contract. Exists so Dual-Class activation can perform the
        // prestige-style level reset WITHOUT it counting as a real prestige (bumpRank=false) and
        // WITHOUT the free ember banking (bankEmbers=false). The eligibility MAX-LEVEL check is
        // deliberately skipped — the caller owns its own gate (dual-class gates on attunement %, not
        // on being max level) — but combat/alive are still enforced because resetting a character
        // mid-fight or while dead desyncs state.
        bool ForceLevelReset(Player* player, bool bumpRank, bool bankEmbers, std::string const& reason)
        {
            if (!player)
                return false;
            if (player->IsInCombat())
            {
                LOG_INFO("module", "mod-loom: ForceLevelReset refused (in combat) for {} [{}].",
                         player->GetName(), reason);
                return false;
            }
            if (!player->IsAlive())
            {
                LOG_INFO("module", "mod-loom: ForceLevelReset refused (dead) for {} [{}].",
                         player->GetName(), reason);
                return false;
            }

            uint32 account = player->GetSession() ? player->GetSession()->GetAccountId() : 0;
            if (!account)
                return false;

            if (bankEmbers && Loom::Economy::GetPending(player->GetGUID().GetCounter()) > 0)
                Loom::Economy::Bank(player, /*payGold=*/false);

            uint8 oldLevel = player->GetLevel();
            ResetToStartLevel(player);

            // Perk stat ledgers are a runtime, reversible snapshot recomputed only at login/equip/
            // rank-up, so a mid-session reset leaves them stale. Remove-before-add + idempotent.
            LoomPerkEffects_Recompute(player);

            if (bumpRank)
            {
                EnsureRow(account);
                CharacterDatabase.Execute(
                    "UPDATE account_loom_prestige SET prestige_rank = prestige_rank + 1 WHERE account = {}", account);
            }

            LOG_INFO("module", "mod-loom: ForceLevelReset {} (acct {}) {} -> {} [bumpRank={} bankEmbers={} reason={}].",
                     player->GetName(), account, uint32(oldLevel), uint32(player->GetLevel()),
                     bumpRank ? 1 : 0, bankEmbers ? 1 : 0, reason);
            return true;
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomPrestigePlayerScript : public PlayerScript
{
public:
    LoomPrestigePlayerScript() : PlayerScript("LoomPrestigePlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (!g_enabled || !player)
            return;
        EnsureRow(player->GetSession()->GetAccountId());
        SendPrestigeData(player);   // push prestige state so the panel is ready
    }
};

class LoomPrestigeCommandScript : public CommandScript
{
public:
    LoomPrestigeCommandScript() : CommandScript("LoomPrestigeCommandScript") {}

    ChatCommandTable GetCommands() const override
    {
        static ChatCommandTable prestigeTable =
        {
            { "",       HandlePrestigeSelf,   SEC_PLAYER,     Console::No  },
            { "set",    HandlePrestigeSet,    SEC_GAMEMASTER, Console::Yes },
            { "status", HandlePrestigeStatus, SEC_PLAYER,     Console::Yes },
        };
        static ChatCommandTable hardcoreTable =
        {
            { "grant",  HandleHardcoreGrant,  SEC_GAMEMASTER, Console::Yes },
            { "revoke", HandleHardcoreRevoke, SEC_GAMEMASTER, Console::Yes },
        };
        static ChatCommandTable giveTable =
        {
            { "embers", HandleGmGiveEmbers, SEC_GAMEMASTER, Console::No },
            { "points", HandleGmGivePoints, SEC_GAMEMASTER, Console::No },
        };
        static ChatCommandTable loomTable =
        {
            { "prestige", prestigeTable },
            { "hardcore", hardcoreTable },
            { "give",     giveTable },
        };
        static ChatCommandTable commandTable =
        {
            { "loom", loomTable },
        };
        return commandTable;
    }
};

class LoomPrestigeWorldScript : public WorldScript
{
public:
    LoomPrestigeWorldScript() : WorldScript("LoomPrestigeWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled   = sConfigMgr->GetOption<bool>("Loom.Prestige.Enable", true) &&
                      sConfigMgr->GetOption<bool>("Loom.Enable", true);
        g_tokenItem = sConfigMgr->GetOption<uint32>("Loom.Prestige.TokenItem", 90004);
        g_minLevel  = sConfigMgr->GetOption<uint32>("Loom.Prestige.MinLevel", 0);
        g_req[2]    = sConfigMgr->GetOption<uint32>("Loom.Hardcore.Tier2Prestige", 2);
        g_req[3]    = sConfigMgr->GetOption<uint32>("Loom.Hardcore.Tier3Prestige", 5);
        g_req[4]    = sConfigMgr->GetOption<uint32>("Loom.Hardcore.Tier4Prestige", 7);
        // HC4 (tier 5) is gated by clearing all dungeons on HC3, not prestige.
        LOG_INFO("module", "mod-loom: prestige {} (HC1={}p HC2={}p HC3={}p; HC4=dungeons-on-HC3).",
                 g_enabled ? "ENABLED" : "DISABLED", g_req[2], g_req[3], g_req[4]);
        if (g_enabled)
        {
            Loom::RegisterHandler(Loom::CS::REQUEST_PRESTIGE_DATA, OnRequestPrestigeData);
            Loom::RegisterHandler(Loom::CS::REQUEST_PRESTIGE_DO,   OnRequestPrestigeDo);
        }
    }
};

void AddSC_loom_prestige()
{
    new LoomPrestigePlayerScript();
    new LoomPrestigeCommandScript();
    new LoomPrestigeWorldScript();
}
