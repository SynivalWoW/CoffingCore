/*
 * mod-loom — LoomEconomy.cpp
 *
 * Rune Ember currency (see LoomEconomy.h). Earns on creature kills (scaled by
 * victim level), persisted in `character_loom_embers`. The roguelike-run
 * systems (playerRun / torment / intensity) will later add their own,
 * multiplier-driven gains on top of this baseline via Economy::Grant().
 */
#include "LoomEconomy.h"
#include "LoomComm.h"
#include "Chat.h"
#include "CharacterCache.h"
#include "Config.h"
#include "Creature.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include "ObjectGuid.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "World.h"
#include <algorithm>

using namespace Acore::ChatCommands;

namespace
{
    struct Config
    {
        bool   enable      = true;
        uint64 maxLifetime = 216923860; // matches the Ebonhold Soul Ash cap
        uint32 perKill     = 100;       // base embers per creature kill
        bool   scaleByLvl  = true;      // multiply by victim level
        bool   maxLevelOnly = false;    // only earn at max player level
        bool   requireBank  = true;     // earn -> pending -> bank -> spend
        uint32 bankToll     = 10;       // copper charged per pending ember when banking with gold (0.1% as gold)

        void Load()
        {
            enable       = sConfigMgr->GetOption<bool>("Loom.Enable", true);
            maxLifetime  = sConfigMgr->GetOption<uint64>("Loom.Embers.MaxLifetime", 216923860);
            perKill      = sConfigMgr->GetOption<uint32>("Loom.Embers.PerKill", 100);
            scaleByLvl   = sConfigMgr->GetOption<bool>("Loom.Embers.ScaleByLevel", true);
            maxLevelOnly = sConfigMgr->GetOption<bool>("Loom.Embers.MaxLevelOnly", false);
            requireBank  = sConfigMgr->GetOption<bool>("Loom.Embers.RequireBanking", true);
            bankToll     = sConfigMgr->GetOption<uint32>("Loom.Embers.BankTollCopperPerEmber", 10);
        }
    };
    Config g_cfg;

    // Rune Ember milestones that unlock permanent ECHO slots. Mirrors the client
    // ProjectEbonhold.SoulAshesMilestones (constants.lua) so the progress bar and
    // the server-side slot grant never drift. Each milestone reached = +1 slot.
    const uint64 kPermanentSlotMilestones[] = { 1000000ULL, 2000000ULL, 25000000ULL, 100000000ULL };

    uint32 PermanentSlotsFor(uint64 lifetime)
    {
        uint32 n = 0;
        for (uint64 t : kPermanentSlotMilestones)
            if (lifetime >= t)
                ++n;
        return n;
    }

    // ── account-wide wallet plumbing ──────────────────────────────────────────
    // The Rune Ember wallet is account-wide. guidLow entry points resolve the owning
    // account via the character cache; Player* paths use GetSession()->GetAccountId().
    uint32 AccountOf(uint32 guidLow)
    {
        return sCharacterCache->GetCharacterAccountIdByGuid(
            ObjectGuid::Create<HighGuid::Player>(guidLow));
    }

    void EnsureAccount(uint32 account)
    {
        if (!account)
            return;
        CharacterDatabase.Execute(
            "INSERT IGNORE INTO account_loom_embers (account, lifetime, pending, max_permanent) "
            "VALUES ({}, 0, 0, 0)", account);
    }

    Loom::Economy::Wallet GetByAccount(uint32 account)
    {
        Loom::Economy::Wallet w;
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT lifetime, pending, max_permanent FROM account_loom_embers WHERE account = {}", account))
        {
            Field* f = r->Fetch();
            w.lifetime     = f[0].Get<uint64>();
            w.pending      = f[1].Get<uint64>();
            w.maxPermanent = f[2].Get<uint32>();
        }
        return w;
    }

    // Raise max_permanent to match the milestones the banked lifetime has reached
    // (GREATEST so it never decreases). Call after any banked-lifetime increase.
    void GrantPermanentSlots(uint32 account, uint64 lifetime)
    {
        CharacterDatabase.Execute(
            "UPDATE account_loom_embers SET max_permanent = GREATEST(max_permanent, {}) WHERE account = {}",
            PermanentSlotsFor(lifetime), account);
    }

