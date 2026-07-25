/*
 * mod-dualclass — DualClassInfoApi.cpp
 *
 * Tiny cross-module read API so OTHER modules (e.g. mod-loom-loot's dual-class
 * affix effects — "Of the Twinsoul") can query a character's dual-class without
 * linking the full DualClassMgr header. Mirrors the LoomLoot_AutoSellBags /
 * LoomLoot_ApplyForgedTierScaled forward-decl + link pattern already used across
 * the Loom module suite (all modules ship in one worldserver, so the symbol
 * resolves at final link).
 *
 * Returns true and fills primary/secondary ONLY for an ENABLED dual-class
 * assignment (reads the in-memory assignment loaded on login); false otherwise.
 */

#include "DualClassMgr.h"
#include "Random.h"

bool DualClassInfo_Get(uint32 guidLow, uint8& primaryOut, uint8& secondaryOut)
{
    DualClassAssignment const* a = sDualClassMgr->GetAssignment(guidLow);
    if (!a || !a->enabled)
        return false;
    primaryOut   = a->primaryClass;
    secondaryOut = a->secondaryClass;
    return true;
}

// Crossfire affix payload: a RANDOM unlocked cloned-signature spell for this character at
// `level` (the abilities mod-dualclass granted from the off-class), or 0 if none / not
// dual-classed. mod-loom-loot's Crossfire AuraScript free-casts the returned spell.
uint32 DualClassInfo_GetRandomSignature(uint32 guidLow, uint8 level)
{
    DualClassAssignment const* a = sDualClassMgr->GetAssignment(guidLow);
    if (!a || !a->enabled)
        return 0;
    std::vector<DualClassSpellGrant> grants = sDualClassMgr->GetUnlockedGrants(a->secondaryClass, level);
    if (grants.empty())
        return 0;
    return grants[urand(0, uint32(grants.size()) - 1)].clonedSpellId;
}

// True if spellId is one of this character's cloned dual-class signatures. Used by the
// Sigil (cost/cooldown reduction force-affect) and Mercurial (refund proc) affixes. Reads
// the FULL grant set (not level-gated) so the check is stable regardless of level.
bool DualClassInfo_IsSignature(uint32 guidLow, uint32 spellId)
{
    if (!spellId)
        return false;
    DualClassAssignment const* a = sDualClassMgr->GetAssignment(guidLow);
    if (!a || !a->enabled)
        return false;
    for (DualClassSpellGrant const& gr : sDualClassMgr->GetUnlockedGrants(a->secondaryClass, 255))
        if (gr.clonedSpellId == spellId)
            return true;
    return false;
}
