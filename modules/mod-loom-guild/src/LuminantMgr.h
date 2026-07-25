/*
 * mod-guild-levels — Path to Luminant: infinite post-25 guild progression.
 *
 * Once a guild reaches MAX_GUILD_LEVEL (25), further guild XP accrues into
 * "Luminant" levels with no cap. Each Luminant level mails a reward cache
 * (gold / currency / Bazaar cosmetic) to every guild member, sent FROM the
 * guild leader via the in-game mail system.
 *
 * Hook: call Luminant::ProcessGuildXp(guildId) at the end of
 * GuildLevelMgr::AddGuildXP() (after XP is persisted). Requires the L25 XP
 * clamp in AddGuildXP / MaxStorableXp() to be lifted so overflow accumulates.
 */

#ifndef MOD_GUILD_LEVELS_LUMINANT_H_
#define MOD_GUILD_LEVELS_LUMINANT_H_

#include "Define.h"
#include <cstdint>

namespace Luminant
{
    [[nodiscard]] bool   Enabled();
    [[nodiscard]] uint32 XpPerLevel();

    // Luminant level reached for a given TOTAL guild xp (0 while below L25 cap).
    [[nodiscard]] uint32 OverflowLevel(uint64 totalXp);
    // XP into the current Luminant level, and the span needed for the next one.
    [[nodiscard]] uint64 XpIntoLuminant(uint64 totalXp);
    [[nodiscard]] uint64 XpForNextLuminant();

    // Evaluate a guild's overflow, mail caches for any newly-crossed Luminant
    // levels, and persist the new luminant_level. Safe to call every XP gain.
    void ProcessGuildXp(uint32 guildId);

    // (Re)load luminant_reward_catalog into the in-process cache.
    void ReloadCatalog();
}

#endif // MOD_GUILD_LEVELS_LUMINANT_H_
