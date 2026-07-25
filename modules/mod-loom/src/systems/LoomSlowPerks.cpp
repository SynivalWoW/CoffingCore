/*
 * mod-loom — LoomSlowPerks.cpp   (the 4 SLOW perks — Bola Shot / Crippling Strikes / Arcane Snare / Creeping Decay)
 *
 * Four Utility perks that, on their respective triggers, apply a pure MOVEMENT-SPEED SLOW to a PvE target.
 * The slow magnitude scales 3% PER RANK (rank 10 = 30%) for 3s, and the rank-10 CAPSTONE doubles the slow's
 * DURATION to 6s. 100% proc chance; the slow REFRESHES on every re-proc. NO damage is dealt — just the slow.
 *
 * Why C++ (not the echo engine / a static Spell.dbc aura): the echo dispatcher cannot scale a SLOW magnitude
 * by rank (its effect types are damage/AoE/heal/cast-trigger, none is a scaling-slow), and a static DBC aura
 * cannot read the per-rank/capstone state. So these ride a passive DUMMY proc carrier (one per perk, band
 * 250420-250423, EquippedItemClass=-1, DBC ProcTypeMask matching the trigger), bound to the loom_perk_slow
 * AuraScript below, EXACTLY like the Hunter extra-shot (LoomHunterPerks.cpp) and Double Strike/Shot
 * (LoomPerkEffects.cpp) carriers. The carrier is learned onto the player by LoomPerks::ApplyPerkSpells the
 * moment the perk holds a rank (the perk's effect_spell_id points at the carrier), and stripped on respec —
 * so the proc self-heals on rank -> 0 (the CheckProc rank gate fails) and the carrier aura is removed.
 *
 * The slow itself is a dedicated custom aura 250424 (SPELL_AURA_MOD_DECREASE_SPEED, MECHANIC_SNARE, DBC
 * default 3s) CAST on the victim; the C++ OVERRIDES the effect amount per-rank and the duration per-capstone
 * (3000ms, or 6000ms at rank 10) — the marker/Hunter pattern of ChangeAmount + SetDuration on the live aura.
 *
 *   Bola Shot         (9640005 -> 250420) ranged proc: ALL auto-shot + ranged shots/abilities.
 *   Crippling Strikes (9640007 -> 250421) melee proc:  ALL melee auto-attacks + melee abilities/spells.
 *   Arcane Snare      (9640002 -> 250422) spell proc:  ALL spell damage (negative magic/none dmg-class).
 *   Creeping Decay    (9640006 -> 250423) periodic/spell proc: while a player DoT is on the victim
 *                                                       (proc on periodic tick, or on damage with a DoT up).
 *
 * PvE-ONLY (user-locked): the slow is applied ONLY to a CREATURE victim and ONLY in open-world PvE — never on
 * an enemy PLAYER, and never while the caster is in a Battleground/Arena, is open-world PvP-flagged, or is in
 * a duel. (Mirrors LoomPetBehavior::OwnerInPvpContext + an explicit player-victim bail.)
 */
#include "Config.h"
#include "Creature.h"
#include "Log.h"
#include "Map.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "SpellAuraDefines.h"
#include "SpellAuraEffects.h"
#include "SpellAuras.h"
#include "SpellInfo.h"
#include "SpellScript.h"
#include "Unit.h"

// Exported by LoomPerks.cpp — the account's live rank for a perk (cached, no DB hit).
uint8 LoomPerks_GetRank(Player const* player, uint32 perkId);

namespace
{
    // ── catalog perk ids (CLASS read from perks_catalog.json: all 4 are class-neutral Utility perks; the
    //    TRIGGER is the conceptual class role — Bola=ranged, Crippling=melee, Arcane=caster, Creeping=DoT). ──
    constexpr uint32 PERK_BOLA     = 9640005;   // Bola Shot        (ranged)
    constexpr uint32 PERK_CRIPPLE  = 9640007;   // Crippling Strikes (melee)
    constexpr uint32 PERK_ARCANE   = 9640002;   // Arcane Snare     (spell damage)
    constexpr uint32 PERK_CREEPING = 9640006;   // Creeping Decay   (DoT present)

