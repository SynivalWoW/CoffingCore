/*
 * mod-loom — LoomEchoEffects.cpp   (see LoomEchoEffects.h)
 *
 * Data-driven reconstruction engine for Shattered Reflections (Echoes). A single AuraScript class,
 * loom_echo_effect, is bound via spell_script_names to every echo that has a row in
 * `mod_loom_echo_effects`. The row says HOW the echo behaves; the magnitude is read live from the aura
 * itself (per-tier base point x stack) so one class + one data table covers every echo.
 *
 *   kind   0 = PROC      (DUMMY aura + DBC ProcFlags  -> CheckProc / HandleProc)
 *          1 = PERIODIC  (PERIODIC_DUMMY aura + DBC AuraInterval -> HandlePeriodic)
 *   effect 0 = DAMAGE        single-target direct damage to the proc victim
 *          1 = DAMAGE_AOE    direct damage to all enemies within `radius` of the player
 *          2 = ENERGIZE      restore mana to the player
 *          3 = HEAL          heal the player
 *          4 = CAST_TRIGGER  CastCustomSpell(trigger_spell) with the computed amount as base points
 *                            (used for echoes whose real effect is carried by a helper spell: HoTs,
 *                             absorb shields, applied buffs, freezes, summons, ...)
 *          5 = CONSUME_TARGET_STACK  (Driver 1) deal amount x the victim's stacks of `mark_spell`, then
 *                            consume them. Pairs with mark_spell/k_mark (per-stack amplify) + k_leech.
 *   (ENERGIZE restores power_type: 0 mana / 1 rage / 3 energy / 6 runic — Driver 3a.)
 *
 *   magnitude = GetAmount() * stack * (k_flat + k_ap*AP + k_sp*SP(school) + k_maxhp*MaxHP
 *                                      + k_proc*procAmount + k_stat*Stat[stat_idx])
 *
 * so "2% of attack power" => k_ap=0.01 (GetAmount()=2 -> 0.02*AP); "6% SP + 3% AP" => k_sp=0.01,
 * k_ap=0.005; "deal 50" => k_flat=1; "10% of the damage done" => k_proc=0.01. Reconstructing an echo is
 * authoring a row (out/gen_echo_worksheet.py has the source tooltips), not writing C++.
 */
#include "LoomEchoEffects.h"
#include "Cell.h"
#include "CellImpl.h"
#include "Config.h"
#include "Creature.h"
#include "DatabaseEnv.h"
#include "GridNotifiers.h"
#include "GridNotifiersImpl.h"
#include "Log.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "Spell.h"
#include "SpellAuraEffects.h"
#include "SpellAuras.h"
#include "SpellMgr.h"
#include "SpellScript.h"
#include "Timer.h"
#include "Unit.h"
#include <algorithm>
#include <cctype>
#include <list>
#include <string>
#include <unordered_map>
#include <vector>

namespace
{
    bool g_enabled = true;

    // kind selects the DRIVER: 0/1/4 are aura-driven (loom_echo_effect AuraScript), 2/3/4 also use the
    // loom_echo_player PlayerScript. ARMED_CAST uses BOTH: the aura periodic ARMS, a named cast CONSUMES.
    enum EchoKind   { ECHO_PROC = 0, ECHO_PERIODIC = 1, ECHO_RESOURCE_SPEND = 2, ECHO_ON_KILL = 3,
                      ECHO_ARMED_CAST = 4, ECHO_POOL_SPEND = 5, ECHO_PENDULUM = 6 };
    enum EchoEffect { EFX_DAMAGE = 0, EFX_DAMAGE_AOE = 1, EFX_ENERGIZE = 2, EFX_HEAL = 3, EFX_CAST_TRIGGER = 4,
                      EFX_CONSUME_TARGET_STACK = 5,  // Driver 1: spend the victim's mark stacks for a burst
                      EFX_RANDOM_CAST = 6,           // Driver 5: cast a random spell from mod_loom_echo_cast_pool
                      EFX_HOLD_LOW_HP = 7 };         // Driver 6: hold trigger_spell while below low_hp_pct (release at off_hp_pct)
    // for ECHO_PROC: which event fires the proc.
    enum EchoProcEvent { PE_DONE = 0, PE_TAKEN = 1, PE_CAST_NAMED = 2 };

    struct EchoSpec
    {
        uint8  kind        = ECHO_PROC;
        uint8  effect      = EFX_DAMAGE;
        uint8  effIndex    = 0;        // which aura effect index carries the magnitude / dummy marker
        uint8  school      = 0;        // 0 phys,1 holy,2 fire,3 nature,4 frost,5 shadow,6 arcane
        uint8  target      = 0;        // 0 the other unit (victim for done, attacker for taken), 1 self, 2 aoe
        float  radius      = 0.0f;     // AoE radius (yards)
        uint32 icdMs       = 0;        // internal cooldown
        uint32 procChance  = 0;        // 0 = use whatever the DBC/core rolls
        uint8  lowHpPct    = 0;        // if >0 and victim below this %HP, multiply proc chance (PROC) / hold aura (HOLD_LOW_HP)
        uint8  lowHpMult   = 1;
        uint8  offHpPct    = 0;        // EFX_HOLD_LOW_HP: release the held aura once HP% reaches this (0 -> == lowHpPct; no hysteresis)
        bool   critOnly    = false;    // proc only on critical hits
        bool   combatOnly  = false;    // periodic ticks only while the player is in combat
        bool   stackScale  = true;     // multiply magnitude by aura stack count
        float  kFlat = 0.f, kAp = 0.f, kSp = 0.f, kMaxHp = 0.f, kProc = 0.f, kStat = 0.f;
        float  kLevel      = 0.f;      // coeff += kLevel * caster level (per-level scaling, e.g. mark @flat+lvl values)
        int8   statIdx     = -1;       // 0 Str,1 Agi,2 Sta,3 Int,4 Spi
        uint32 triggerSpell = 0;       // for EFX_CAST_TRIGGER
        uint32 amplitudeMs  = 0;       // PERIODIC tick interval (echo auras are permanent DUMMY; the
                                       // script forces them periodic via DoEffectCalcPeriodic)
        uint8  procEvent    = PE_DONE; // ECHO_PROC only: done / taken / cast-of-named-spell
        uint32 hitMask      = 0;       // ECHO_PROC only: required PROC_HIT_* bits (0 = any). dodge/parry etc.
        uint8  powerType    = 0;       // ECHO_RESOURCE_SPEND / ENERGIZE: Powers enum (0 mana,1 rage,3 energy,6 runic)
        uint32 perAmount    = 0;       // ECHO_RESOURCE_SPEND: proc once per this much power spent (0 -> 10)
        // Driver 1 — per-caster stacking mark debuff on the victim: amplify + leech + finisher consume.
        uint32 markSpell    = 0;       // helper stacking debuff applied/read/consumed on the victim
        float  kMark        = 0.f;     // coeff += kMark * victim's stacks of markSpell (amplify; auto-zeroed on a CONSUME row)
        float  kLeech       = 0.f;     // heal the caster for kLeech * damage actually dealt (0..1)
        // Driver 2 — pooled counter: a dedicated meter aura (poolSpell) FED by DoT/HoT ticks, SPENT by a finisher.
        uint32 poolSpell    = 0;       // the dedicated meter aura (NOT a granted echo, NOT a magnitude source)
        uint32 poolCost     = 0;       // stacks the finisher cast consumes from the meter (gate: pool >= poolCost)
        uint32 feedMask     = 0;       // bit0 = DoT tick feeds, bit1 = HoT/heal tick feeds
        // Driver 4 — pendulum: a two-pole state aura (pendulumAura) that swings on which named action you take.
        uint32 pendulumAura = 0;       // the dedicated state aura; stack 1..2*poleN encodes the swing position
        uint8  poleN        = 3;       // half-span: state ranges 1..2*poleN, pole A <= poleN < pole B
        uint8  shiftAmount  = 1;       // how far each matching cast swings the state
        uint8  poleASchool  = 0;       // (authoring metadata; amplification couples via the helper auras)
        uint8  poleBSchool  = 0;       // (authoring metadata)
        uint32 poleAHelper  = 0;       // helper aura applied while at/below pole A
        uint32 poleBHelper  = 0;       // helper aura applied while at/above pole B
    };

