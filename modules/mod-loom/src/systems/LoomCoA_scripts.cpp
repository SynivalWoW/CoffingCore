/*
 * mod-loom — LoomCoA_scripts.cpp
 *
 * Per-node spell behaviours for Conquest of Azeroth nodes whose effect the DBC
 * cannot express on its own. Linked via spell_script_names (run the SQL beside
 * the module: mod_loom_coa_spell_scripts.sql).
 *
 * Batch 1 (this file):
 *   • spell_coa_worldsoul_surge (260904) — hub passive: +10% haste (melee/ranged/
 *     spell). The +25% all-Aspect multiplier is read by Loom::CoA::AspectMult.
 *
 * NB: the direct damage/heal actives (Kindle/Eruption/Mind Spike/Void Eruption/
 * Tremor/Fault Line/Maelstrom/Bloom/Wildgrowth) and the simple stat passives
 * (Cinders/Runic Wards/Verdant Vigor/Static Charge/Stoneskin/Whispers) function
 * straight from their Spell.dbc effects and need no script.
 *
 * The proc/conditional passives, the stack-system signatures (Living Flame /
 * Titanic Resolve / Embrace the Void), and the six Tier-7 capstones (one per
 * Aspect) ARE now implemented below — each reuses the helper spells +
 * Loom::CoA::AspectMult and procs off its stub spell's DBC ProcFlags.
 */
#include "LoomCoA.h"
#include "ScriptMgr.h"
#include "SpellScript.h"
#include "SpellMgr.h"
#include "SpellAuras.h"
#include "SpellAuraEffects.h"
#include "Player.h"
#include "Group.h"
#include "Unit.h"

// Heal vehicle: Bloom (260202) carries a SPELL_EFFECT_HEAL, so proc heals cast it
// with an overridden base value rather than needing a dedicated helper spell.
namespace
{
    constexpr uint32 COA_HEAL_VEHICLE   = 260202;
    // signature helper spells (injected into Spell.dbc)
    constexpr uint32 COA_KINDLING       = 260050;  // stacking Fire DoT on target (5)
    constexpr uint32 COA_COMBUST        = 260051;  // Fire burst at 5 Kindling
    constexpr uint32 COA_EMBER_SPREAD   = 260052;  // spread Fire DoT
    constexpr uint32 COA_ORDER          = 260150;  // self Order stacks (10)
    constexpr uint32 COA_AEGIS          = 260151;  // titan-forged absorb at 10 Order
    constexpr uint32 COA_STORMFLOW_BOLT = 260350;  // Nature arc
    constexpr uint32 COA_MADNESS        = 260550;  // self Madness stacks (10)
}

// 260904 — Worldsoul Surge: passive +10% haste to all attack and cast speeds.
class spell_coa_worldsoul_surge : public AuraScript
{
    PrepareAuraScript(spell_coa_worldsoul_surge);

    static constexpr float HASTE_PCT = 10.0f;

    void HandleApply(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* t = GetTarget();
        if (!t)
            return;
        t->ApplyAttackTimePercentMod(BASE_ATTACK,   HASTE_PCT, true);
        t->ApplyAttackTimePercentMod(OFF_ATTACK,    HASTE_PCT, true);
        t->ApplyAttackTimePercentMod(RANGED_ATTACK, HASTE_PCT, true);
        t->ApplyCastTimePercentMod(HASTE_PCT, true);
    }

    void HandleRemove(AuraEffect const* /*aurEff*/, AuraEffectHandleModes /*mode*/)
    {
        Unit* t = GetTarget();
        if (!t)
            return;
        t->ApplyAttackTimePercentMod(BASE_ATTACK,   HASTE_PCT, false);
        t->ApplyAttackTimePercentMod(OFF_ATTACK,    HASTE_PCT, false);
        t->ApplyAttackTimePercentMod(RANGED_ATTACK, HASTE_PCT, false);
        t->ApplyCastTimePercentMod(HASTE_PCT, false);
    }