    // ── custom proc carriers (authored in mod_loom_perk_slow_world.sql, EquippedItemClass=-1) ──
    constexpr uint32 SPELL_BOLA_CARRIER     = 250420;   // ranged proc flags
    constexpr uint32 SPELL_CRIPPLE_CARRIER  = 250421;   // melee proc flags
    constexpr uint32 SPELL_ARCANE_CARRIER   = 250422;   // spell-damage proc flags
    constexpr uint32 SPELL_CREEPING_CARRIER = 250423;   // periodic + spell-damage proc flags

    // ── the shared slow aura cast on the victim (SPELL_AURA_MOD_DECREASE_SPEED, MECHANIC_SNARE, DBC 3s) ──
    constexpr uint32 SPELL_SLOW = 250424;

    // ── config (Loom.Perks.Slow.*) ────────────────────────────────────────────────
    bool   g_enabled         = true;
    int32  g_slowPctPerRank  = 3;       // movement-speed reduction % PER RANK (rank10 = 30%)
    uint32 g_slowDurationMs  = 3000;    // base slow duration
    uint32 g_capstoneDurMs   = 6000;    // rank-10 capstone: doubled slow duration

    // Map a carrier spell id back to its perk id (the rank gate reads the perk, not the carrier).
    uint32 PerkForCarrier(uint32 spellId)
    {
        switch (spellId)
        {
            case SPELL_BOLA_CARRIER:     return PERK_BOLA;
            case SPELL_CRIPPLE_CARRIER:  return PERK_CRIPPLE;
            case SPELL_ARCANE_CARRIER:   return PERK_ARCANE;
            case SPELL_CREEPING_CARRIER: return PERK_CREEPING;
            default:                     return 0;
        }
    }

    // ── PvE gate (user-locked PvE-only) ───────────────────────────────────────────
    // The slow applies ONLY to a CREATURE victim, and ONLY when the caster is in open-world PvE: not in a
    // Battleground/Arena map, not open-world PvP-flagged, not dueling. (Mirrors LoomPetBehavior::OwnerInPvpContext
    // plus an explicit player-victim bail — never slow an enemy player.)
    bool IsValidPveTarget(Player* caster, Unit* victim)
    {
        if (!caster || !victim)
            return false;
        if (victim->IsPlayer())
            return false;                        // never an enemy player
        if (!victim->ToCreature())
            return false;                        // creature victims only
        if (Map* m = caster->GetMap())
            if (m->IsBattlegroundOrArena())
                return false;                    // no BG/arena
        if (caster->IsPvP())
            return false;                        // open-world PvP flag
        if (caster->duel)
            return false;                        // duel
        return true;
    }

    // Does the victim carry a periodic-DAMAGE aura cast by THIS player? (Creeping Decay's DoT gate.)
    bool VictimHasPlayerDot(Player* caster, Unit* victim)
    {
        ObjectGuid const cg = caster->GetGUID();
        static AuraType const dotTypes[] = {
            SPELL_AURA_PERIODIC_DAMAGE, SPELL_AURA_PERIODIC_DAMAGE_PERCENT, SPELL_AURA_PERIODIC_LEECH };
        for (AuraType t : dotTypes)
            for (AuraEffect const* eff : victim->GetAuraEffectsByType(t))
                if (eff && eff->GetCasterGUID() == cg)
                    return true;
        return false;
    }

