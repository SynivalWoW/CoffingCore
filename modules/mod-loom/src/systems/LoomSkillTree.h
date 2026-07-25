/*
 * mod-loom — LoomSkillTree.h
 *
 * The Paragon skill tree (see LoomSkillTree.cpp). Exposes the loadout-select
 * entry point so other units (LoomMisc's CS 23 spec dropdown) can switch the
 * active loadout AND have its build spells applied, instead of poking the
 * character_loom_skilltree_loadouts table directly.
 */
#ifndef MOD_LOOM_SKILLTREE_H
#define MOD_LOOM_SKILLTREE_H

#include "Define.h"

class Player;

namespace Loom
{
    namespace SkillTree
    {
        // Make `loadoutId` the character's active loadout, learn/unlearn the
        // build's spells (shared tree-0 + the loadout's class ranks) and push
        // SEND_LOADOUTS. Returns false (no-op) if the skill tree is disabled
        // or the loadout does not exist for this character.
        bool SelectLoadout(Player* player, uint32 loadoutId);
    }
}

#endif // MOD_LOOM_SKILLTREE_H