    void Register() override
    {
        OnEffectApply  += AuraEffectApplyFn(
            spell_coa_worldsoul_surge::HandleApply, EFFECT_0,
            SPELL_AURA_DUMMY, AURA_EFFECT_HANDLE_REAL);
        OnEffectRemove += AuraEffectRemoveFn(
            spell_coa_worldsoul_surge::HandleRemove, EFFECT_0,
            SPELL_AURA_DUMMY, AURA_EFFECT_HANDLE_REAL);
    }
};

// 260405 — Seismic Retort (Stone): taken-damage proc → quake the attacker.
class spell_coa_seismic_retort : public AuraScript
{
    PrepareAuraScript(spell_coa_seismic_retort);

    void HandleProc(ProcEventInfo& eventInfo)
    {
        Unit* owner = GetTarget();
        Unit* attacker = eventInfo.GetActor();
        if (!owner || !attacker || attacker == owner || !attacker->IsAlive())
            return;
        float mult = owner->ToPlayer() ? Loom::CoA::AspectMult(owner->ToPlayer()) : 1.0f;
        uint32 dmg = uint32(120.0f * mult);
        Unit::DealDamage(owner, attacker, dmg, nullptr, DIRECT_DAMAGE,
                         SPELL_SCHOOL_MASK_NORMAL, GetSpellInfo(), false);
    }

    void Register() override
    {
        OnProc += AuraProcFn(spell_coa_seismic_retort::HandleProc);
    }
};

// 260505 — Devour (Void): on a critical hit, devour life (heal % max HP).
class spell_coa_devour : public AuraScript
{
    PrepareAuraScript(spell_coa_devour);

    void HandleProc(ProcEventInfo& eventInfo)
    {
        Unit* owner = GetTarget();
        if (!owner)
            return;
        if (!(eventInfo.GetHitMask() & PROC_HIT_CRITICAL))
            return;
        int32 heal = int32(owner->GetMaxHealth() / 25);   // ~4% max HP
        if (heal > 0)
            owner->CastCustomSpell(owner, COA_HEAL_VEHICLE, &heal, nullptr, nullptr, true);
    }

    void Register() override
    {
        OnProc += AuraProcFn(spell_coa_devour::HandleProc);
    }
};

// 260205 — Lifebind (Life): your healing echoes to the lowest-HP nearby ally.
class spell_coa_lifebind : public AuraScript
{
    PrepareAuraScript(spell_coa_lifebind);

    void HandleProc(ProcEventInfo& eventInfo)
    {
        static bool s_reentry = false;     // the echo is itself a heal — don't loop
        if (s_reentry)
            return;
        Unit* owner = GetTarget();
        HealInfo* hi = eventInfo.GetHealInfo();
        if (!owner || !hi)
            return;
        uint32 healed = hi->GetHeal();
        if (!healed)
            return;
        Player* p = owner->ToPlayer();
        if (!p)
            return;
        int32 echo = int32(healed * 15 / 100);             // 15% of the heal
        if (echo <= 0)
            return;

        Player* best = nullptr;
        float bestPct = 101.0f;
        if (Group* g = p->GetGroup())
        {
            for (GroupReference* ref = g->GetFirstMember(); ref; ref = ref->next())
            {
                Player* m = ref->GetSource();
                if (m && m != p && m->IsAlive() && p->IsWithinDistInMap(m, 40.0f))
                {
                    float pct = m->GetHealthPct();
                    if (pct < bestPct) { bestPct = pct; best = m; }
                }
            }
        }
        if (best)
        {
            s_reentry = true;
            owner->CastCustomSpell(best, COA_HEAL_VEHICLE, &echo, nullptr, nullptr, true);
            s_reentry = false;
        }
    }

    void Register() override
    {
        OnProc += AuraProcFn(spell_coa_lifebind::HandleProc);
    }
};

// ── Stack-system signatures ─────────────────────────────────────────────────

