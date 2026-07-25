/*
 * mod-loom-loot — Jack of All Trades (JoAT)
 *
 * A 10-rank fortune system, now obtained + ranked as the "Jack of All Trades" UTILITY PERK
 * (perk_id 9640028, account-wide) rather than a standalone .joat rank. RankOf() reads the player's
 * perk rank from mod-loom's Perks system (LoomPerks_GetRank); the three rank-driven effects are
 * unchanged:
 *
 *   Rank :   1    2    3    4    5    6    7    8    9    10
 *   Mat% : +20  +40  +60  +80 +100 +120 +140 +160 +180  +250   (rank 10 capstone)
 *   Afx% :  +5  +10  +15  +20  +25  +30  +35  +40  +45   +60
 *   Gold : 100  200  300  400  500  600  700  800  900  1500   (/10 min)
 *
 * Material drop multiplier = 1 + Mat%/100 (rank 10 => x3.5 materials); the affix value is the chance
 * of ONE bonus affix beyond the item's tier count (rank 10 => 60%); gold is a flat grant per 10 min.
 *
 * No standalone rank table and no client Spell.dbc dependency — the perk's effect_spell_id is 0
 * (custom code), so the Perks system only records the rank and this module delivers the effects.
 */
#ifndef MOD_LOOM_LOOT_JOAT_H
#define MOD_LOOM_LOOT_JOAT_H

#include "Player.h"
#include <algorithm>
#include <array>

// Provided by mod-loom (LoomPerks.cpp); resolved at link time (static modules -> one modules.lib).
uint8 LoomPerks_GetRank(Player const* player, uint32 perkId);

namespace JoAT
{
    static constexpr uint8  MAX_RANK = 10;
    static constexpr uint32 PERK_ID  = 9640028;   // "Jack of All Trades" Utility perk

    struct RankRow
    {
        uint16 matPct;        // material drop % increase
        uint16 affixPct;      // bonus-affix chance, in %
        uint32 goldPer10Min;  // flat gold grant per 10 minutes
    };

    // index 0 = rank 1 ... index 9 = rank 10 (capstone)
    static constexpr std::array<RankRow, MAX_RANK> TABLE = {{
        {  20,  5,  100 },
        {  40, 10,  200 },
        {  60, 15,  300 },
        {  80, 20,  400 },
        { 100, 25,  500 },
        { 120, 30,  600 },
        { 140, 35,  700 },
        { 160, 40,  800 },
        { 180, 45,  900 },
        { 250, 60, 1500 },   // rank 10 capstone
    }};

    // Rank now comes from the account-wide Perks system, not a per-character table.
    inline uint8 RankOf(Player const* p)
    {
        return std::min<uint8>(uint8(LoomPerks_GetRank(p, PERK_ID)), MAX_RANK);
    }

    // Material drop-quantity multiplier (1.0 .. 3.5).
    inline float MaterialMult(Player const* p)
    {
        uint8 r = RankOf(p);
        return r ? 1.0f + float(TABLE[r - 1].matPct) / 100.0f : 1.0f;
    }

    // Chance (0.0 .. 0.6) of ONE bonus affix beyond the tier's normal count.
    inline float AffixBonusChance(Player const* p)
    {
        uint8 r = RankOf(p);
        return r ? float(TABLE[r - 1].affixPct) / 100.0f : 0.0f;
    }

    // Gold (in gold, not copper) granted per 10-minute tick.
    inline uint32 GoldPer10Min(Player const* p)
    {
        uint8 r = RankOf(p);
        return r ? TABLE[r - 1].goldPer10Min : 0u;
    }
}

#endif // MOD_LOOM_LOOT_JOAT_H
