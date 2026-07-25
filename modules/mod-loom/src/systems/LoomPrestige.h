/*
 * mod-loom — LoomPrestige.h
 *
 * Account-wide prestige tracking, ported in spirit from Project Ascension's
 * Prestige Mode (client UI bundled at AscensionUI/Gossips/PrestigeMode.lua).
 * A character may "prestige" at max level: it resets to level 1, the ACCOUNT's
 * prestige rank increments, and a Token of Prestige is granted. The rank gates
 * the Ebonhold hardcore (torment) difficulty tiers — see LoomTorment.cpp.
 */
#ifndef MOD_LOOM_PRESTIGE_H
#define MOD_LOOM_PRESTIGE_H

#include "Define.h"
#include <string>

class Player;

namespace Loom
{
    namespace Prestige
    {
        // Account-wide prestige rank (number of prestiges across all characters).
        uint32 GetRank(uint32 account);

        // ── Prestige-style LEVEL RESET, exported for other systems ────────────────────────────────
        // Resets `player` to its class START level exactly the way the core's `.reset level` does
        // (cs_reset.cpp HandleResetLevelCommand) — including the DEATH KNIGHT branch to
        // CONFIG_START_HEROIC_PLAYER_LEVEL, the _ApplyAllLevelScaleItemMods bracket, the Init*
        // family, pet re-sync and the OnPlayerLevelChanged notification.
        //
        // Added 2026-07-17 for Dual-Class activation, which must reset the character to level 1 but
        // must NOT count as a real prestige:
        //   bumpRank   = false -> do NOT increment the ACCOUNT's prestige_rank (and therefore do not
        //                        hand out rank-gated perks, e.g. the rank>=10 bagged-attune accrual).
        //   bankEmbers = false -> do NOT bank pending Rune Embers for free (that freebie belongs to a
        //                        real prestige only).
        // Skips the max-level eligibility check (the caller owns its own gate); still refuses in
        // combat / while dead. `reason` is logged. Returns false (reason logged) if it refused.
        bool ForceLevelReset(Player* player, bool bumpRank, bool bankEmbers, std::string const& reason);

        // GM override: the highest hardcore tier this account may select
        // regardless of prestige rank (0 = no override).
        uint32 GetGrantedTier(uint32 account);

        // Prestige rank required to unlock a given hardcore torment tier (2..5).
        // Tier 1 (Normal) is always free. Configurable; defaults 2/5/7/10.
        uint32 RequiredForTier(uint32 tier);
    }
}

void AddSC_loom_prestige();

#endif // MOD_LOOM_PRESTIGE_H