// 260004 — Living Flame (Flame): direct damage stacks Kindling on the target;
// at 5 stacks the target Combusts.
class spell_coa_living_flame : public AuraScript
{
    PrepareAuraScript(spell_coa_living_flame);
    void HandleProc(ProcEventInfo& eventInfo)
    {
        Unit* owner = GetTarget();
        Unit* victim = eventInfo.GetActionTarget();
        if (!owner || !victim || !victim->IsAlive())
            return;
        owner->CastSpell(victim, COA_KINDLING, true);
        if (Aura* k = victim->GetAura(COA_KINDLING, owner->GetGUID()))
            if (k->GetStackAmount() >= 5)
            {
                owner->CastSpell(victim, COA_COMBUST, true);
                victim->RemoveAura(COA_KINDLING, owner->GetGUID());
            }
    }
    void Register() override { OnProc += AuraProcFn(spell_coa_living_flame::HandleProc); }
};

// 260104 — Titanic Resolve (Order): taking damage builds Order; at 10 it is
// consumed for a titan-forged absorb shield.
class spell_coa_titanic_resolve : public AuraScript
{
    PrepareAuraScript(spell_coa_titanic_resolve);
    void HandleProc(ProcEventInfo& /*eventInfo*/)
    {
        Unit* owner = GetTarget();
        if (!owner)
            return;
        owner->CastSpell(owner, COA_ORDER, true);
        if (Aura* o = owner->GetAura(COA_ORDER))
            if (o->GetStackAmount() >= 10)
            {
                owner->CastSpell(owner, COA_AEGIS, true);
                owner->RemoveAura(COA_ORDER);
            }
    }
    void Register() override { OnProc += AuraProcFn(spell_coa_titanic_resolve::HandleProc); }
};

// 260503 — Corrupting Touch (Void): your periodic damage applies Madness to you.
class spell_coa_corrupting_touch : public AuraScript
{
    PrepareAuraScript(spell_coa_corrupting_touch);
    void HandleProc(ProcEventInfo& /*eventInfo*/)
    {
        if (Unit* owner = GetTarget())
            owner->CastSpell(owner, COA_MADNESS, true);
    }
    void Register() override { OnProc += AuraProcFn(spell_coa_corrupting_touch::HandleProc); }
};

// 260504 — Embrace the Void (Void): at high Madness your hits deal bonus Shadow
// damage (the Madness aura itself supplies the +dmg / +dmg-taken).
class spell_coa_embrace_void : public AuraScript
{
    PrepareAuraScript(spell_coa_embrace_void);
    void HandleProc(ProcEventInfo& eventInfo)
    {
        Unit* owner = GetTarget();
        Unit* victim = eventInfo.GetActionTarget();
        if (!owner || !victim || !victim->IsAlive())
            return;
        if (Aura* m = owner->GetAura(COA_MADNESS))
        {
            uint32 bonus = uint32(m->GetStackAmount()) * 20u;
            if (bonus)
                Unit::DealDamage(owner, victim, bonus, nullptr, DIRECT_DAMAGE,
                                 SPELL_SCHOOL_MASK_SHADOW, GetSpellInfo(), false);
        }
    }
    void Register() override { OnProc += AuraProcFn(spell_coa_embrace_void::HandleProc); }
};

// 260002 — Ember Veins (Flame): your periodic Fire damage may spread to a nearby
// enemy (proc chance is on the DBC record).
class spell_coa_ember_veins : public AuraScript
{
    PrepareAuraScript(spell_coa_ember_veins);
    void HandleProc(ProcEventInfo& eventInfo)
    {
        Unit* owner = GetTarget();
        Unit* victim = eventInfo.GetActionTarget();
        if (!owner || !victim)
            return;
        if (Unit* nearby = owner->SelectNearbyTarget(victim, 8.0f))
            owner->CastSpell(nearby, COA_EMBER_SPREAD, true);
    }
    void Register() override { OnProc += AuraProcFn(spell_coa_ember_veins::HandleProc); }
};

// 260304 — Stormflow (Tempest): your abilities may arc a storm bolt to a nearby
// enemy.
class spell_coa_stormflow : public AuraScript
{
    PrepareAuraScript(spell_coa_stormflow);
    void HandleProc(ProcEventInfo& eventInfo)
    {
        Unit* owner = GetTarget();
        Unit* victim = eventInfo.GetActionTarget();
        if (!owner || !victim)
            return;
        if (Unit* nearby = owner->SelectNearbyTarget(victim, 10.0f))
            owner->CastSpell(nearby, COA_STORMFLOW_BOLT, true);
    }
    void Register() override { OnProc += AuraProcFn(spell_coa_stormflow::HandleProc); }
};

