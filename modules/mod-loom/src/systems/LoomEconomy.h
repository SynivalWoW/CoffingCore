/*
 * mod-loom — LoomEconomy.h
 *
 * Rune Embers: the shared CoffingQuest currency for the Paragon skill tree
 * (the Ebonhold "Soul Ashes", reskinned and scaled). Modelled as a single
 * monotonic "lifetime" pool per character:
 *
 *     spendable = lifetime - committed
 *
 * where `committed` is owned by the skill tree (the sum of allocated node
 * costs). This unit owns `lifetime` (gain + cap + persistence) and exposes a
 * small API so the skill tree never has to touch the wallet table directly.
 */
#ifndef MOD_LOOM_ECONOMY_H
#define MOD_LOOM_ECONOMY_H

#include "Define.h"
#include <functional>

class Player;

namespace Loom
{
    namespace Economy
    {
        struct Wallet
        {
            uint64 lifetime = 0;       // banked Rune Embers (what the Skill Tree spends)
            uint64 pending  = 0;       // earned-but-not-yet-banked Rune Embers
            uint32 maxPermanent = 0;   // permanent-echo slots unlocked
        };

        // Whether the economy/currency is enabled (Loom.Enable master).
        bool Enabled();

        // Whether earnings must be banked before they can be spent
        // (Loom.Embers.RequireBanking). When false, embers go straight to the
        // banked `lifetime` pool (legacy behaviour) and Bank() is a no-op.
        bool RequireBanking();

        // Hard cap on lifetime (banked) Rune Embers (Loom.Embers.MaxLifetime).
        uint64 Cap();

        // Read a character's wallet (creates a default row if missing).
        Wallet Get(uint32 guidLow);

        // Ensure a wallet row exists (called on login).
        void Ensure(uint32 guidLow);

        // Add Rune Embers. With banking on, they land in `pending`; otherwise
        // straight into the banked `lifetime` pool (clamped to the cap).
        // Notifies the player. Safe to call with amount 0.
        void Grant(Player* player, uint64 amount);

        // Bank pending Rune Embers into the spendable `lifetime` pool.
        //  • payGold = false : free (used by prestige).
        //  • payGold = true  : charges a gold toll = pending * BankTollCopperPerEmber
        //                      (default 10 copper/ember = 0.1% of the embers, as gold).
        // Returns the amount banked (0 if nothing pending or the toll was unaffordable).
        uint64 Bank(Player* player, bool payGold);

        // Pending (unbanked) Rune Embers for a character.
        uint64 GetPending(uint32 guidLow);

        // Spendable = lifetime - committed (never underflows). Only BANKED
        // embers are spendable.
        uint64 Spendable(uint32 guidLow, uint64 committed);

        // Register a callback fired whenever a character's SPENDABLE balance
        // changes (a legacy gain or a bank). LoomSkillTree sets this to re-push
        // its panel state so "Rune Embers" + the progress bar stay live.
        void SetWalletChangedHook(std::function<void(Player*)> fn);

        // Register a callback returning a per-player multiplier applied to every
        // Grant() amount (e.g. mod-torment returns the active Torment tier's
        // Rune-Ember multiplier). Unset = 1.0x. Mirrors the wallet-changed hook.
        void SetGrantMultiplierHook(std::function<float(Player*)> fn);
    }
}

void AddSC_loom_economy();

#endif // MOD_LOOM_ECONOMY_H