    // ProjectEbonhold run HUD: field 1 of SEND_PLAYER_RUN_DATA is "Soul Ashes
    // (Rune Embers) earned this run" = pending (earned-but-unbanked). The other
    // fields feed the death-frame rez tooltips; safe as zeros for now.
    void SendRunData(Player* player)
    {
        if (!player || !player->GetSession())
            return;
        uint64 pending = Loom::Economy::GetPending(player->GetGUID().GetCounter());
        Loom::Send(player, Loom::SS::SEND_PLAYER_RUN_DATA,
                   std::to_string(pending) + ";0;0;0;0;0;0;0;0;0;0;0;0;0");
        Loom::Send(player, Loom::SS::SEND_PLAYER_SOUL_POINTS_MULTIPLIER, "0");
    }
}

namespace Loom
{
    namespace Economy
    {
        bool Enabled() { return g_cfg.enable; }
        bool RequireBanking() { return g_cfg.requireBank; }
        uint64 Cap() { return g_cfg.maxLifetime; }

        // guidLow signatures kept to minimise call-site churn; they resolve to the
        // owning account internally (the wallet is account-wide).
        void Ensure(uint32 guidLow) { EnsureAccount(AccountOf(guidLow)); }

        Wallet Get(uint32 guidLow) { return GetByAccount(AccountOf(guidLow)); }

        uint64 GetPending(uint32 guidLow) { return Get(guidLow).pending; }

        uint64 Spendable(uint32 guidLow, uint64 committed)
        {
            uint64 life = Get(guidLow).lifetime;
            return life > committed ? life - committed : 0;
        }

        // Set by LoomSkillTree; fired when spendable embers change so the panel refreshes.
        static std::function<void(Player*)> g_walletChanged;
        void SetWalletChangedHook(std::function<void(Player*)> fn) { g_walletChanged = std::move(fn); }

        // Set by mod-torment; scales ember earnings by the active Torment tier.
        static std::function<float(Player*)> g_grantMult;
        void SetGrantMultiplierHook(std::function<float(Player*)> fn) { g_grantMult = std::move(fn); }

        void Grant(Player* player, uint64 amount)
        {
            if (!player || amount == 0 || !g_cfg.enable)
                return;

            // Apply any per-player earning multiplier (e.g. Torment tier) before
            // the cap/banking logic so it affects both the banked and legacy paths.
            if (g_grantMult)
            {
                float m = g_grantMult(player);
                if (m > 1.0f)
                    amount = uint64(amount * m);
            }

            uint32 acct = player->GetSession()->GetAccountId();
            EnsureAccount(acct);
            Wallet w = GetByAccount(acct);

            // Banking model: earnings accumulate in `pending` until banked.
            if (g_cfg.requireBank)
            {
                // Cap the combined (banked + pending) total at the lifetime cap.
                uint64 total = w.lifetime + w.pending;
                if (total >= g_cfg.maxLifetime)
                    return;
                uint64 room = g_cfg.maxLifetime - total;
                uint64 gained = std::min(amount, room);
                if (gained == 0)
                    return;

                CharacterDatabase.Execute(   // atomic add (multiple alts can earn at once)
                    "UPDATE account_loom_embers SET pending = pending + {} WHERE account = {}",
                    gained, acct);

                ChatHandler(player->GetSession()).PSendSysMessage(
                    "|cffffb24a[Loom]|r You gathered |cffffd700{}|r Rune Ember(s) "
                    "|cff888888(pending - bank to spend: /embers bank)|r.",
                    gained);
                SendRunData(player);   // run HUD: embers-this-run ticks up live
                return;
            }

            // Legacy: earnings go straight to the spendable banked pool.
            if (w.lifetime >= g_cfg.maxLifetime)
                return;
            uint64 next = std::min(w.lifetime + amount, g_cfg.maxLifetime);
            uint64 gained = next - w.lifetime;
            if (gained == 0)
                return;

            CharacterDatabase.Execute(   // atomic, capped (account-shared)
                "UPDATE account_loom_embers SET lifetime = LEAST(lifetime + {}, {}) WHERE account = {}",
                gained, g_cfg.maxLifetime, acct);
            GrantPermanentSlots(acct, next);               // milestones → permanent echo slots

            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cffffb24a[Loom]|r You gathered |cffffd700{}|r Rune Ember(s).",
                gained);