// ── Tier-7 capstones (one per Aspect) ───────────────────────────────────────
// The apex passives, scaled well above the signatures. Each procs off its
// Aspect's theme and reuses the established helpers + Loom::CoA::AspectMult.
// Proc timing comes from each spell's DBC stub ProcFlags, like the signatures
// (the injector must stamp: Sulfuras/Eye = DEAL_DAMAGE, Bulwark/Avatar =
// TAKE_DAMAGE, Bloom = DEAL_HELPFUL, Voice = DEAL_DAMAGE w/ crit hit-mask).

// 260008 — Heart of Sulfuras (Flame): every strike slams the target to full
// Kindling and Combusts it — the Flame signature at maximum, on every hit.
class spell_coa_heart_of_sulfuras : public AuraScript
{
    PrepareAuraScript(spell_coa_heart_of_sulfuras);
    void HandleProc(ProcEventInfo& eventInfo)
    {
        Unit* owner = GetTarget();
        Unit* victim = eventInfo.GetActionTarget();
        if (!owner || !victim || !victim->IsAlive())
            return;
        float mult = owner->ToPlayer() ? Loom::CoA::AspectMult(owner->ToPlayer()) : 1.0f;
        for (int i = 0; i < 5; ++i)
            owner->CastSpell(victim, COA_KINDLING, true);
        owner->CastSpell(victim, COA_COMBUST, true);
        victim->RemoveAura(COA_KINDLING, owner->GetGUID());
        Unit::DealDamage(owner, victim, uint32(500.0f * mult), nullptr, DIRECT_DAMAGE,
                         SPELL_SCHOOL_MASK_FIRE, GetSpellInfo(), false);
    }
    void Register() override { OnProc += AuraProcFn(spell_coa_heart_of_sulfuras::HandleProc); }
};

// 260108 — Keeper's Bulwark (Order): when wounded, the titans forge an absorb —
// an automatic, far larger Titanic Resolve.
class spell_coa_keepers_bulwark : public AuraScript
{
    PrepareAuraScript(spell_coa_keepers_bulwark);
    void HandleProc(ProcEventInfo& /*eventInfo*/)
    {
        Unit* owner = GetTarget();
        if (!owner)
            return;
        if (owner->GetHealthPct() <= 50.0f && !owner->HasAura(COA_AEGIS))
            owner->CastSpell(owner, COA_AEGIS, true);
    }
    void Register() override { OnProc += AuraProcFn(spell_coa_keepers_bulwark::HandleProc); }
};

// 260208 — Worldheart Bloom (Life): your healing blooms to the whole party — a
// group-wide Lifebind.
class spell_coa_worldheart_bloom : public AuraScript
{
    PrepareAuraScript(spell_coa_worldheart_bloom);
    void HandleProc(ProcEventInfo& eventInfo)
    {
        static bool s_reentry = false;
        if (s_reentry)
            return;
        Player* p = GetTarget() ? GetTarget()->ToPlayer() : nullptr;
        HealInfo* hi = eventInfo.GetHealInfo();
        if (!p || !hi)
            return;
        int32 echo = int32(hi->GetHeal() * 25 / 100);
        if (echo <= 0)
            return;
        s_reentry = true;
        if (Group* g = p->GetGroup())
        {
            for (GroupReference* ref = g->GetFirstMember(); ref; ref = ref->next())
            {
                Player* m = ref->GetSource();
                if (m && m->IsAlive() && m->GetHealthPct() < 100.0f && p->IsWithinDistInMap(m, 40.0f))
                    p->CastCustomSpell(m, COA_HEAL_VEHICLE, &echo, nullptr, nullptr, true);
            }
        }
        else if (p->GetHealthPct() < 100.0f)
            p->CastCustomSpell(p, COA_HEAL_VEHICLE, &echo, nullptr, nullptr, true);
        s_reentry = false;
    }
    void Register() override { OnProc += AuraProcFn(spell_coa_worldheart_bloom::HandleProc); }
};

