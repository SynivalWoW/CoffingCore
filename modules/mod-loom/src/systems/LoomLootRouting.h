#ifndef MOD_LOOM_LOOT_ROUTING_H
#define MOD_LOOM_LOOT_ROUTING_H

// ─────────────────────────────────────────────────────────────────────────────
// mod-loom — shared corpse auto-loot routing.
//
// ONE routing helper for "transfer a creature corpse's loot to a player owner".
// Lifted verbatim out of LoomPetBehavior::TransferLoot so BOTH the pet/guardian
// auto-loot path AND the new player-own-kill auto-loot path use the exact same
// routing (gold -> ModifyMoney, ITEM_CLASS_TRADE_GOODS -> Resource Bank vault,
// other items -> bags, bags-full -> Postmaster mail) with identical FFA/quest
// skipping and corpse-clear ordering.
//
// De-dup is OWNED here (LoomLoot_AlreadyRouted / LoomLoot_MarkRouted / the
// LoomLoot_ForgetCorpse purge) so the pet path and the player path can share a
// single per-corpse "already auto-transferred" set — a corpse is routed at most
// once regardless of which hook sees it first.
// ─────────────────────────────────────────────────────────────────────────────

class Player;
class Creature;
class ObjectGuid;

// Transfer one resolved kill's loot from a creature corpse to the owner, then clear the corpse.
// SAFE-ORDERING: this only reads/mutates the corpse's own Loot and is called from KILL hooks
// (post-combat), never from inside the active loot-dispatch hot path — so it does not free an
// Item* a sibling loot hook still holds for the same dispatch.
void LoomLoot_TransferCorpse(Player* owner, Creature* corpse);

// Shared per-corpse de-dup (so a corpse is auto-routed exactly once across all kill hooks).
// Returns true if the corpse was already routed (and should be skipped).
bool LoomLoot_AlreadyRouted(ObjectGuid const& corpseGuid);
// Mark a corpse as routed. Call before LoomLoot_TransferCorpse to claim it.
void LoomLoot_MarkRouted(ObjectGuid const& corpseGuid);
// Drop a corpse from the de-dup set (call from OnCreatureRemoveWorld to bound memory).
void LoomLoot_ForgetCorpse(ObjectGuid const& corpseGuid);

#endif
