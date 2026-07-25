/*
 * CoffingQuest — mod-evoker
 * Capstone / proc / passive support scripts for the Evoker tree.
 *
 * Scripted (real logic):
 *   spell_ev_obsidian_scales  — taking damage grants an absorb shield (ICD-free, % chance)
 *   spell_ev_living_flame     — Fire crits apply a Fire DoT
 *   spell_ev_mending_flames   — Fire damage you deal heals the lowest-HP ally
 *   spell_ev_permeating_chill — Fire damage slows the target
 *   spell_ev_hover            — Evoker casts grant the Hover buff (cast-while-moving)
 *   spell_ev_draconic_mastery — CAPSTONE MASTERY marker (read by core empower scalers)
 *
 * Marker auras (effect lives in Spell.dbc; the script only validates presence
 * and is required so spell_script_names has a real class to bind to):
 *   Draconic Aptitude, Searing Focus, Tempered Scales, Quickening, Eternal Magic,
 *   Renewing Scales, and the five "learn" gate talents.
 *
 *   Draconic Aptitude  : SPELL_AURA_MOD_DAMAGE_PERCENT_DONE (79), Fire school mask.
 *   Searing Focus      : SPELL_AURA_MOD_SPELL_CRIT_CHANCE_SCHOOL (Fire).
 *   Tempered Scales    : SPELL_AURA_MOD_INCREASE_HEALTH_PERCENT (133).
 *   Quickening         : SPELL_AURA_MOD_CASTING_SPEED_NOT_STACK / haste.
 *   Eternal Magic      : marker; read by Evoker::EmpowerPerEssence.
 *   Renewing Scales    : marker; the HoT is applied from Evoker_core's Essence proc.
 *   *_learn gates      : marker; teaching the core ability is a DBC learn effect.
 */

#include "Evoker.h"