    std::unordered_map<uint32, EchoSpec> g_specs;
    std::vector<uint32>                  g_resourceSpendIds; // subset of g_specs with kind==RESOURCE_SPEND
    std::vector<uint32>                  g_onKillIds;        // subset of g_specs with kind==ON_KILL
    std::vector<uint32>                  g_armedCastIds;     // subset of g_specs with kind==ARMED_CAST
    std::vector<uint32>                  g_poolSpendIds;     // subset of g_specs with kind==POOL_SPEND  (Driver 2)
    std::vector<uint32>                  g_pendulumIds;      // subset of g_specs with kind==PENDULUM    (Driver 4)
    // ECHO_PROC PE_CAST_NAMED + ECHO_ARMED_CAST: lower-cased spell names that trigger each echo (all ranks).
    std::unordered_map<uint32, std::vector<std::string>> g_triggerNames;
    // Driver 5: per-echo pool of spell ids; EFX_RANDOM_CAST picks one uniformly at random.
    std::unordered_map<uint32, std::vector<uint32>> g_castPool;
    // Driver 4: dedicated SIGNED name table — lower-cased cast name -> swing sign (-1/+1) per pendulum echo.
    std::unordered_map<uint32, std::vector<std::pair<std::string, int>>> g_pendulumNames;
    std::unordered_map<uint64, uint32>   g_icd;     // (guid<<32 | spellId) -> last proc msTime
    std::unordered_map<uint64, uint32>   g_spendAcc; // (guid<<32 | spellId) -> accumulated power spent
    std::unordered_map<uint64, bool>     g_armed;    // (guid<<32 | spellId) -> ARMED_CAST ready flag

    SpellSchoolMask SchoolMaskOf(uint8 s)
    {
        switch (s)
        {
            case 1: return SPELL_SCHOOL_MASK_HOLY;
            case 2: return SPELL_SCHOOL_MASK_FIRE;
            case 3: return SPELL_SCHOOL_MASK_NATURE;
            case 4: return SPELL_SCHOOL_MASK_FROST;
            case 5: return SPELL_SCHOOL_MASK_SHADOW;
            case 6: return SPELL_SCHOOL_MASK_ARCANE;
            default: return SPELL_SCHOOL_MASK_NORMAL;
        }
    }

    // magnitude shared by proc + periodic paths
    int32 ComputeAmount(Player* p, EchoSpec const& s, AuraEffect const* eff, uint8 stack, uint32 procAmount,
                        Unit* victim = nullptr)
    {
        float base = float(eff ? eff->GetAmount() : 0);
        if (s.stackScale && stack > 1)
            base *= float(stack);
        float coeff = s.kFlat;
        if (s.kAp != 0.f)    coeff += s.kAp    * p->GetTotalAttackPowerValue(BASE_ATTACK);
        if (s.kSp != 0.f)    coeff += s.kSp    * float(p->SpellBaseDamageBonusDone(SchoolMaskOf(s.school)));
        if (s.kMaxHp != 0.f) coeff += s.kMaxHp * float(p->GetMaxHealth());
        if (s.kProc != 0.f)  coeff += s.kProc  * float(procAmount);
        if (s.kStat != 0.f && s.statIdx >= 0 && s.statIdx <= 4)
            coeff += s.kStat * float(p->GetStat(Stats(s.statIdx)));
        if (s.kLevel != 0.f)
            coeff += s.kLevel * float(p->GetLevel());
        // Driver 1 amplify: + kMark per stack of OUR mark debuff on the victim (per-caster GUID).
        if (s.kMark != 0.f && s.markSpell && victim)
            if (Aura* m = victim->GetAura(s.markSpell, p->GetGUID()))
                coeff += s.kMark * float(m->GetStackAmount());
        float v = base * coeff;
        return v > 0.f ? int32(v) : 0;
    }

    // Driver 1: heal the caster for a fraction of damage actually dealt.
    void LeechHeal(Player* p, EchoSpec const& s, uint32 dmgDone, uint32 spellId)
    {
        if (s.kLeech == 0.f || !dmgDone)
            return;
        int32 heal = int32(float(dmgDone) * s.kLeech);
        if (heal <= 0)
            return;
        if (SpellInfo const* si = sSpellMgr->GetSpellInfo(spellId))
        {
            HealInfo healInfo(p, p, uint32(heal), si, si->GetSchoolMask());
            p->HealBySpell(healInfo);
        }
    }

    // Driver 2 — pool meter helpers. The meter is encoded as the stack count of a dedicated aura whose stack
    // is read/written ONLY here (never by ComputeAmount), so it is a pure counter.
    uint8 PoolGet(Player* p, uint32 id)
    {
        Aura* a = p->GetAura(id);
        return a ? a->GetStackAmount() : 0;
    }

    void PoolAdd(Player* p, uint32 id, int32 n)
    {
        if (!id)
            return;
        Aura* a = p->GetAura(id);
        if (!a)
            a = p->AddAura(id, p);
        if (!a)
            return;
        uint32 cap = a->GetSpellInfo()->StackAmount;
        if (!cap)
            cap = 100;
        int32 v = int32(a->GetStackAmount()) + n;
        if (v < 0)
            v = 0;
        if (uint32(v) > cap)
            v = int32(cap);
        // SetStackAmount (NOT ModStackAmount): Mod removes the aura when the new total is 0; we keep the meter alive.
        a->SetStackAmount(uint8(v));
    }