// 260308 — Eye of the Storm (Tempest): your strikes arc a storm bolt onward,
// chaining through nearby foes.
class spell_coa_eye_of_the_storm : public AuraScript
{
    PrepareAuraScript(spell_coa_eye_of_the_storm);
    void HandleProc(ProcEventInfo& eventInfo)
    {
        Unit* owner = GetTarget();
        Unit* victim = eventInfo.GetActionTarget();
        if (!owner || !victim)
            return;
        owner->CastSpell(victim, COA_STORMFLOW_BOLT, true);
        if (Unit* arc1 = owner->SelectNearbyTarget(victim, 12.0f))
        {
            owner->CastSpell(arc1, COA_STORMFLOW_BOLT, true);
            if (Unit* arc2 = owner->SelectNearbyTarget(arc1, 12.0f))
                owner->CastSpell(arc2, COA_STORMFLOW_BOLT, true);
        }
    }
    void Register() override { OnProc += AuraProcFn(spell_coa_eye_of_the_storm::HandleProc); }
};

// 260408 — Avatar of Deepholm (Stone): the mountain answers every blow — a
// greatly amplified Seismic Retort against all who strike you.
class spell_coa_avatar_of_deepholm : public AuraScript
{
    PrepareAuraScript(spell_coa_avatar_of_deepholm);
    void HandleProc(ProcEventInfo& eventInfo)
    {
        Unit* owner = GetTarget();
        Unit* attacker = eventInfo.GetActor();
        if (!owner || !attacker || attacker == owner || !attacker->IsAlive())
            return;
        float mult = owner->ToPlayer() ? Loom::CoA::AspectMult(owner->ToPlayer()) : 1.0f;
        Unit::DealDamage(owner, attacker, uint32(300.0f * mult), nullptr, DIRECT_DAMAGE,
                         SPELL_SCHOOL_MASK_NATURE, GetSpellInfo(), false);
    }
    void Register() override { OnProc += AuraProcFn(spell_coa_avatar_of_deepholm::HandleProc); }
};

// 260508 — Voice of the Old Gods (Void): your critical strikes devour life and
// feed Madness — Devour and Corruption fused and amplified.
class spell_coa_voice_old_gods : public AuraScript
{
    PrepareAuraScript(spell_coa_voice_old_gods);
    void HandleProc(ProcEventInfo& eventInfo)
    {
        Unit* owner = GetTarget();
        if (!owner)
            return;
        if (!(eventInfo.GetHitMask() & PROC_HIT_CRITICAL))
            return;
        int32 heal = int32(owner->GetMaxHealth() / 12);   // ~8% max HP
        if (heal > 0)
            owner->CastCustomSpell(owner, COA_HEAL_VEHICLE, &heal, nullptr, nullptr, true);
        owner->CastSpell(owner, COA_MADNESS, true);
        owner->CastSpell(owner, COA_MADNESS, true);        // 2 Madness per crit
    }
    void Register() override { OnProc += AuraProcFn(spell_coa_voice_old_gods::HandleProc); }
};

void AddSC_loom_coa_scripts()
{
    RegisterSpellScript(spell_coa_worldsoul_surge);
    RegisterSpellScript(spell_coa_seismic_retort);
    RegisterSpellScript(spell_coa_devour);
    RegisterSpellScript(spell_coa_lifebind);
    RegisterSpellScript(spell_coa_living_flame);
    RegisterSpellScript(spell_coa_titanic_resolve);
    RegisterSpellScript(spell_coa_corrupting_touch);
    RegisterSpellScript(spell_coa_embrace_void);
    RegisterSpellScript(spell_coa_ember_veins);
    RegisterSpellScript(spell_coa_stormflow);
    RegisterSpellScript(spell_coa_heart_of_sulfuras);   // capstone: Flame
    RegisterSpellScript(spell_coa_keepers_bulwark);     // capstone: Order
    RegisterSpellScript(spell_coa_worldheart_bloom);    // capstone: Life
    RegisterSpellScript(spell_coa_eye_of_the_storm);    // capstone: Tempest
    RegisterSpellScript(spell_coa_avatar_of_deepholm);  // capstone: Stone
    RegisterSpellScript(spell_coa_voice_old_gods);      // capstone: Void
}