    // Apply / refresh the slow on the victim. Magnitude = -3% * rank; duration = 3000ms (or 6000ms at the
    // rank-10 capstone). RemoveAuras first so a re-proc is a clean fresh apply (no compounding) — the
    // ChangeAmount + SetDuration pattern from the marker / Hunter carriers. NO damage is dealt.
    void ApplySlow(Player* caster, Unit* victim, uint8 rank)
    {
        if (!rank)
            return;
        int32 const amount = -(g_slowPctPerRank * int32(rank));            // -3% per rank
        uint32 const durMs = (rank >= 10) ? g_capstoneDurMs : g_slowDurationMs;

        victim->RemoveAurasDueToSpell(SPELL_SLOW);                          // clean refresh
        if (Aura* a = caster->AddAura(SPELL_SLOW, victim))                  // cast BY the caster ON the victim
        {
            if (AuraEffect* e = a->GetEffect(EFFECT_0))
                e->ChangeAmount(amount);                                    // per-rank magnitude
            a->SetMaxDuration(int32(durMs));
            a->SetDuration(int32(durMs));                                   // per-capstone duration
        }
    }

    // ════════════════════════════════════════════════════════════════════════════
    //  loom_perk_slow — the shared proc AuraScript bound to all 4 carriers
    // ════════════════════════════════════════════════════════════════════════════
    class loom_perk_slow : public AuraScript
    {
        PrepareAuraScript(loom_perk_slow);

        bool CheckProc(ProcEventInfo& eventInfo)
        {
            if (!g_enabled)
                return false;
            Unit* owner = GetUnitOwner();
            Player* p = owner ? owner->ToPlayer() : nullptr;
            if (!p)
                return false;
            uint32 const perkId = PerkForCarrier(GetId());
            if (!perkId || !LoomPerks_GetRank(p, perkId))
                return false;
            Unit* victim = eventInfo.GetActionTarget();
            if (!IsValidPveTarget(p, victim))
                return false;
            // Creeping Decay only fires while one of THIS player's DoTs is on the victim.
            if (perkId == PERK_CREEPING && !VictimHasPlayerDot(p, victim))
                return false;
            return true;
        }

        void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& eventInfo)
        {
            PreventDefaultAction();   // NO damage — the carrier never deals/triggers anything itself
            Unit* owner = GetUnitOwner();
            Player* p = owner ? owner->ToPlayer() : nullptr;
            if (!p)
                return;
            Unit* victim = eventInfo.GetActionTarget();
            if (!IsValidPveTarget(p, victim))   // re-check (state may have changed since CheckProc)
                return;
            uint8 const rank = LoomPerks_GetRank(p, PerkForCarrier(GetId()));
            ApplySlow(p, victim, rank);
        }

        void Register() override
        {
            DoCheckProc += AuraCheckProcFn(loom_perk_slow::CheckProc);
            // The carriers' effect 0 is a DUMMY (EffectAura=4) — identical to the Double Strike/Shot + extra-shot carriers.
            OnEffectProc += AuraEffectProcFn(loom_perk_slow::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
        }
    };

    // ── config ────────────────────────────────────────────────────────────────────
    class LoomSlowPerksWorldScript : public WorldScript
    {
    public:
        LoomSlowPerksWorldScript() : WorldScript("LoomSlowPerksWorldScript") {}

        void OnBeforeConfigLoad(bool /*reload*/) override
        {
            g_enabled = sConfigMgr->GetOption<bool>("Loom.Perks.Enable", true) &&
                        sConfigMgr->GetOption<bool>("Loom.Enable", true);
            g_slowPctPerRank = sConfigMgr->GetOption<int32>("Loom.Perks.Slow.PctPerRank", 3);
            g_slowDurationMs = sConfigMgr->GetOption<uint32>("Loom.Perks.Slow.DurationMs", 3000);
            g_capstoneDurMs  = sConfigMgr->GetOption<uint32>("Loom.Perks.Slow.CapstoneDurationMs", 6000);
        }
    };
}

// ── exports ─────────────────────────────────────────────────────────────────────────
void AddSC_loom_slow_perks()
{
    new LoomSlowPerksWorldScript();
    RegisterSpellScript(loom_perk_slow);
}