// ============================================================
//  Obsidian Scales (205110-205112) — Tier 1.  Taking damage in
//  Dragon Form has a 10/20/30% chance to wrap you in an absorb
//  shield (205076) equal to 4/6/8% of max health for 6s.
//  Proc flags (DBC): PROC_FLAG_TAKEN_DAMAGE.
// ============================================================
class spell_ev_obsidian_scales : public AuraScript
{
    PrepareAuraScript(spell_ev_obsidian_scales);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ EV_SPELL_OBSIDIAN_SHIELD });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Unit* actor = eventInfo.GetActionTarget();
        return actor && Evoker::InForm(actor)
               && eventInfo.GetDamageInfo()
               && eventInfo.GetDamageInfo()->GetDamage() > 0;
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();
        Unit* target = GetTarget();
        if (!target)
            return;
        Player* player = target->ToPlayer();
        if (!player)
            return;

        uint8 rank = uint8(GetId() - EV_SPELL_OBSIDIAN_SCALES_R1) + 1;  // 1..3
        if (!roll_chance_i(rank * 10))                                  // 10/20/30%
            return;

        // 4/6/8% of max health absorbed.
        int32 shield = int32(player->GetMaxHealth() * (0.02f + 0.02f * rank));
        player->CastCustomSpell(player, EV_SPELL_OBSIDIAN_SHIELD,
            &shield, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_ev_obsidian_scales::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_ev_obsidian_scales::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  Living Flame (205160-205162) — Tier 3.  Your Fire spell crits
//  ignite the target with a Fire DoT (205078) dealing 5/10/15% of
//  the triggering hit over 6s.  Proc flags (DBC): DONE_SPELL_MAGIC_DMG.
// ============================================================
class spell_ev_living_flame : public AuraScript
{
    PrepareAuraScript(spell_ev_living_flame);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ EV_SPELL_LIVING_FLAME_DOT });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!d || d->GetDamage() == 0)
            return false;
        if (!(d->GetSchoolMask() & SPELL_SCHOOL_MASK_FIRE))
            return false;
        return (d->GetHitMask() & PROC_HIT_CRITICAL) != 0;
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        Unit* target = eventInfo.GetActionTarget();
        if (!caster || !target || !target->IsAlive())
            return;

        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!d)
            return;

        uint8 rank = uint8(GetId() - EV_SPELL_LIVING_FLAME_R1) + 1;  // 1..3
        // 5/10/15% of the crit, spread over 3 ticks (DoT amplitude 2s, 6s total).
        int32 perTick = int32(d->GetDamage() * (0.05f * rank) / 3.0f);
        if (perTick <= 0)
            return;
        caster->CastCustomSpell(target, EV_SPELL_LIVING_FLAME_DOT,
            &perTick, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_ev_living_flame::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_ev_living_flame::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  Mending Flames (205180-205181) — Tier 4.  Fire damage you deal
//  heals the lowest-HP-pct ally within 30yd for 10/20% of the damage.
//  Proc flags (DBC): PROC_FLAG_DONE_SPELL_MAGIC_DMG_CLASS_*.
// ============================================================
class spell_ev_mending_flames : public AuraScript
{
    PrepareAuraScript(spell_ev_mending_flames);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ EV_SPELL_MENDING_HEAL });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        DamageInfo* d = eventInfo.GetDamageInfo();
        return d && d->GetDamage() > 0
               && (d->GetSchoolMask() & SPELL_SCHOOL_MASK_FIRE) != 0;
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!caster)
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;
        DamageInfo* d = eventInfo.GetDamageInfo();
        if (!d)
            return;

        uint8 rank = uint8(GetId() - EV_SPELL_MENDING_FLAMES_R1) + 1;  // 1..2
        int32 heal = int32(d->GetDamage() * 0.10f * rank);
        if (heal <= 0)
            return;

        // Lowest-HP-pct ally within 30yd (self eligible).
        Unit* best = player;
        float bestPct = player->GetHealthPct();
        if (Group* group = player->GetGroup())
        {
            for (GroupReference* itr = group->GetFirstMember(); itr; itr = itr->next())
            {
                Player* m = itr->GetSource();
                if (m && m->IsAlive() && m->IsWithinDistInMap(player, 30.0f)
                    && m->GetHealthPct() < bestPct)
                {
                    best = m;
                    bestPct = m->GetHealthPct();
                }
            }
        }

        player->CastCustomSpell(best, EV_SPELL_MENDING_HEAL, &heal, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_ev_mending_flames::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_ev_mending_flames::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  Permeating Chill (205220-205221) — Tier 5.  Fire damage you deal
//  also chills the target, slowing it 25/50% for 4s (205079).
//  Proc flags (DBC): PROC_FLAG_DONE_SPELL_MAGIC_DMG_CLASS_*.
// ============================================================
class spell_ev_permeating_chill : public AuraScript
{
    PrepareAuraScript(spell_ev_permeating_chill);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ EV_SPELL_PERMEATING_CHILL });
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        DamageInfo* d = eventInfo.GetDamageInfo();
        return d && d->GetDamage() > 0
               && (d->GetSchoolMask() & SPELL_SCHOOL_MASK_FIRE) != 0;
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        Unit* target = eventInfo.GetActionTarget();
        if (!caster || !target || !target->IsAlive())
            return;

        uint8 rank = uint8(GetId() - EV_SPELL_PERMEATING_CHILL_R1) + 1;  // 1..2
        int32 slow = -25 * rank;  // -25 / -50% movement speed
        caster->CastCustomSpell(target, EV_SPELL_PERMEATING_CHILL,
            &slow, nullptr, nullptr, true);
    }

    void Register() override
    {
        DoCheckProc += AuraCheckProcFn(spell_ev_permeating_chill::CheckProc);
        OnEffectProc += AuraEffectProcFn(
            spell_ev_permeating_chill::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  Hover (205250-205251) — Tier 6.  Casting any Evoker ability has
//  a chance to grant Hover (205077): cast-while-moving + 30% speed
//  for 4/6s.  8s internal cooldown (EvokerMgr).  R1=50%, R2=100%.
//  Proc flags (DBC): PROC_FLAG_DONE_SPELL_*.
// ============================================================
class spell_ev_hover : public AuraScript
{
    PrepareAuraScript(spell_ev_hover);

    bool Validate(SpellInfo const* /*spellInfo*/) override
    {
        return ValidateSpellInfo({ EV_SPELL_HOVER_BUFF });
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& /*eventInfo*/)
    {
        PreventDefaultAction();
        Unit* caster = GetTarget();
        if (!Evoker::InForm(caster))
            return;
        Player* player = caster->ToPlayer();
        if (!player)
            return;

        uint8 rank = uint8(GetId() - EV_SPELL_HOVER_LEARN_R1) + 1;  // 1..2
        if (rank < 2 && !roll_chance_i(50))                         // R1 50%, R2 always
            return;
        if (!sEvokerMgr->CanHover(player->GetGUID(), getMSTime()))
            return;

        caster->CastSpell(caster, EV_SPELL_HOVER_BUFF, true);
    }

    void Register() override
    {
        OnEffectProc += AuraEffectProcFn(
            spell_ev_hover::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ============================================================
//  Draconic Mastery (205240-205242) — Tier 6 CAPSTONE MASTERY.
//  -10% CD per rank (to 30%) and +20% effect per rank (to 60%) on
//  the empowered Fire spells (Pyre, Deep Breath).
//    * The +effect half is read live by Evoker::MasteryEffectBonus
//      inside the Pyre / Deep-Breath payload scalers (core file).
//    * The -CD half is wired in Spell.dbc on each rank via
//      SPELL_AURA_ADD_PCT_MODIFIER (108) + SPELLMOD_COOLDOWN (10)
//      with EffectSpellClassMask matched to Pyre + Deep Breath.
//  This script is the marker the cooldown modifier attaches to and
//  the presence the effect scaler queries.
// ============================================================
class spell_ev_draconic_mastery : public AuraScript
{
    PrepareAuraScript(spell_ev_draconic_mastery);
    void Register() override { /* marker aura; CD via DBC, +effect via core scaler */ }
};

// ============================================================
//  Pure-DBC passive markers — required only so spell_script_names
//  binds each scripted talent ID to a real class.  Their gameplay
//  effect lives entirely in Spell.dbc (see header comment).
// ============================================================
class spell_ev_draconic_aptitude : public AuraScript
{
    PrepareAuraScript(spell_ev_draconic_aptitude);
    void Register() override { /* DBC: +Fire damage % (aura 79, Fire mask) */ }
};

class spell_ev_searing_focus : public AuraScript
{
    PrepareAuraScript(spell_ev_searing_focus);
    void Register() override { /* DBC: +Fire crit % */ }
};

class spell_ev_tempered_scales : public AuraScript
{
    PrepareAuraScript(spell_ev_tempered_scales);
    void Register() override { /* DBC: +stamina / max-health % (aura 133) */ }
};

class spell_ev_quickening : public AuraScript
{
    PrepareAuraScript(spell_ev_quickening);
    void Register() override { /* DBC: +spell haste % */ }
};

class spell_ev_eternal_magic : public AuraScript
{
    PrepareAuraScript(spell_ev_eternal_magic);
    void Register() override { /* marker: read by Evoker::EmpowerPerEssence */ }
};

class spell_ev_renewing_scales : public AuraScript
{
    PrepareAuraScript(spell_ev_renewing_scales);
    void Register() override { /* marker: HoT applied from Essence proc in core */ }
};

// ============================================================
//  "Learn" gate talents — taking the rank teaches the core ability
//  (Pyre / Azure Strike / Wing Buffet / Tail Swipe / Deep Breath) via
//  a DBC learn-spell effect.  Markers so the IDs have a bound class.
// ============================================================
class spell_ev_scintillation : public AuraScript          // learns Pyre (205002)
{
    PrepareAuraScript(spell_ev_scintillation);
    void Register() override { /* DBC learn gate */ }
};

class spell_ev_azure_learn : public AuraScript             // learns Azure Strike (205006)
{
    PrepareAuraScript(spell_ev_azure_learn);
    void Register() override { /* DBC learn gate */ }
};

class spell_ev_wing_buffet_learn : public AuraScript       // learns Wing Buffet (205005)
{
    PrepareAuraScript(spell_ev_wing_buffet_learn);
    void Register() override { /* DBC learn gate */ }
};

class spell_ev_tail_swipe_learn : public AuraScript        // learns Tail Swipe (205007)
{
    PrepareAuraScript(spell_ev_tail_swipe_learn);
    void Register() override { /* DBC learn gate */ }
};

class spell_ev_deep_breath_learn : public AuraScript       // learns Deep Breath (205009)
{
    PrepareAuraScript(spell_ev_deep_breath_learn);
    void Register() override { /* DBC learn gate */ }
};

// ============================================================
//  Registration
// ============================================================
void AddSC_evoker_capstones()
{
    // Scripted (real logic)
    RegisterSpellScript(spell_ev_obsidian_scales);
    RegisterSpellScript(spell_ev_living_flame);
    RegisterSpellScript(spell_ev_mending_flames);
    RegisterSpellScript(spell_ev_permeating_chill);
    RegisterSpellScript(spell_ev_hover);
    RegisterSpellScript(spell_ev_draconic_mastery);

    // Pure-DBC passive markers
    RegisterSpellScript(spell_ev_draconic_aptitude);
    RegisterSpellScript(spell_ev_searing_focus);
    RegisterSpellScript(spell_ev_tempered_scales);
    RegisterSpellScript(spell_ev_quickening);
    RegisterSpellScript(spell_ev_eternal_magic);
    RegisterSpellScript(spell_ev_renewing_scales);

    // Learn gates
    RegisterSpellScript(spell_ev_scintillation);
    RegisterSpellScript(spell_ev_azure_learn);
    RegisterSpellScript(spell_ev_wing_buffet_learn);
    RegisterSpellScript(spell_ev_tail_swipe_learn);
    RegisterSpellScript(spell_ev_deep_breath_learn);
}
