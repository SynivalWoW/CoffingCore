/*
 * CoffingQuest — mod-ascendance
 * Core mechanic scripts for the Ascendance 4th talent tree (Shaman).
 *
 * Scripts in this file:
 *   1. spell_as_form          — Ascendant Form (capstone shapeshift: visual + cleanup)
 *   2. spell_as_core          — Elemental Overload (core passive proc → build stacks)
 *   3. spell_as_overload_stack— Overload stack helper (Resonance empower bonus marker)
 *   4. spell_as_ability1      — Lava Surge   (Fire nuke + Conduit ignite + empower)
 *   5. spell_as_ability2      — Tidal Wave   (Frost cone + heal + Glacial slow + empower)
 *   6. spell_as_ability3      — Storm Barrage (Nature chain arcs + Static Charge + empower)
 *   7. spell_as_ability4      — Searing Totemic Bolt (Fire bolt volley + empower)
 *   8. Ascendance_PlayerScript— logout / death cleanup of AscendanceMgr state
 */

#include "Ascendance.h"

// ============================================================
//  1. Ascendant Form (227001) — capstone shapeshift.
//     Apply a fiery visual on shift; tear down Overload stacks
//     and AscendanceMgr state when the form ends.
// ============================================================
class spell_as_form : public AuraScript
{
    PrepareAuraScript(spell_as_form);

    void OnApply(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* target = GetTarget();
        if (!target)
            return;
        if (Player* p = target->ToPlayer())
            sAscendanceMgr->SetAscendant(p->GetGUID(), true);
    }

    void OnRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* target = GetTarget();
        if (!target)
            return;
        target->RemoveAurasDueToSpell(AS_SPELL_STACK);
        if (Player* p = target->ToPlayer())
            sAscendanceMgr->SetAscendant(p->GetGUID(), false);
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_as_form::OnApply, EFFECT_0,
            SPELL_AURA_MOD_SHAPESHIFT, AURA_EFFECT_HANDLE_REAL);
        AfterEffectRemove += AuraEffectRemoveFn(
            spell_as_form::OnRemove, EFFECT_0,
            SPELL_AURA_MOD_SHAPESHIFT, AURA_EFFECT_HANDLE_REAL);
    }
};

// ============================================================
//  2. Elemental Overload (227003 / rank 227143) — core passive.
//     On a damaging Fire/Frost/Nature spell, build an Overload
//     stack.  Flowing Spirit heals on the spend (handled where
//     the stack is consumed, via the empower path of each active).
//     ProcFlags (DBC): PROC_FLAG_DONE_SPELL_MAGIC_DMG_CLASS_*.
// ============================================================
class spell_as_core : public AuraScript
{
    PrepareAuraScript(spell_as_core);

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        // Build only from the tree's own magic damage (avoid runaway loops
        // off the Overload splash itself).
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!d || d->GetDamage() == 0)
            return false;
        if ((d->GetSchoolMask() & SPELL_SCHOOL_MASK_MAGIC) == 0)
            return false;
        // Never build from the splash / nova helpers (prevents feedback).
        if (SpellInfo const* s = eventInfo.GetSpellInfo())
        {
            switch (s->Id)
            {
                case AS_SPELL_AOE:
                case AS_SPELL_OVERLOAD_NOVA:
                case AS_SPELL_ASCEND_NOVA:
                case AS_SPELL_LAVA_BURN:
                case AS_SPELL_STORM_ARC:
                    return false;
                default:
                    break;
            }
        }
        return true;
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();
        if (Unit* c = GetTarget())
            Ascendance::AddStack(c);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_as_core::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_as_core::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  3. Overload stack (227004) — helper aura.  Caps itself at 5
//     and, while at 5, exposes the "empowered" window.  Resonance
//     R5 stores its per-rank bonus here for the active scripts to
//     read via the effect amount on the talent aura (no logic of
//     its own beyond clamping the stack).
// ============================================================
class spell_as_overload_stack : public AuraScript
{
    PrepareAuraScript(spell_as_overload_stack);

    void OnApply(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        if (Aura* a = GetAura())
            if (a->GetStackAmount() > 5)
                a->SetStackAmount(5);
    }

    void Register() override
    {
        AfterEffectApply += AuraEffectApplyFn(
            spell_as_overload_stack::OnApply, EFFECT_0,
            SPELL_AURA_DUMMY, AURA_EFFECT_HANDLE_REAL);
    }
};

