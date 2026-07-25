#ifndef MOD_LOOM_ATTUNEMENT_H
#define MOD_LOOM_ATTUNEMENT_H

// Item Attunement — equip(full)/carry(50%)-to-attune; the reward dividend is config-gated (off by
// default until balance-tuned). LoomPanel client; wire CS 70-71 / SS 116-117.
//
// SCOPE: PER-CHARACTER since 2026-07-17 (`character_loom_attunement`, was account-wide). See the
// re-key note in LoomAttunement.cpp. Prestige rank remains ACCOUNT-scoped — do not conflate.

#include "Define.h"
#include <string>          // Loom::Attunement::ResetAll(Player*, std::string const&)

class Player;
struct ItemTemplate;

namespace Loom
{
    namespace Attunement
    {
        // ── THE GATE ──────────────────────────────────────────────────────────────────────────────
        // "% of all attunable items attuned", added 2026-07-17 for the Dual-Class unlock (50%).
        //
        // WHY A SEPARATE PREDICATE: the accrual predicate (IsAttunable, internal) matches ~39,340
        // items server-wide — 50% of that is ~19,670 attunes, which is a wall, not a gate. The GATE
        // therefore counts only what a class can actually equip, at/above a quality+ilvl floor
        // (Loom.Attunement.Gate.*). Accrual behaviour is deliberately UNCHANGED.
        //
        // The denominator is per-class and is derived from item_template, so it MOVES when items are
        // imported; it is cached at startup and drift-checked against loom_attunable_catalog_meta.

        // Is this template eligible for the GATE's denominator (ignoring class)?
        bool IsGateAttunable(ItemTemplate const* t);

        // Gate-eligible item count across all classes (denominator, unscoped).
        uint32 GetAttunableTotal();

        // Gate-eligible item count usable by this player's CLASS (the real denominator).
        uint32 GetAttunableTotalFor(Player* p);

        // Fully-attuned (progress >= 100) entries that are gate-eligible AND class-usable.
        // NOTE: this is NOT a row count — carrying an attunable item creates a row at progress 0.
        uint32 GetAttunedCount(Player* p);

        // 0..100. GetAttunedCount / GetAttunableTotalFor.
        float GetGatePct(Player* p);

        // Is `entry` FULLY attuned (progress >= 100) for THIS character? Cheap map lookup. Used by the
        // loot filter's CAT_ATTUNABLE so already-attuned items drop out of the "keep to grind" category.
        bool IsEntryAttuned(Player* p, uint32 entry);

        // Re-apply this character's attunement dividend in-session. Previously the recompute lived in
        // an anonymous namespace and could not be driven from other systems (LoomPrestige documented
        // exactly this gap), so a mid-session level reset / wipe left the dividend stale until relog.
        void Recompute(Player* p);

        // ── DESTRUCTIVE ───────────────────────────────────────────────────────────────────────────
        // Wipe THIS CHARACTER's attunement progress: deletes its character_loom_attunement rows,
        // clears the in-memory state, drops the live dividend and pushes the panel.
        //
        // Added 2026-07-17 for Dual-Class activation, which is deliberately destructive. This is the
        // ONLY sanctioned attunement wipe. A prestige still wipes nothing (see LoomPrestige.cpp).
        //
        // NOTE it cannot be expressed as "set progress = 0": Flush() persists with GREATEST(), i.e.
        // progress is structurally monotonic and can never be lowered — a wipe must go through DELETE
        // plus a cleaned in-memory map.
        //
        // The CALLER must snapshot first if it wants an undo path; this does not. Returns rows wiped.
        uint32 ResetAll(Player* p, std::string const& reason);
    }
}

void AddSC_loom_attunement();

#endif
