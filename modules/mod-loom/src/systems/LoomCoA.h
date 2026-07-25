/*
 * mod-loom — LoomCoA.h
 *
 * Conquest of Azeroth: a classless "World-Soul" talent grid. Players spend
 * CoA Points (a grind currency modelled on Rune Embers — see LoomEconomy) to
 * learn nodes across six Aspect spokes + a shared hub. The node catalog lives
 * in the world DB (`mod_loom_coa_nodes`); per-character ranks in the chars DB
 * (`character_loom_coa`); the CoA Point wallet in `character_loom_coa_wallet`.
 *
 * This unit owns the currency, unlock/spend validation, spell granting, and the
 * UI opcode pair (CS/SS 2500-2502). Per-node *mechanics* for the script-driven
 * nodes (signatures / actives / capstones) are implemented separately via
 * spell_script_names; the simple stat passives apply automatically as DBC auras.
 */
#ifndef MOD_LOOM_COA_H
#define MOD_LOOM_COA_H

#include "Define.h"

class Player;

namespace Loom
{
    namespace CoA
    {
        // Master enable (Loom.CoA.Enable && Loom.Enable).
        bool Enabled();

        // Ensure a wallet row exists (called on login).
        void Ensure(uint32 guidLow);

        // Earn CoA Points (the grind). Notifies the player. Safe with amount 0.
        void Grant(Player* player, uint64 amount);

        // Total CoA Points ever earned.
        uint64 Lifetime(uint32 guidLow);

        // Points committed to learned nodes (sum of rank * cost).
        uint64 Spent(uint32 guidLow);

        // Spendable = lifetime - spent (never underflows).
        uint64 Spendable(uint32 guidLow);

        // Aspect-effect multiplier (Attunement ranks + Worldsoul Surge), 1.0 =
        // base. Spell scripts for the script-driven nodes scale by this.
        float AspectMult(Player* player);
    }
}

void AddSC_loom_coa();

#endif // MOD_LOOM_COA_H