// ------------------------------------------------------------
//  Shared empower routine for the active abilities.  Doubles the
//  hit, adds Resonance %, fires the splash nova, and triggers the
//  Flowing Spirit heal if the player spent banked stacks (not the
//  free Ascendant-capstone empower).
// ------------------------------------------------------------
namespace
{
    void DoEmpower(SpellScript* script, Unit* caster, Unit* target)
    {
        if (!caster || !target)
            return;

        // Snapshot whether a real stack-spend happens (for Flowing Spirit).
        bool spentBank = false;
        if (Aura* st = caster->GetAura(AS_SPELL_STACK))
            spentBank = st->GetStackAmount() >= 5;

        if (!Ascendance::ConsumeMax(caster))
            return; // not empowered

        // Base doubling.
        int32 dmg = script->GetHitDamage();
        int32 bonus = dmg; // +100%

        // Resonance R1-R5: empowered abilities deal +4/8/12/16/20% extra.
        if (uint8 resRank = Ascendance::RankIndex(caster, AS_SPELL_RESONANCE_R1, 5))
            bonus += CalculatePct(dmg, int32(resRank) * 4);

        script->SetHitDamage(dmg + bonus);

        // Splash nova around the target.
        caster->CastSpell(target, AS_SPELL_OVERLOAD_NOVA, true);

        // Flowing Spirit R1-R3: spending Overload heals 4/8/12% of max health.
        if (spentBank)
            if (uint8 fsRank = Ascendance::RankIndex(caster, AS_SPELL_FLOWING_SPIRIT_R1, 3))
            {
                int32 heal = int32(caster->CountPctFromMaxHealth(int32(fsRank) * 4));
                if (heal > 0)
                    caster->CastCustomSpell(caster, AS_SPELL_TIDAL_HEAL,
                        &heal, nullptr, nullptr, true);
            }
    }
}

// ============================================================
//  4. Lava Surge (227002 / learner 227193) — Fire nuke.
//     Empower → +100%/+Resonance and Overload nova.  Conduit of
//     Flame R3 → applies an ignite DoT scaling with the hit.
// ============================================================
class spell_as_ability1 : public SpellScript
{
    PrepareSpellScript(spell_as_ability1);

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;

        // Empower only against the primary target.
        if (target == GetExplTargetUnit())
            DoEmpower(this, caster, target);

        // Conduit of Flame R1-R5: 8% per rank of the hit as a 6s Fire DoT.
        if (uint8 cfRank = Ascendance::RankIndex(caster, AS_SPELL_CONDUIT_FLAME_R1, 5))
        {
            int32 pct = int32(cfRank) * 8;
            int32 tick = CalculatePct(GetHitDamage(), pct) / 3; // 3 ticks
            if (tick > 0)
                caster->CastCustomSpell(target, AS_SPELL_LAVA_BURN,
                    &tick, nullptr, nullptr, true);
        }
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_as_ability1::HandleHit, EFFECT_0, SPELL_EFFECT_SCHOOL_DAMAGE);
    }
};

// ============================================================
//  5. Tidal Wave (227005 / learner 227202) — Frost cone that also
//     heals the lowest-health nearby ally.  Empower as above.
//     Glacial Spike R3 → applies a movement slow to those hit.
// ============================================================
class spell_as_ability2 : public SpellScript
{
    PrepareSpellScript(spell_as_ability2);

    bool _empoweredOnce = false;

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;

        // Empower a single time per cast (cone hits multiple targets).
        if (!_empoweredOnce)
        {
            _empoweredOnce = true;
            DoEmpower(this, caster, target);

            // Healing splash: heal the caster for 30% of the (post-empower)
            // primary hit — Flowing Spirit / tide identity.
            int32 heal = CalculatePct(GetHitDamage(), 30);
            if (heal > 0)
                caster->CastCustomSpell(caster, AS_SPELL_TIDAL_HEAL,
                    &heal, nullptr, nullptr, true);
        }

        // Glacial Spike R1-R3: slow each target hit (-30/40/50%).
        if (uint8 gsRank = Ascendance::RankIndex(caster, AS_SPELL_GLACIAL_SPIKE_R1, 3))
        {
            int32 slow = -(20 + int32(gsRank) * 10);
            caster->CastCustomSpell(target, AS_SPELL_FROST_SLOW,
                &slow, nullptr, nullptr, true);
        }
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_as_ability2::HandleHit, EFFECT_0, SPELL_EFFECT_SCHOOL_DAMAGE);
    }
};