    void ApplyEffect(Player* p, EchoSpec const& s, Unit* victim, int32 amount, uint32 spellId)
    {
        if (amount <= 0 && s.effect != EFX_RANDOM_CAST && s.effect != EFX_HOLD_LOW_HP)
            return;   // cast/hold effects fire regardless of computed amount (payload lives in the cast/held spell)
        // SAFETY (P0.2): a damage effect must NEVER hit the caster. A PE_TAKEN proc
        // resolves victim = eventInfo.GetActor(); on a SELF-heal that actor is the
        // player, so without this guard a heal-on-tick echo (e.g. Warm-Blooded) would
        // DealDamage(p, p) every tick and kill the player right after acquiring the
        // heal. The AoE path already excludes friendlies; this covers the single-target
        // damage effects regardless of which echo row is misconfigured.
        if (victim == p && (s.effect == EFX_DAMAGE || s.effect == EFX_CONSUME_TARGET_STACK))
            return;
        switch (s.effect)
        {
            case EFX_DAMAGE:
                if (victim && victim->IsAlive())
                {
                    uint32 done = Unit::DealDamage(p, victim, uint32(amount), nullptr, SPELL_DIRECT_DAMAGE, SchoolMaskOf(s.school));
                    LeechHeal(p, s, done, spellId);
                }
                break;
            case EFX_DAMAGE_AOE:
            {
                std::list<Unit*> nearby;
                float r = s.radius > 0.f ? s.radius : 8.0f;
                Acore::AnyUnfriendlyUnitInObjectRangeCheck check(p, p, r);
                Acore::UnitListSearcher<Acore::AnyUnfriendlyUnitInObjectRangeCheck> searcher(p, nearby, check);
                Cell::VisitObjects(p, searcher, r);
                uint32 doneTotal = 0;
                for (Unit* t : nearby)
                    if (t && t->IsAlive() && p->IsValidAttackTarget(t))
                        doneTotal += Unit::DealDamage(p, t, uint32(amount), nullptr, SPELL_DIRECT_DAMAGE, SchoolMaskOf(s.school));
                LeechHeal(p, s, doneTotal, spellId);
                break;
            }
            case EFX_ENERGIZE:
            {
                // Driver 3a: restore the spec's power_type — rage(1)/energy(3)/runic(6); anything else -> mana.
                Powers pw = (s.powerType == 1 || s.powerType == 3 || s.powerType == 6) ? Powers(s.powerType) : POWER_MANA;
                p->EnergizeBySpell(p, spellId, uint32(amount), pw);
                break;
            }
            case EFX_HEAL:
                if (SpellInfo const* si = sSpellMgr->GetSpellInfo(spellId))
                {
                    HealInfo healInfo(p, p, uint32(amount), si, si->GetSchoolMask());
                    p->HealBySpell(healInfo);
                }
                break;
            case EFX_CAST_TRIGGER:
                if (s.triggerSpell)
                {
                    int32 bp = amount;
                    Unit* tgt = (s.target == 1) ? (Unit*)p : (victim ? victim : (Unit*)p);
                    p->CastCustomSpell(tgt, s.triggerSpell, &bp, nullptr, nullptr, true);
                }
                break;
            case EFX_CONSUME_TARGET_STACK:
                // Driver 1 finisher: snapshot the victim's mark stacks, deal amount x stacks, then consume them.
                if (victim && s.markSpell)
                {
                    uint32 marks = 0;
                    if (Aura* m = victim->GetAura(s.markSpell, p->GetGUID()))
                        marks = m->GetStackAmount();   // snapshot BEFORE dealing damage
                    if (marks && victim->IsAlive())
                    {
                        uint32 done = Unit::DealDamage(p, victim, uint32(amount) * marks, nullptr,
                                                       SPELL_DIRECT_DAMAGE, SchoolMaskOf(s.school));
                        LeechHeal(p, s, done, spellId);
                        victim->RemoveAura(s.markSpell, p->GetGUID());   // consume all stacks (per-caster)
                    }
                }
                break;
            case EFX_RANDOM_CAST:
            {
                auto it = g_castPool.find(spellId);
                if (it == g_castPool.end() || it->second.empty())
                    break;
                uint32 pick = it->second[urand(0, uint32(it->second.size()) - 1)];
                if (!pick)
                    break;
                Unit* tgt = (s.target == 1) ? (Unit*)p : (victim ? victim : (Unit*)p);
                int32 bp = amount > 0 ? amount : 0;
                p->CastCustomSpell(tgt, pick, &bp, nullptr, nullptr, true);
                break;
            }
            case EFX_HOLD_LOW_HP:
            {
                if (!s.triggerSpell)
                    break;
                float hp    = p->GetMaxHealth() ? p->GetHealthPct() : 100.f;
                bool  has   = p->HasAura(s.triggerSpell);
                uint8 onAt  = s.lowHpPct ? s.lowHpPct : 100;
                uint8 offAt = s.offHpPct ? s.offHpPct : onAt;   // hysteresis; offHpPct==0 -> release == apply threshold
                if (!has && hp <= float(onAt))
                    p->CastSpell(p, s.triggerSpell, true);
                else if (has && hp >= float(offAt))
                    p->RemoveAurasDueToSpell(s.triggerSpell);
                break;
            }
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
class loom_echo_effect : public AuraScript
{
    PrepareAuraScript(loom_echo_effect);

    EchoSpec const* Spec() const
    {
        auto it = g_specs.find(GetId());
        return it == g_specs.end() ? nullptr : &it->second;
    }

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        EchoSpec const* s = Spec();
        if (!s || s->kind != ECHO_PROC)
            return false;
        Unit* owner = GetUnitOwner();
        if (!owner || !owner->ToPlayer())
            return false;

        DamageInfo* di = eventInfo.GetDamageInfo();
        if (s->critOnly)
        {
            if (!di || (di->GetHitMask() & PROC_HIT_CRITICAL) == 0)
                return false;
        }
        // hit-outcome filter (dodge/parry/block/when-struck). 0 = any outcome.
        if (s->hitMask)
        {
            if (!di || (di->GetHitMask() & s->hitMask) == 0)
                return false;
        }
        // PE_CAST_NAMED: only fire when the triggering spell's name matches the echo's list (all ranks).
        if (s->procEvent == PE_CAST_NAMED)
        {
            auto it = g_triggerNames.find(GetId());
            SpellInfo const* si = eventInfo.GetSpellInfo();
            if (it == g_triggerNames.end() || !si)
                return false;
            std::string nm = si->SpellName[0] ? si->SpellName[0] : "";
            std::transform(nm.begin(), nm.end(), nm.begin(), ::tolower);
            bool match = false;
            for (std::string const& want : it->second)
                if (nm == want) { match = true; break; }
            if (!match)
                return false;
        }
        // ICD
        if (s->icdMs)
        {
            uint64 key = (uint64(owner->GetGUID().GetCounter()) << 32) | GetId();
            uint32 now = getMSTime();
            auto it = g_icd.find(key);
            if (it != g_icd.end() && getMSTimeDiff(it->second, now) < s->icdMs)
                return false;
        }
        // proc chance (with low-HP multiplier)
        if (s->procChance)
        {
            uint32 chance = s->procChance;
            if (s->lowHpPct)
            {
                Unit* victim = eventInfo.GetProcTarget();
                if (victim && victim->GetMaxHealth() &&
                    victim->GetHealthPct() <= float(s->lowHpPct))
                    chance *= s->lowHpMult;
            }
            if (!roll_chance_i(int32(std::min<uint32>(chance, 100))))
                return false;
        }
        return true;
    }

    void HandleProc(AuraEffect const* aurEff, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        EchoSpec const* s = Spec();
        if (!s)
            return;
        Player* p = GetUnitOwner() ? GetUnitOwner()->ToPlayer() : nullptr;
        if (!p)
            return;
        if (aurEff->GetEffIndex() != s->effIndex)
            return;

        uint32 procAmount = 0;
        if (DamageInfo* di = eventInfo.GetDamageInfo())
            procAmount = di->GetDamage();
        else if (HealInfo* hi = eventInfo.GetHealInfo())
            procAmount = hi->GetHeal();

        // For a TAKEN proc the "enemy" is the attacker (GetActor); for DONE/CAST it's the proc target.
        Unit* victim = (s->procEvent == PE_TAKEN) ? eventInfo.GetActor() : eventInfo.GetProcTarget();
        int32 amount = ComputeAmount(p, *s, aurEff, GetStackAmount(), procAmount, victim);
        ApplyEffect(p, *s, victim, amount, GetId());

        if (s->icdMs)
            g_icd[(uint64(p->GetGUID().GetCounter()) << 32) | GetId()] = getMSTime();
    }

    // Echo auras are permanent DUMMY auras. For periodic echoes we FORCE the dummy to tick from script
    // (no DBC aura-type change needed) — the in-repo pattern used by mod-carnage / mod-arrakoa.
    void CalcPeriodic(AuraEffect const* /*aurEff*/, bool& isPeriodic, int32& amplitude)
    {
        EchoSpec const* s = Spec();
        // PERIODIC ticks the effect; ARMED_CAST ticks only to (re)arm the next named cast.
        if (s && (s->kind == ECHO_PERIODIC || s->kind == ECHO_ARMED_CAST))
        {
            isPeriodic = true;
            amplitude  = s->amplitudeMs ? int32(s->amplitudeMs) : 1000;
        }
    }

    void HandlePeriodic(AuraEffect const* aurEff)
    {
        EchoSpec const* s = Spec();
        if (!s)
            return;
        Player* p = GetUnitOwner() ? GetUnitOwner()->ToPlayer() : nullptr;
        if (!p || aurEff->GetEffIndex() != s->effIndex)
            return;
        if (s->combatOnly && !p->IsInCombat())
            return;
        if (s->kind == ECHO_ARMED_CAST)
        {
            // arm: the next cast of a named ability (consumed in OnPlayerSpellCast) unleashes the effect.
            g_armed[(uint64(p->GetGUID().GetCounter()) << 32) | GetId()] = true;
            return;
        }
        if (s->kind != ECHO_PERIODIC)
            return;
        Unit* victim = p->GetVictim();
        int32 amount = ComputeAmount(p, *s, aurEff, GetStackAmount(), 0, victim);
        ApplyEffect(p, *s, victim, amount, GetId());
    }

    void Register() override
    {
        // Every echo aura is a permanent DUMMY. We bind each handler ONCE with EFFECT_ALL + SPELL_AURA_DUMMY
        // instead of explicitly enumerating EFFECT_0/1/2. AC's binding validator (AuraScript::_Validate ->
        // EffectHook::GetAffectedEffectsMask) treats EFFECT_ALL as "the set of indices whose DBC effect IS a
        // DUMMY aura", so the binding is accepted as long as the spell carries at least one DUMMY effect and
        // AC emits NO "did not match dbc effect data" warning. (The old per-index binding warned for every
        // index that wasn't DUMMY — and ~all echoes carry DUMMY on EFFECT_0 only, so each spell logged the
        // EFFECT_1 + EFFECT_2 mismatch on three hooks = 6 spurious warnings per echo: the log storm.)
        // The handler still fires per matching DUMMY index; the `aurEff->GetEffIndex() != s->effIndex` guard
        // inside HandleProc/HandlePeriodic restricts the real work to the spec's designated index (eff_index,
        // which the data uses across 0/1/2), so multi-DUMMY echoes never double-fire and single-DUMMY echoes
        // behave exactly as before. CheckProc/CalcPeriodic additionally gate on the spec's `kind`.
        DoCheckProc += AuraCheckProcFn(loom_echo_effect::CheckProc);
        OnEffectProc += AuraEffectProcFn(loom_echo_effect::HandleProc, EFFECT_ALL, SPELL_AURA_DUMMY);
        DoEffectCalcPeriodic += AuraEffectCalcPeriodicFn(loom_echo_effect::CalcPeriodic, EFFECT_ALL, SPELL_AURA_DUMMY);
        OnEffectPeriodic += AuraEffectPeriodicFn(loom_echo_effect::HandlePeriodic, EFFECT_ALL, SPELL_AURA_DUMMY);
    }
};

// ─────────────────────────────────────────────────────────────────────────────
class LoomEchoEffectsWorldScript : public WorldScript
{
public:
    LoomEchoEffectsWorldScript() : WorldScript("LoomEchoEffectsWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        // Gate ONLY on the dispatcher's own key (+ the master). Deliberately NOT on
        // Loom.Echoes.Enable: that key belongs to the Shattered-Reflections PICKER, but this
        // dispatcher is ALSO what Mystic Enchants (ids 83674, 84366-84739) and perk node procs
        // ride — disabling/removing the picker must never silently no-op those. (The picker is
        // retired via loader + SQL removal, never via this flag.)
        g_enabled = sConfigMgr->GetOption<bool>("Loom.Echoes.Effects.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);
    }

    void OnStartup() override
    {
        if (!g_enabled)
            return;
        LoadSpecs();
        // Driver 2: per-character pool-meter persistence lives in the CHARACTERS database (CREATE IF NOT EXISTS,
        // guarded like the world self-heals). Flushed on logout, restored on login — never written per tick.
        CharacterDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `mod_loom_echo_pool` ("
            "`guid` INT UNSIGNED NOT NULL,"
            "`pool_spell` INT UNSIGNED NOT NULL,"
            "`value` SMALLINT UNSIGNED NOT NULL DEFAULT 0,"
            "PRIMARY KEY (`guid`,`pool_spell`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
    }

    static void LoadSpecs()
    {
        g_specs.clear();
        // Self-heal so the engine never errors on a rig that has not yet imported the spec rows.
        WorldDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `mod_loom_echo_effects` ("
            "`spell_id` INT UNSIGNED NOT NULL,"
            "`kind` TINYINT UNSIGNED NOT NULL DEFAULT 0,"
            "`effect` TINYINT UNSIGNED NOT NULL DEFAULT 0,"
            "`eff_index` TINYINT UNSIGNED NOT NULL DEFAULT 0,"
            "`school` TINYINT UNSIGNED NOT NULL DEFAULT 0,"
            "`target` TINYINT UNSIGNED NOT NULL DEFAULT 0,"
            "`radius` FLOAT NOT NULL DEFAULT 0,"
            "`icd_ms` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`proc_chance` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`low_hp_pct` TINYINT UNSIGNED NOT NULL DEFAULT 0,"
            "`low_hp_mult` TINYINT UNSIGNED NOT NULL DEFAULT 1,"
            "`crit_only` TINYINT UNSIGNED NOT NULL DEFAULT 0,"
            "`combat_only` TINYINT UNSIGNED NOT NULL DEFAULT 0,"
            "`stack_scale` TINYINT UNSIGNED NOT NULL DEFAULT 1,"
            "`k_flat` FLOAT NOT NULL DEFAULT 0,"
            "`k_ap` FLOAT NOT NULL DEFAULT 0,"
            "`k_sp` FLOAT NOT NULL DEFAULT 0,"
            "`k_maxhp` FLOAT NOT NULL DEFAULT 0,"
            "`k_proc` FLOAT NOT NULL DEFAULT 0,"
            "`k_stat` FLOAT NOT NULL DEFAULT 0,"
            "`stat_idx` TINYINT NOT NULL DEFAULT -1,"
            "`trigger_spell` INT UNSIGNED NOT NULL DEFAULT 0,"
            "`amplitude_ms` INT UNSIGNED NOT NULL DEFAULT 0,"   // periodic tick interval; consumed by the DBC overlay, not the engine
            "`proc_event` TINYINT UNSIGNED NOT NULL DEFAULT 0," // ECHO_PROC: 0 done, 1 taken, 2 cast-of-named-spell
            "`hit_mask` INT UNSIGNED NOT NULL DEFAULT 0,"       // ECHO_PROC: required PROC_HIT_* bits (dodge/parry/block)
            "`power_type` TINYINT UNSIGNED NOT NULL DEFAULT 0," // ECHO_RESOURCE_SPEND: Powers enum
            "`per_amount` INT UNSIGNED NOT NULL DEFAULT 0,"     // ECHO_RESOURCE_SPEND: proc per this much power spent
            "`mark_spell` INT UNSIGNED NOT NULL DEFAULT 0,"     // Driver 1: per-caster mark debuff on the victim
            "`k_mark` FLOAT NOT NULL DEFAULT 0,"                // Driver 1: amplify per mark stack
            "`k_leech` FLOAT NOT NULL DEFAULT 0,"               // Driver 1: heal caster = k_leech * damage dealt
            "`pool_spell` INT UNSIGNED NOT NULL DEFAULT 0,"     // Driver 2: the dedicated meter aura
            "`pool_cost` INT UNSIGNED NOT NULL DEFAULT 0,"      // Driver 2: stacks the finisher consumes
            "`feed_mask` INT UNSIGNED NOT NULL DEFAULT 0,"      // Driver 2: bit0 DoT-tick feeds, bit1 HoT/heal-tick feeds
            "`pendulum_aura` INT UNSIGNED NOT NULL DEFAULT 0,"  // Driver 4: the dedicated state aura
            "`pole_n` TINYINT UNSIGNED NOT NULL DEFAULT 3,"     // Driver 4: half-span (state 1..2*pole_n)
            "`shift_amount` TINYINT UNSIGNED NOT NULL DEFAULT 1," // Driver 4: swing distance per matching cast
            "`pole_a_school` TINYINT UNSIGNED NOT NULL DEFAULT 0," // Driver 4: authoring metadata
            "`pole_b_school` TINYINT UNSIGNED NOT NULL DEFAULT 0," // Driver 4: authoring metadata
            "`pole_a_helper` INT UNSIGNED NOT NULL DEFAULT 0,"  // Driver 4: helper aura while at/below pole A
            "`pole_b_helper` INT UNSIGNED NOT NULL DEFAULT 0,"  // Driver 4: helper aura while at/above pole B
            "`comment` VARCHAR(255) NOT NULL DEFAULT '',"
            "PRIMARY KEY (`spell_id`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        // names that trigger a PE_CAST_NAMED echo (one row per (echo, spell name); matches all ranks).
        // Also used by ARMED_CAST (Driver 3a) and POOL_SPEND (Driver 2) — all of which read it sign-free.
        WorldDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `mod_loom_echo_trigger_names` ("
            "`spell_id` INT UNSIGNED NOT NULL,"
            "`trigger_name` VARCHAR(100) NOT NULL,"
            "PRIMARY KEY (`spell_id`,`trigger_name`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        // Driver 4: dedicated SIGNED name table — a pendulum cast carries a swing direction (sign), so it cannot
        // share the sign-free trigger-names table. One row per (echo, name); sign -1 swings toward pole A, +1 pole B.
        WorldDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `mod_loom_echo_pendulum_names` ("
            "`spell_id` INT UNSIGNED NOT NULL,"
            "`trigger_name` VARCHAR(100) NOT NULL,"
            "`sign` TINYINT NOT NULL DEFAULT 1,"
            "PRIMARY KEY (`spell_id`,`trigger_name`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        // Driver 5: random-cast pool (self-heal so the loader never errors before the rows are imported).
        WorldDatabase.DirectExecute(
            "CREATE TABLE IF NOT EXISTS `mod_loom_echo_cast_pool` ("
            "`spell_id` INT UNSIGNED NOT NULL,"
            "`pool_spell_id` INT UNSIGNED NOT NULL,"
            "PRIMARY KEY (`spell_id`,`pool_spell_id`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        // Driver 1 self-heal: CREATE TABLE IF NOT EXISTS does NOT add columns to a pre-existing table, so
        // add the mark/leech columns guarded by information_schema (idempotent; no separate SQL import needed).
        if (!WorldDatabase.Query("SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='mark_spell'"))
            WorldDatabase.DirectExecute("ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `mark_spell` INT UNSIGNED NOT NULL DEFAULT 0");
        if (!WorldDatabase.Query("SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='k_mark'"))
            WorldDatabase.DirectExecute("ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `k_mark` FLOAT NOT NULL DEFAULT 0");
        if (!WorldDatabase.Query("SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='k_leech'"))
            WorldDatabase.DirectExecute("ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `k_leech` FLOAT NOT NULL DEFAULT 0");

        // Driver 2 self-heal (pooled counter).
        if (!WorldDatabase.Query("SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='pool_spell'"))
            WorldDatabase.DirectExecute("ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `pool_spell` INT UNSIGNED NOT NULL DEFAULT 0");
        if (!WorldDatabase.Query("SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='pool_cost'"))
            WorldDatabase.DirectExecute("ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `pool_cost` INT UNSIGNED NOT NULL DEFAULT 0");
        if (!WorldDatabase.Query("SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='feed_mask'"))
            WorldDatabase.DirectExecute("ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `feed_mask` INT UNSIGNED NOT NULL DEFAULT 0");
        // Driver 4 self-heal (pendulum).
        if (!WorldDatabase.Query("SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='pendulum_aura'"))
            WorldDatabase.DirectExecute("ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `pendulum_aura` INT UNSIGNED NOT NULL DEFAULT 0");
        if (!WorldDatabase.Query("SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='pole_n'"))
            WorldDatabase.DirectExecute("ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `pole_n` TINYINT UNSIGNED NOT NULL DEFAULT 3");
        if (!WorldDatabase.Query("SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='shift_amount'"))
            WorldDatabase.DirectExecute("ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `shift_amount` TINYINT UNSIGNED NOT NULL DEFAULT 1");
        if (!WorldDatabase.Query("SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='pole_a_school'"))
            WorldDatabase.DirectExecute("ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `pole_a_school` TINYINT UNSIGNED NOT NULL DEFAULT 0");
        if (!WorldDatabase.Query("SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='pole_b_school'"))
            WorldDatabase.DirectExecute("ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `pole_b_school` TINYINT UNSIGNED NOT NULL DEFAULT 0");
        if (!WorldDatabase.Query("SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='pole_a_helper'"))
            WorldDatabase.DirectExecute("ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `pole_a_helper` INT UNSIGNED NOT NULL DEFAULT 0");
        if (!WorldDatabase.Query("SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='pole_b_helper'"))
            WorldDatabase.DirectExecute("ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `pole_b_helper` INT UNSIGNED NOT NULL DEFAULT 0");
        // Driver 5/6 self-heal: per-level coefficient + hold release-threshold (MySQL-safe guarded ALTER; NOT MariaDB IF NOT EXISTS).
        if (!WorldDatabase.Query("SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='k_level'"))
            WorldDatabase.DirectExecute("ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `k_level` FLOAT NOT NULL DEFAULT 0");
        if (!WorldDatabase.Query("SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='mod_loom_echo_effects' AND COLUMN_NAME='off_hp_pct'"))
            WorldDatabase.DirectExecute("ALTER TABLE `mod_loom_echo_effects` ADD COLUMN `off_hp_pct` TINYINT UNSIGNED NOT NULL DEFAULT 0");

        QueryResult r = WorldDatabase.Query(
            "SELECT spell_id, kind, effect, eff_index, school, target, radius, icd_ms, proc_chance, "
            "low_hp_pct, low_hp_mult, crit_only, combat_only, stack_scale, k_flat, k_ap, k_sp, k_maxhp, "
            "k_proc, k_stat, stat_idx, trigger_spell, amplitude_ms, proc_event, hit_mask, power_type, "
            "per_amount, mark_spell, k_mark, k_leech, pool_spell, pool_cost, feed_mask, pendulum_aura, "
            "pole_n, shift_amount, pole_a_school, pole_b_school, pole_a_helper, pole_b_helper, "
            "k_level, off_hp_pct "
            "FROM mod_loom_echo_effects");
        if (!r)
        {
            LOG_INFO("module", "mod-loom: echo effects engine — 0 specs loaded.");
            return;
        }
        do
        {
            Field* f = r->Fetch();
            EchoSpec s;
            uint32 id      = f[0].Get<uint32>();
            s.kind         = f[1].Get<uint8>();
            s.effect       = f[2].Get<uint8>();
            s.effIndex     = f[3].Get<uint8>();
            s.school       = f[4].Get<uint8>();
            s.target       = f[5].Get<uint8>();
            s.radius       = f[6].Get<float>();
            s.icdMs        = f[7].Get<uint32>();
            s.procChance   = f[8].Get<uint32>();
            s.lowHpPct     = f[9].Get<uint8>();
            s.lowHpMult    = f[10].Get<uint8>();
            s.critOnly     = f[11].Get<uint8>() != 0;
            s.combatOnly   = f[12].Get<uint8>() != 0;
            s.stackScale   = f[13].Get<uint8>() != 0;
            s.kFlat        = f[14].Get<float>();
            s.kAp          = f[15].Get<float>();
            s.kSp          = f[16].Get<float>();
            s.kMaxHp       = f[17].Get<float>();
            s.kProc        = f[18].Get<float>();
            s.kStat        = f[19].Get<float>();
            s.statIdx      = f[20].Get<int8>();
            s.triggerSpell = f[21].Get<uint32>();
            s.amplitudeMs  = f[22].Get<uint32>();
            s.procEvent    = f[23].Get<uint8>();
            s.hitMask      = f[24].Get<uint32>();
            s.powerType    = f[25].Get<uint8>();
            s.perAmount    = f[26].Get<uint32>();
            s.markSpell    = f[27].Get<uint32>();
            s.kMark        = f[28].Get<float>();
            s.kLeech       = f[29].Get<float>();
            s.poolSpell    = f[30].Get<uint32>();
            s.poolCost     = f[31].Get<uint32>();
            s.feedMask     = f[32].Get<uint32>();
            s.pendulumAura = f[33].Get<uint32>();
            s.poleN        = f[34].Get<uint8>();
            s.shiftAmount  = f[35].Get<uint8>();
            s.poleASchool  = f[36].Get<uint8>();
            s.poleBSchool  = f[37].Get<uint8>();
            s.poleAHelper  = f[38].Get<uint32>();
            s.poleBHelper  = f[39].Get<uint32>();
            s.kLevel       = f[40].Get<float>();
            s.offHpPct     = f[41].Get<uint8>();
            if (s.effect == EFX_CONSUME_TARGET_STACK)
                s.kMark = 0.f;   // finisher already multiplies by *marks; never also via kMark (no double-count)
            g_specs[id] = s;
        } while (r->NextRow());

        g_resourceSpendIds.clear();
        g_onKillIds.clear();
        g_armedCastIds.clear();
        g_poolSpendIds.clear();
        g_pendulumIds.clear();
        for (auto const& kv : g_specs)
        {
            if (kv.second.kind == ECHO_RESOURCE_SPEND) g_resourceSpendIds.push_back(kv.first);
            else if (kv.second.kind == ECHO_ON_KILL)   g_onKillIds.push_back(kv.first);
            else if (kv.second.kind == ECHO_ARMED_CAST) g_armedCastIds.push_back(kv.first);
            else if (kv.second.kind == ECHO_POOL_SPEND) g_poolSpendIds.push_back(kv.first);
            else if (kv.second.kind == ECHO_PENDULUM)   g_pendulumIds.push_back(kv.first);
        }

        // PE_CAST_NAMED trigger names (lower-cased for case-insensitive match).
        g_triggerNames.clear();
        if (QueryResult tn = WorldDatabase.Query("SELECT spell_id, trigger_name FROM mod_loom_echo_trigger_names"))
        {
            do
            {
                Field* f = tn->Fetch();
                std::string nm = f[1].Get<std::string>();
                std::transform(nm.begin(), nm.end(), nm.begin(), ::tolower);
                g_triggerNames[f[0].Get<uint32>()].push_back(nm);
            } while (tn->NextRow());
        }

        // Driver 5: random-cast pools.
        g_castPool.clear();
        if (QueryResult cp = WorldDatabase.Query("SELECT spell_id, pool_spell_id FROM mod_loom_echo_cast_pool"))
        {
            do
            {
                Field* f = cp->Fetch();
                uint32 id = f[0].Get<uint32>();
                uint32 ps = f[1].Get<uint32>();
                if (ps)
                    g_castPool[id].push_back(ps);
            } while (cp->NextRow());
        }

        // Driver 4: signed pendulum cast names (lower-cased; sign = swing direction).
        g_pendulumNames.clear();
        if (QueryResult pn = WorldDatabase.Query("SELECT spell_id, trigger_name, sign FROM mod_loom_echo_pendulum_names"))
        {
            do
            {
                Field* f = pn->Fetch();
                std::string nm = f[1].Get<std::string>();
                std::transform(nm.begin(), nm.end(), nm.begin(), ::tolower);
                int sign = f[2].Get<int8>() < 0 ? -1 : 1;
                g_pendulumNames[f[0].Get<uint32>()].push_back(std::make_pair(nm, sign));
            } while (pn->NextRow());
        }

        LOG_INFO("module", "mod-loom: echo effects engine — {} specs loaded ({} cast-name filters, {} pendulum-name sets).",
                 g_specs.size(), g_triggerNames.size(), g_pendulumNames.size());
    }
};

// ─────────────────────────────────────────────────────────────────────────────
// Player-event driver for echoes the aura-proc system can't express: resource-spend (on cast that
// spends power) and on-kill. Reads the same spec map; the echo aura supplies the magnitude.
class LoomEchoPlayerScript : public PlayerScript
{
public:
    LoomEchoPlayerScript() : PlayerScript("LoomEchoPlayerScript") {}

    void OnPlayerSpellCast(Player* player, Spell* spell, bool /*skipCheck*/) override
    {
        if (!g_enabled || !player || !spell)
            return;
        SpellInfo const* si = spell->GetSpellInfo();
        if (!si)
            return;
        uint32 guid = player->GetGUID().GetCounter();

        // ARMED_CAST consume: casting a named ability while armed unleashes the echo's effect, then disarms.
        if (!g_armedCastIds.empty())
        {
            std::string nm = si->SpellName[0] ? si->SpellName[0] : "";
            std::transform(nm.begin(), nm.end(), nm.begin(), ::tolower);
            for (uint32 id : g_armedCastIds)
            {
                uint64 key = (uint64(guid) << 32) | id;
                auto ait = g_armed.find(key);
                if (ait == g_armed.end() || !ait->second)
                    continue;
                auto nit = g_triggerNames.find(id);
                if (nit == g_triggerNames.end())
                    continue;
                bool match = false;
                for (std::string const& want : nit->second)
                    if (nm == want) { match = true; break; }
                if (!match)
                    continue;
                Aura* a = player->GetAura(id);
                AuraEffect* eff = a ? a->GetEffect(g_specs[id].effIndex) : nullptr;
                if (!eff)
                    continue;
                Unit* victim = player->GetVictim();
                int32 amount = ComputeAmount(player, g_specs[id], eff, a->GetStackAmount(), 0, victim);
                ApplyEffect(player, g_specs[id], victim, amount, id);
                ait->second = false;   // disarm until the next periodic re-arm
            }
        }

        // POOL_SPEND (Driver 2) + PENDULUM (Driver 4) trigger on the named cast regardless of power cost, so
        // they MUST run before the resource-spend power-cost early-out below. Compute the cast name once.
        if (!g_poolSpendIds.empty() || !g_pendulumIds.empty())
        {
            std::string castName = si->SpellName[0] ? si->SpellName[0] : "";
            std::transform(castName.begin(), castName.end(), castName.begin(), ::tolower);

            // POOL_SPEND: a finisher whose name matches the (sign-free) trigger-names table spends the meter.
            for (uint32 id : g_poolSpendIds)
            {
                EchoSpec const& s = g_specs[id];
                if (!s.poolSpell || PoolGet(player, s.poolSpell) < s.poolCost)
                    continue;
                auto nit = g_triggerNames.find(id);
                if (nit == g_triggerNames.end())
                    continue;
                bool match = false;
                for (std::string const& want : nit->second)
                    if (castName == want) { match = true; break; }
                if (!match)
                    continue;
                PoolAdd(player, s.poolSpell, -int32(s.poolCost));
                // stack=1 so the METER stack never inflates the finisher's magnitude (the finisher is its own echo
                // aura, typically EFX_CAST_TRIGGER). The pool depth gates IF it fires, not how hard.
                AuraEffect* eff = nullptr;
                if (Aura* a = player->GetAura(id))
                    eff = a->GetEffect(s.effIndex);
                Unit* victim = player->GetVictim();
                int32 amount = ComputeAmount(player, s, eff, 1, 0, victim);
                ApplyEffect(player, s, victim, amount, id);
            }

            // PENDULUM director: a signed named cast swings the two-pole state aura and toggles the pole helpers.
            for (uint32 id : g_pendulumIds)
            {
                EchoSpec const& s = g_specs[id];
                if (!s.pendulumAura || !player->GetAura(id))   // the pendulum echo aura must be granted
                    continue;
                auto nit = g_pendulumNames.find(id);
                if (nit == g_pendulumNames.end())
                    continue;
                int sign = 0;
                for (auto const& pr : nit->second)
                    if (castName == pr.first) { sign = pr.second; break; }
                if (sign == 0)
                    continue;
                Aura* state = player->GetAura(s.pendulumAura);
                if (!state)
                    state = player->AddAura(s.pendulumAura, player);
                if (!state)
                    continue;
                int32 span = 2 * int32(s.poleN ? s.poleN : 1);
                int32 cur  = int32(state->GetStackAmount());
                if (cur < 1)
                    cur = 1;
                int32 step = sign * int32(s.shiftAmount ? s.shiftAmount : 1);
                int32 next = cur + step;
                if (next < 1)      next = 1;          // manual clamp >= 1 (SetStackAmount, never ModStackAmount)
                if (next > span)   next = span;
                if (next != cur)
                    state->SetStackAmount(uint8(next));
                // pole-helper toggle (Eclipse-style three zones): the helper auras mark the EXTREMES — at/below
                // the low pole (state 1..poleN's bottom edge) and at/above the high pole — with a neutral MIDDLE.
                // pole A region = bottom `poleN` stacks; pole B region = top `poleN` stacks. With span==2*poleN the
                // two regions meet at the center, so the "middle -> remove both" branch is reached only when a pole
                // span is configured smaller than half (a future authoring option) — it is kept correct regardless.
                int32 loEdge = int32(s.poleN);                 // <= loEdge  -> pole A
                int32 hiEdge = span - int32(s.poleN) + 1;      // >= hiEdge  -> pole B  (== loEdge+1 when span==2*poleN)
                bool atPoleA = next <= loEdge;
                bool atPoleB = next >= hiEdge;
                if (atPoleA && atPoleB)                          // overlap (very small span): keep the side we swung toward
                {
                    if (sign < 0) atPoleB = false;
                    else          atPoleA = false;
                }
                if (atPoleA)
                {
                    if (s.poleBHelper) player->RemoveAura(s.poleBHelper);
                    if (s.poleAHelper && !player->GetAura(s.poleAHelper)) player->AddAura(s.poleAHelper, player);
                }
                else if (atPoleB)
                {
                    if (s.poleAHelper) player->RemoveAura(s.poleAHelper);
                    if (s.poleBHelper && !player->GetAura(s.poleBHelper)) player->AddAura(s.poleBHelper, player);
                }
                else
                {
                    if (s.poleAHelper) player->RemoveAura(s.poleAHelper);
                    if (s.poleBHelper) player->RemoveAura(s.poleBHelper);
                }
            }
        }

        // RESOURCE_SPEND: accumulate the cast's power cost; proc once per per_amount of the matched power.
        int32 cost = spell->GetPowerCost();
        if (cost <= 0)
            return;
        uint8 castPower = uint8(si->PowerType);
        for (uint32 id : g_resourceSpendIds)
        {
            EchoSpec const& s = g_specs[id];
            if (s.powerType != castPower)
                continue;
            Aura* a = player->GetAura(id);
            if (!a)
                continue;
            AuraEffect* eff = a->GetEffect(s.effIndex);
            if (!eff)
                continue;
            uint64 key = (uint64(guid) << 32) | id;
            uint32 per = s.perAmount ? s.perAmount : 10;
            uint32 acc = g_spendAcc[key] + uint32(cost);
            int guardRail = 0;
            while (acc >= per && guardRail++ < 50)
            {
                Unit* victim = player->GetVictim();
                int32 amount = ComputeAmount(player, s, eff, a->GetStackAmount(), 0, victim);
                ApplyEffect(player, s, victim, amount, id);
                acc -= per;
            }
            g_spendAcc[key] = acc;
        }
    }

    void OnPlayerCreatureKill(Player* player, Creature* killed) override
    {
        if (!g_enabled || !player)
            return;
        for (uint32 id : g_onKillIds)
        {
            EchoSpec const& s = g_specs[id];
            Aura* a = player->GetAura(id);
            if (!a)
                continue;
            AuraEffect* eff = a->GetEffect(s.effIndex);
            if (!eff)
                continue;
            int32 amount = ComputeAmount(player, s, eff, a->GetStackAmount(), 0, killed);
            ApplyEffect(player, s, killed, amount, id);
        }
    }

    // Driver 2: restore each pool meter from the CHARACTERS table on login. The meter aura is a dedicated
    // NON-passive spell (a passive aura fails Aura::CanBeSaved and never round-trips); we re-create it here from
    // the saved value via PoolAdd, so the live stack equals the persisted meter regardless of core aura saving.
    void OnPlayerLogin(Player* player) override
    {
        if (!g_enabled || player->GetSession() == nullptr || g_poolSpendIds.empty())
            return;
        uint32 guid = player->GetGUID().GetCounter();
        if (QueryResult r = CharacterDatabase.Query(
                "SELECT pool_spell, value FROM mod_loom_echo_pool WHERE guid = {}", guid))
        {
            do
            {
                Field* f = r->Fetch();
                uint32 poolSpell = f[0].Get<uint32>();
                uint32 value     = f[1].Get<uint32>();
                if (!poolSpell || !value)
                    continue;
                // only restore meters this build still knows about (a POOL_SPEND spec references this poolSpell)
                bool known = false;
                for (uint32 id : g_poolSpendIds)
                    if (g_specs[id].poolSpell == poolSpell) { known = true; break; }
                if (!known)
                    continue;
                PoolAdd(player, poolSpell, int32(value));   // from a fresh login the aura is absent -> created at `value`
            } while (r->NextRow());
        }
    }

    void OnPlayerLogout(Player* player) override
    {
        // Driver 2: flush each live pool meter to the CHARACTERS table (on logout ONLY — never per tick).
        if (!g_poolSpendIds.empty())
        {
            uint32 guid = player->GetGUID().GetCounter();
            for (uint32 id : g_poolSpendIds)
            {
                uint32 poolSpell = g_specs[id].poolSpell;
                if (!poolSpell)
                    continue;
                uint32 value = PoolGet(player, poolSpell);
                CharacterDatabase.Execute(
                    "REPLACE INTO mod_loom_echo_pool (guid, pool_spell, value) VALUES ({}, {}, {})",
                    guid, poolSpell, value);
            }
        }

        // drop this player's resource accumulators + armed flags
        uint64 base = uint64(player->GetGUID().GetCounter()) << 32;
        for (auto it = g_spendAcc.begin(); it != g_spendAcc.end(); )
        {
            if ((it->first & 0xFFFFFFFF00000000ULL) == base) it = g_spendAcc.erase(it);
            else ++it;
        }
        for (auto it = g_armed.begin(); it != g_armed.end(); )
        {
            if ((it->first & 0xFFFFFFFF00000000ULL) == base) it = g_armed.erase(it);
            else ++it;
        }
    }
};

// ─────────────────────────────────────────────────────────────────────────────
// Driver 2 FEED: DoT/HoT ticks credited by the player FEED that player's matching pool meters. These hooks fire
// once per tick per target, so they early-out hard on g_poolSpendIds.empty() and only touch a meter the player
// actually has. The meter grows by perAmount (default 1) per qualifying tick; it is SPENT in OnPlayerSpellCast.
class LoomEchoUnitScript : public UnitScript
{
public:
    LoomEchoUnitScript() : UnitScript("LoomEchoUnitScript") {}

    // bit0: a damage-over-time tick the player dealt feeds pools with feedMask bit0 set.
    void ModifyPeriodicDamageAurasTick(Unit* /*target*/, Unit* attacker, uint32& /*damage*/, SpellInfo const* /*spellInfo*/) override
    {
        FeedFromTick(attacker, 0x1);
    }

    // bit1: a heal the player dealt (incl. HoT ticks — OnHeal fires for periodic heals too) feeds pools with bit1.
    void OnHeal(Unit* healer, Unit* /*reciever*/, uint32& /*gain*/) override
    {
        FeedFromTick(healer, 0x2);
    }

private:
    static void FeedFromTick(Unit* source, uint32 feedBit)
    {
        if (!g_enabled || g_poolSpendIds.empty() || !source)
            return;
        Player* p = source->ToPlayer();
        if (!p)
            return;
        for (uint32 id : g_poolSpendIds)
        {
            EchoSpec const& s = g_specs[id];
            if (!s.poolSpell || (s.feedMask & feedBit) == 0)
                continue;
            if (!p->GetAura(s.poolSpell))   // only feed a meter that already exists (it's created by the echo grant)
                continue;
            PoolAdd(p, s.poolSpell, s.perAmount ? int32(s.perAmount) : 1);
        }
    }
};

void AddSC_loom_echo_effects()
{
    new LoomEchoEffectsWorldScript();
    new LoomEchoPlayerScript();
    new LoomEchoUnitScript();
    RegisterSpellScript(loom_echo_effect);
}