            if (g_walletChanged) g_walletChanged(player);  // legacy gain → refresh panel
            SendRunData(player);
        }

        uint64 Bank(Player* player, bool payGold)
        {
            if (!player || !g_cfg.enable)
                return 0;

            uint32 acct = player->GetSession()->GetAccountId();
            EnsureAccount(acct);
            Wallet w = GetByAccount(acct);
            if (w.pending == 0)
            {
                ChatHandler(player->GetSession()).PSendSysMessage(
                    "|cffffb24a[Rune Embers]|r You have no pending embers to bank.");
                return 0;
            }

            // Clamp the amount actually banked to the lifetime cap.
            uint64 room   = w.lifetime < g_cfg.maxLifetime ? g_cfg.maxLifetime - w.lifetime : 0;
            uint64 toBank = std::min(w.pending, room);
            if (toBank == 0)
            {
                ChatHandler(player->GetSession()).PSendSysMessage(
                    "|cffff4444[Rune Embers]|r Your banked embers are already at the cap.");
                return 0;
            }

            // Gold toll = pending * BankTollCopperPerEmber (0.1% of the embers, as gold).
            if (payGold && g_cfg.bankToll > 0)
            {
                uint64 cost = toBank * uint64(g_cfg.bankToll);
                if (cost > uint64(player->GetMoney()))
                {
                    ChatHandler(player->GetSession()).PSendSysMessage(
                        "|cffff4444[Rune Embers]|r Banking {} embers costs |cffffd700{}g {}s {}c|r - you "
                        "cannot afford it.", toBank,
                        uint32(cost / 10000), uint32((cost % 10000) / 100), uint32(cost % 100));
                    return 0;
                }
                player->ModifyMoney(-int32(cost));
                ChatHandler(player->GetSession()).PSendSysMessage(
                    "|cffffb24a[Rune Embers]|r Paid |cffffd700{}g {}s {}c|r to bank.",
                    uint32(cost / 10000), uint32((cost % 10000) / 100), uint32(cost % 100));
            }

            // Self-clamping, RELATIVE move so concurrent banks on the same (shared)
            // account row can never underflow `pending` (BIGINT UNSIGNED): both
            // LEAST(pending, room) evaluate against the row's CURRENT pending, so the
            // subtraction is always >= 0, and the outer LEAST caps lifetime. `room`
            // is the cap-headroom computed from the snapshot above (reused here).
            CharacterDatabase.Execute(
                "UPDATE account_loom_embers "
                "SET lifetime = LEAST(lifetime + LEAST(pending, {}), {}), "
                "    pending  = pending - LEAST(pending, {}) "
                "WHERE account = {}",
                room, g_cfg.maxLifetime, room, acct);
            GrantPermanentSlots(acct, w.lifetime + toBank);  // milestones → permanent echo slots

            ChatHandler(player->GetSession()).PSendSysMessage(
                "|cff33ff99[Rune Embers]|r Banked |cffffd700{}|r ember(s) - now spendable in the Skill Tree.",
                toBank);

            if (g_walletChanged) g_walletChanged(player);  // banked → refresh panel spendable
            SendRunData(player);
            return toBank;
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class LoomEconomyPlayerScript : public PlayerScript
{
public:
    LoomEconomyPlayerScript() : PlayerScript("LoomEconomyPlayerScript") {}

    void OnPlayerLogin(Player* player) override
    {
        if (!g_cfg.enable || !player)
            return;
        Loom::Economy::Ensure(player->GetGUID().GetCounter());
        SendRunData(player);   // seed the run HUD on zone-in
    }

    void OnPlayerCreatureKill(Player* killer, Creature* killed) override
    {
        if (!g_cfg.enable || !killer || !killed)
            return;
        if (g_cfg.maxLevelOnly &&
            killer->GetLevel() < sWorld->getIntConfig(CONFIG_MAX_PLAYER_LEVEL))
            return;

        uint64 amount = g_cfg.perKill;
        if (g_cfg.scaleByLvl)
            amount *= std::max<uint32>(1, killed->GetLevel());
        Loom::Economy::Grant(killer, amount);
    }
};

// ─────────────────────────────────────────────────────────────────────────────
class LoomEconomyWorldScript : public WorldScript
{
public:
    LoomEconomyWorldScript() : WorldScript("LoomEconomyWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_cfg.Load();
        LOG_INFO("module", "mod-loom: Rune Ember economy {} ({} model, cap {}).",
                 g_cfg.enable ? "ENABLED" : "DISABLED",
                 g_cfg.requireBank ? "earn->bank->spend" : "earn->spend", g_cfg.maxLifetime);
        // ProjectEbonhold run HUD: answer the run-data + soul-point-pct requests
        // (no other module owns these). Difficulty comes from mod-torment (op 300/500).
        Loom::RegisterHandler(Loom::CS::REQUEST_PLAYER_RUN_DATA,
            [](Player* p, std::string const&) { if (p) SendRunData(p); });
        Loom::RegisterHandler(Loom::CS::REQUEST_PLAYER_SOUL_POINTS_ADDITIONAL_PCT,
            [](Player* p, std::string const&) { if (p) Loom::Send(p, Loom::SS::SEND_PLAYER_SOUL_POINTS_MULTIPLIER, "0"); });
    }
};

// ── player command: .embers  (status / bank pending with gold) ───────────────
namespace
{
    void EmbersPrintStatus(Player* p, ChatHandler* handler)
    {
        Loom::Economy::Wallet w = Loom::Economy::Get(p->GetGUID().GetCounter());
        handler->PSendSysMessage("|cffffb24a[Rune Embers]|r Banked: |cffffd700{}|r  |  Pending: |cffffd700{}|r",
                                 w.lifetime, w.pending);
        if (w.pending > 0 && g_cfg.requireBank)
        {
            // Mirror Bank()'s clamp so the quoted toll always equals what is charged.
            uint64 room   = w.lifetime < g_cfg.maxLifetime ? g_cfg.maxLifetime - w.lifetime : 0;
            uint64 toBank = std::min<uint64>(w.pending, room);
            uint64 cost   = toBank * uint64(g_cfg.bankToll);
            handler->PSendSysMessage(
                "|cffffb24a[Rune Embers]|r |cff33ff99/embers bank|r - bank |cffffd700{}|r pending for "
                "|cffffd700{}g {}s {}c|r (0.1%). Free on prestige.",
                toBank, uint32(cost / 10000), uint32((cost % 10000) / 100), uint32(cost % 100));
        }
    }

    bool HandleEmbersStatus(ChatHandler* handler, char const* /*args*/)
    {
        Player* p = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!p)
            return false;
        EmbersPrintStatus(p, handler);
        return true;
    }

    bool HandleEmbersBank(ChatHandler* handler, char const* /*args*/)
    {
        Player* p = handler->GetSession() ? handler->GetSession()->GetPlayer() : nullptr;
        if (!p)
            return false;
        if (!Loom::Economy::RequireBanking())
        {
            handler->PSendSysMessage("|cffffb24a[Rune Embers]|r Banking is disabled on this realm - embers are spendable as soon as they drop.");
            return true;
        }
        Loom::Economy::Bank(p, /*payGold=*/true);
        EmbersPrintStatus(p, handler);
        return true;
    }
}

class LoomEconomyCommandScript : public CommandScript
{
public:
    LoomEconomyCommandScript() : CommandScript("LoomEconomyCommandScript") {}

    ChatCommandTable GetCommands() const override
    {
        static ChatCommandTable embersTable =
        {
            { "",       HandleEmbersStatus, SEC_PLAYER, Console::No },
            { "status", HandleEmbersStatus, SEC_PLAYER, Console::No },
            { "bank",   HandleEmbersBank,   SEC_PLAYER, Console::No },
        };
        static ChatCommandTable commandTable =
        {
            { "embers", embersTable },
        };
        return commandTable;
    }
};

void AddSC_loom_economy()
{
    new LoomEconomyPlayerScript();
    new LoomEconomyWorldScript();
    new LoomEconomyCommandScript();
}