// ============================================================
//  6. Storm Barrage (227006 / learner 227213) — Nature bolt that
//     arcs to nearby foes.  Empower as above.  Static Charge R3 →
//     crit hits grant a stacking haste buff.
// ============================================================
class spell_as_ability3 : public SpellScript
{
    PrepareSpellScript(spell_as_ability3);

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;

        Player* player = caster->ToPlayer();

        if (target == GetExplTargetUnit())
            DoEmpower(this, caster, target);

        // Arc to up to 2 additional nearby enemies for 50% of the hit.
        if (player)
        {
            ObjectGuid guid = player->GetGUID();
            if (sAscendanceMgr->GetArcDepth(guid) == 0)
            {
                sAscendanceMgr->SetArcDepth(guid, 1);

                int32 arc = GetHitDamage() / 2;
                std::list<Unit*> nearby;
                Acore::AnyUnfriendlyUnitInObjectRangeCheck check(target, caster, 8.0f);
                Acore::UnitListSearcher<Acore::AnyUnfriendlyUnitInObjectRangeCheck>
                    searcher(target, nearby, check);
                Cell::VisitObjects(target, searcher, 8.0f);

                int hit = 0;
                for (Unit* t : nearby)
                {
                    if (t == target || !t->IsAlive())
                        continue;
                    if (arc > 0)
                        caster->CastCustomSpell(t, AS_SPELL_STORM_ARC,
                            &arc, nullptr, nullptr, true);
                    if (++hit >= 2)
                        break;
                }
                sAscendanceMgr->SetArcDepth(guid, 0);
            }
        }
        // Static Charge's crit→haste is implemented as a proper proc
        // AuraScript (spell_as_static_charge) in Ascendance_capstones.cpp,
        // because reliable crit detection lives in the proc pipeline.
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_as_ability3::HandleHit, EFFECT_0, SPELL_EFFECT_SCHOOL_DAMAGE);
    }
};

// ============================================================
//  7. Searing Totemic Bolt (227007 / learner 227243) — Fire bolt
//     volley.  Empower as above; benefits from Conduit ignite too.
// ============================================================
class spell_as_ability4 : public SpellScript
{
    PrepareSpellScript(spell_as_ability4);

    void HandleHit(SpellEffIndex /*effIndex*/)
    {
        Unit* caster = GetCaster();
        Unit* target = GetHitUnit();
        if (!caster || !target)
            return;

        if (target == GetExplTargetUnit())
            DoEmpower(this, caster, target);

        if (uint8 cfRank = Ascendance::RankIndex(caster, AS_SPELL_CONDUIT_FLAME_R1, 5))
        {
            int32 pct = int32(cfRank) * 8;
            int32 tick = CalculatePct(GetHitDamage(), pct) / 3;
            if (tick > 0)
                caster->CastCustomSpell(target, AS_SPELL_LAVA_BURN,
                    &tick, nullptr, nullptr, true);
        }
    }

    void Register() override
    {
        OnEffectHitTarget += SpellEffectFn(
            spell_as_ability4::HandleHit, EFFECT_0, SPELL_EFFECT_SCHOOL_DAMAGE);
    }
};

// ============================================================
//  PlayerScript — cleanup AscendanceMgr state on logout / death.
// ============================================================
class Ascendance_PlayerScript : public PlayerScript
{
public:
    Ascendance_PlayerScript() : PlayerScript("Ascendance_PlayerScript") { }

    void OnPlayerLogout(Player* player) override
    {
        if (player)
            sAscendanceMgr->CleanupPlayer(player->GetGUID());
    }

    void OnPlayerJustDied(Player* player) override
    {
        if (player)
            sAscendanceMgr->CleanupPlayer(player->GetGUID());
    }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_ascendance()
{
    RegisterSpellScript(spell_as_form);
    RegisterSpellScript(spell_as_core);
    RegisterSpellScript(spell_as_overload_stack);
    RegisterSpellScript(spell_as_ability1);
    RegisterSpellScript(spell_as_ability2);
    RegisterSpellScript(spell_as_ability3);
    RegisterSpellScript(spell_as_ability4);
    new Ascendance_PlayerScript();
}
