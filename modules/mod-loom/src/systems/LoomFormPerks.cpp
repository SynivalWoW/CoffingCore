/*
 * mod-loom — LoomFormPerks.cpp   (3 FORM-ENHANCING perks: Windsaber Mastery / Carnage Fury / Ascended Form)
 *
 * Three perks that enhance CoffingQuest's CUSTOM SHAPESHIFT FORMS (granted by the folded 4th/5th talent
 * trees — see LoomSkillTree.cpp + the toolbox DBC generators). Each rides the proven mod-loom perk-engine
 * seams — EXACTLY the LoomBespokePerks / LoomTalentPerks / LoomResourcePerks pattern: a carrier (proc or
 * pure marker, EquippedItemClass=-1) is learned onto the player by LoomPerks::ApplyPerkSpells the moment the
 * perk holds a rank (effect_spell_id -> carrier) and stripped on respec; every effect re-gates
 * LoomPerks_GetRank AND the player's active SHAPESHIFT form at fire time, so each self-heals on rank -> 0 and
 * turns OFF the instant the player leaves the form.
 *
 *   The CUSTOM FORMS (SpellShapeshiftForm.dbc + the form-enter spell that applies SPELL_AURA_MOD_SHAPESHIFT):
 *     Windsaber Form  = form 100  (display 80000), entered by spell 240001  — Druid.
 *     Carnage Form    = form 101  (display 80001), entered by spell 241001  — Druid.
 *     Ascendant Form  = form 114  (display 80021), entered by spell 227001; the timed Elemental Ascendance
 *                       ability is 227009 (RecoveryTime 180s, a duration) — Shaman.
 *   GetShapeshiftForm() returns UNIT_FIELD_BYTES_2[3] verbatim, so a custom id (100/101/114) compares cleanly.
 *
 *   WINDSABER MASTERY (9650092 -> carrier 250490, Druid, form 100) — AuraScript + PlayerScript.
 *       (1) +MOVE / +ATTACK SPEED: while in the Windsaber form a reversible self-buff (250494: MOD_INCREASE_
 *           SPEED + MOD_MELEE_RANGED_HASTE) is held at +2%/rank each (r10 = +20% / +20%). Applied on form-enter
 *           and on recompute, removed on form-leave / respec — a clean reversible grant (no compounding: we
 *           RemoveAura then AddAura and ChangeAmount to the exact per-rank total).
 *       (2) STACKING BLEED: the carrier (250490) procs on the holder's melee hits (auto + melee abilities). On
 *           each proc — ONLY while in the Windsaber form — it adds/refreshes ONE stack of the Windsaber Bleed
 *           (250491, periodic physical bleed, cap 5 stacks) on the target. Per-tick amount = 5% of the holder's
 *           Attack Power per stack. At the rank-10 CAPSTONE the bleed ticks TWICE AS FAST (period 1000->500ms)
 *           and lasts TWICE AS LONG (window 3000->6000ms); below r10 it uses the base cadence. Period + max-
 *           duration + per-tick amount are all set in C++ on apply.
 *
 *   CARNAGE FURY (9650093 -> carrier 250492, Druid, form 101) — AuraScript + PlayerScript.
 *       (1) +BLEED DAMAGE: while in the Carnage form a reversible self-buff (the same 250494 vehicle is NOT
 *           reused; Carnage uses a dedicated reversible MOD_DAMAGE_PERCENT_DONE on the PHYSICAL school via the
 *           core stat API, the home of Rip/Rake/Rend bleeds) grants +1.5%/rank (r10 = +15%). Reversible: we
 *           track the exact applied pct per player and reverse it before each re-apply.
 *       (2) MISSING-HP RAGE MULTIPLIER: the carrier (250492) procs on the holder's melee hits. On each proc —
 *           ONLY while in the Carnage form — we read the natural rage the swing produced and grant BONUS rage =
 *           naturalRage * missingHpFraction, i.e. up to +100% rage (rage generation "doubles" as health drops
 *           to zero — "doubles per 10% HP lost" realised as a continuous missing-HP curve). Because the core's
 *           RewardRage has no module hook, we recompute the swing's rage from the damage dealt + weapon speed
 *           (the same formula Unit::RewardRage uses) and ModifyPower(POWER_RAGE, +bonus).
 *
 *   ASCENDED FORM (9650087 -> marker 250493, Shaman, form 114) — PURE MARKER + SpellScript on 227009.
 *       The marker carries NO proc; the logic keys on LoomPerks_GetRank. At the rank-10 CAPSTONE the Ascendant
 *       Form loses its DURATION and COOLDOWN:
 *         - a SpellScript on the Elemental Ascendance ability (227009) zeroes its cooldown after cast for a
 *           rank-10 holder (so it can be re-cast at will), and
 *         - on cast / form-enter the form aura (227001) and the 227009 buff have their duration set to infinite
 *           for a rank-10 holder, so the Shaman stays ascended indefinitely.
 *       The form (114) is ALREADY a real SpellShapeshiftForm.dbc shapeshift (display 80021) with a buff icon +
 *       tooltip, so it already appears on the shapeshift bar — this capstone only lifts the time/CD gates. Ranks
 *       1-9 (cooldown-reduce + duration-extend) ride the panel/tooltip curve and the same SpellScript scaling.
 *
 * Registered AddSC_loom_form_perks() in loader.cpp. Recompute hooks (the reversible move/attack-speed + bleed-
 * damage ledgers) are chained from LoomFormPerks_Recompute, called by LoomPerkEffects_Recompute on the existing
 * login/equip/rank-up/respec seam. Carriers + payloads authored in mod_loom_perk_form_world.sql (generated by
 * gen_perk_form_carriers.py), EquippedItemClass=-1.
 */
#include "Config.h"
#include "Log.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "SharedDefines.h"
#include "Spell.h"
#include "SpellAuraDefines.h"
#include "SpellAuraEffects.h"
#include "SpellAuras.h"
#include "SpellInfo.h"
#include "SpellMgr.h"
#include "SpellScript.h"
#include "Unit.h"
#include "World.h"

#include <algorithm>
#include <set>
#include <unordered_map>

// Exported by LoomPerks.cpp — the account's live rank for a perk (cached, no DB hit).
uint8 LoomPerks_GetRank(Player const* player, uint32 perkId);

namespace
{
    // ── catalog perk ids ──────────────────────────────────────────────────────────
    constexpr uint32 PERK_WINDSABER = 9650092;   // Druid: Windsaber Mastery (form 100)
    constexpr uint32 PERK_CARNAGE   = 9650093;   // Druid: Carnage Fury      (form 101)
    constexpr uint32 PERK_ASCENDED  = 9650087;   // Shaman: Ascended Form    (form 114)

    // ── custom carriers / payloads (mod_loom_perk_form_world.sql, EquippedItemClass=-1) ──
    // The proc carriers 250490 (Windsaber) / 250492 (Carnage) bind their AuraScripts via spell_script_names; the
    // AuraScript reads GetUnitOwner(), so no carrier-id constant is needed in C++. The payloads below ARE used.
    constexpr uint32 SPELL_WINDSABER_BLEED   = 250491;   // periodic physical bleed, stacks 5
    constexpr uint32 SPELL_WINDSABER_SPEED   = 250494;   // self-buff MOD_INCREASE_SPEED + MOD_MELEE_RANGED_HASTE
    constexpr uint32 SPELL_CARNAGE_DMG       = 250495;   // self-buff MOD_DAMAGE_PERCENT_DONE (physical) = +bleed dmg
    // 250493 = Ascended Form pure marker (no spell-id constant needed — logic keys purely on LoomPerks_GetRank)

    // ── the custom FORM ids + their form-enter / ability spells (toolbox DBC generators) ──
    constexpr uint8  FORM_WINDSABER = 100;
    constexpr uint8  FORM_CARNAGE   = 101;
    constexpr uint8  FORM_ASCENDANT = 114;
    constexpr uint32 SPELL_ASCEND_FORM_ENTER = 227001;   // applies MOD_SHAPESHIFT misc=114 (the form)
    constexpr uint32 SPELL_ELEMENTAL_ASCEND  = 227009;   // the timed Elemental Ascendance ability (CD + duration)

    // ── config (Loom.Perks.Form.*) ──────────────────────────────────────────────────
    bool   g_enabled = true;

    // Windsaber
    int32  g_wsSpeedPctPerRank   = 2;        // +% move AND +% attack speed per rank (r10 = +20%)
    int32  g_wsBleedApPctPerStk  = 5;        // bleed per-tick = this% of AP per stack
    uint32 g_wsBleedMaxStacks    = 5;
    uint32 g_wsBleedBaseWindowMs = 3000;     // base bleed window (ms)
    uint32 g_wsBleedBasePeriodMs = 1000;     // base tick period (ms)

    // Carnage
    int32  g_cfBleedPctPerRank   = 15;       // PERMILLE x10: +1.5% bleed-damage-done per rank (r10 = +15%)
    float  g_cfRageMaxMult       = 1.0f;     // bonus rage = naturalRage * missingHpFraction * this (1.0 = up to +100%)

    // Per-player re-entry guard so the Carnage rage-bonus / Windsaber bleed can never recursively self-proc.
    std::set<uint32> g_reentry;

    bool IsDruid(Player* p) { return p && p->getClass() == CLASS_DRUID; }
    bool IsShaman(Player* p){ return p && p->getClass() == CLASS_SHAMAN; }

    uint8 ActiveForm(Player* p) { return p ? uint8(p->GetShapeshiftForm()) : uint8(0); }

    // ════════════════════════════════════════════════════════════════════════════
    //  WINDSABER MASTERY — reversible speed buff (form-gated) + stacking bleed proc
    // ════════════════════════════════════════════════════════════════════════════
    // Apply / refresh / remove the Windsaber speed self-buff to match (rank, form-active). Reversible: removed
    // when not in form or rank 0; re-applied with the exact per-rank amount otherwise.
    void RecomputeWindsaberSpeed(Player* player)
    {
        if (!player)
            return;
        uint8 const rank = (g_enabled && IsDruid(player)) ? LoomPerks_GetRank(player, PERK_WINDSABER) : 0;
        bool const inForm = ActiveForm(player) == FORM_WINDSABER;

        if (!rank || !inForm)
        {
            if (player->HasAura(SPELL_WINDSABER_SPEED))
                player->RemoveAurasDueToSpell(SPELL_WINDSABER_SPEED);
            return;
        }

        int32 const pct = g_wsSpeedPctPerRank * int32(rank);   // +2%/rank
        // Fresh re-apply so the base is the DBC value (0), not a prior ChangeAmount (no rank^2 compounding).
        player->RemoveAurasDueToSpell(SPELL_WINDSABER_SPEED);
        if (Aura* a = player->AddAura(SPELL_WINDSABER_SPEED, player))
        {
            if (AuraEffect* e = a->GetEffect(EFFECT_0))   // MOD_INCREASE_SPEED (movement)
                e->ChangeAmount(pct);
            if (AuraEffect* e = a->GetEffect(EFFECT_1))   // MOD_MELEE_RANGED_HASTE (attack speed)
                e->ChangeAmount(pct);
        }
    }

    class loom_perk_windsaber : public AuraScript
    {
        PrepareAuraScript(loom_perk_windsaber);

        bool CheckProc(ProcEventInfo& eventInfo)
        {
            if (!g_enabled)
                return false;
            Unit* owner = GetUnitOwner();
            Player* p = owner ? owner->ToPlayer() : nullptr;
            if (!p || !IsDruid(p))
                return false;
            if (g_reentry.count(p->GetGUID().GetCounter()))
                return false;
            if (ActiveForm(p) != FORM_WINDSABER)            // only while in the Windsaber form
                return false;
            if (!LoomPerks_GetRank(p, PERK_WINDSABER))
                return false;
            Unit* victim = eventInfo.GetActionTarget();
            return victim && victim != p && victim->IsAlive() && p->IsValidAttackTarget(victim);
        }

        void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& eventInfo)
        {
            PreventDefaultAction();
            Unit* owner = GetUnitOwner();
            Player* p = owner ? owner->ToPlayer() : nullptr;
            if (!p || !IsDruid(p) || ActiveForm(p) != FORM_WINDSABER)
                return;
            uint8 const rank = LoomPerks_GetRank(p, PERK_WINDSABER);
            if (!rank)
                return;
            Unit* victim = eventInfo.GetActionTarget();
            if (!victim || victim == p || !victim->IsAlive() || !p->IsValidAttackTarget(victim))
                return;

            bool const capstone = rank >= 10;
            uint32 const periodMs = capstone ? (g_wsBleedBasePeriodMs / 2) : g_wsBleedBasePeriodMs;   // tick x2 fast
            uint32 const windowMs = capstone ? (g_wsBleedBaseWindowMs * 2) : g_wsBleedBaseWindowMs;   // last x2 long

            uint32 const gc = p->GetGUID().GetCounter();
            g_reentry.insert(gc);   // the bleed's periodic damage must not re-fire the melee carrier

            // Add / refresh ONE stack of our bleed (our own instance only).
            Aura* a = victim->GetAura(SPELL_WINDSABER_BLEED, p->GetGUID());
            if (!a)
                a = p->AddAura(SPELL_WINDSABER_BLEED, victim);
            if (a)
            {
                uint32 const cur  = a->GetStackAmount();
                uint32 const next = std::min<uint32>(cur + 1, g_wsBleedMaxStacks);
                if (next != cur)
                    a->SetStackAmount(uint8(next));

                // Per-tick amount = (BleedApPctPerStack% of AP) * CURRENT STACK COUNT, multiplied HERE in C++.
                // The engine's normal amount*=GetStackAmount() is BYPASSED because ChangeAmount overwrites
                // m_amount AFTER SetStackAmount's recalc (and 250491's DBC EffectBasePoints = 0, so that recalc
                // yields 0 anyway). next is the post-proc stack count (also correct at the 5-stack cap, where
                // SetStackAmount is skipped). So 1..5 stacks -> 5/10/15/20/25% AP per tick.
                float const ap = p->GetTotalAttackPowerValue(BASE_ATTACK);
                int32 const perTick = int32(ap * (float(g_wsBleedApPctPerStk) / 100.0f)) * int32(next);
                if (AuraEffect* e = a->GetEffect(EFFECT_0))
                {
                    e->ChangeAmount(perTick);
                    e->SetPeriodicTimer(int32(periodMs));   // reset the timer to the (capstone-)scaled cadence
                }
                a->SetMaxDuration(int32(windowMs));
                a->SetDuration(int32(windowMs));            // refresh the window each application
            }

            g_reentry.erase(gc);
        }

        void Register() override
        {
            DoCheckProc += AuraCheckProcFn(loom_perk_windsaber::CheckProc);
            OnEffectProc += AuraEffectProcFn(loom_perk_windsaber::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
        }
    };

    // ════════════════════════════════════════════════════════════════════════════
    //  CARNAGE FURY — reversible +bleed-damage (form-gated) + missing-HP rage multiplier proc
    // ════════════════════════════════════════════════════════════════════════════
    // Apply / refresh / remove the Carnage bleed-damage self-buff (250495: MOD_DAMAGE_PERCENT_DONE physical) to
    // match (rank, form-active). Reversible via RemoveAura + AddAura + ChangeAmount to the exact per-rank total —
    // the same clean granted-aura mechanism as the Windsaber speed buff (the core recomputes the % from the aura).
    void RecomputeCarnageBleed(Player* player)
    {
        if (!player)
            return;
        uint8 const rank = (g_enabled && IsDruid(player)) ? LoomPerks_GetRank(player, PERK_CARNAGE) : 0;
        bool const inForm = ActiveForm(player) == FORM_CARNAGE;

        if (!rank || !inForm)
        {
            if (player->HasAura(SPELL_CARNAGE_DMG))
                player->RemoveAurasDueToSpell(SPELL_CARNAGE_DMG);
            return;
        }

        // PERMILLE x10 -> percent: 15 (per rank) * rank / 10 = +1.5%/rank (r10 = +15%).
        int32 const pct = (g_cfBleedPctPerRank * int32(rank)) / 10;
        player->RemoveAurasDueToSpell(SPELL_CARNAGE_DMG);   // fresh -> no rank^2 compounding
        if (Aura* a = player->AddAura(SPELL_CARNAGE_DMG, player))
            if (AuraEffect* e = a->GetEffect(EFFECT_0))     // MOD_DAMAGE_PERCENT_DONE (physical, misc=1)
                e->ChangeAmount(pct);
    }

    class loom_perk_carnage : public AuraScript
    {
        PrepareAuraScript(loom_perk_carnage);

        bool CheckProc(ProcEventInfo& eventInfo)
        {
            if (!g_enabled)
                return false;
            Unit* owner = GetUnitOwner();
            Player* p = owner ? owner->ToPlayer() : nullptr;
            if (!p || !IsDruid(p))
                return false;
            if (g_reentry.count(p->GetGUID().GetCounter()))
                return false;
            if (ActiveForm(p) != FORM_CARNAGE)              // only while in the Carnage form
                return false;
            if (!LoomPerks_GetRank(p, PERK_CARNAGE))
                return false;
            Unit* victim = eventInfo.GetActionTarget();
            return victim && victim != p && victim->IsAlive();
        }

        void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& eventInfo)
        {
            PreventDefaultAction();
            Unit* owner = GetUnitOwner();
            Player* p = owner ? owner->ToPlayer() : nullptr;
            if (!p || !IsDruid(p) || ActiveForm(p) != FORM_CARNAGE)
                return;
            if (!LoomPerks_GetRank(p, PERK_CARNAGE))
                return;

            // Missing-HP fraction in [0,1]: 0 at full HP, ~1 near death. "Rage doubles as health is lost."
            uint32 const maxHp = p->GetMaxHealth();
            if (!maxHp)
                return;
            float const missingFrac = std::clamp(1.0f - float(p->GetHealth()) / float(maxHp), 0.0f, 1.0f);
            if (missingFrac <= 0.0f)
                return;

            // Estimate the rage the core just awarded for this swing and grant the MISSING-HP SHARE of it as bonus
            // (so it stays in lockstep with the real award — we never invent rage out of nothing). This mirrors the
            // attacker branch of Unit::RewardRage(damage, ...): rageFromDamageDealt = damage / rageconversion * 7.5,
            // rageconversion = 0.0091107836*L^2 + 3.225598133*L + 4.2652911 (+13.27 per level above 70). We omit the
            // weaponSpeedHitFactor average + the 2x clamp (we only need the dominant damage term for a proportional
            // bonus). POWER_RAGE is stored x10 internally (10 = 1 rage point). Rate-scaled to match the core.
            uint32 dmg = 0;
            if (DamageInfo* di = eventInfo.GetDamageInfo())
                dmg = di->GetDamage();
            if (!dmg)
                return;

            float const lvl = float(p->GetLevel());
            float rageconversion = (0.0091107836f * lvl * lvl) + (3.225598133f * lvl) + 4.2652911f;
            if (p->GetLevel() > 70)
                rageconversion += 13.27f * (lvl - 70.0f);
            if (rageconversion <= 0.0f)
                return;

            float const baseRage = (float(dmg) / rageconversion) * 7.5f
                                   * sWorld->getRate(RATE_POWER_RAGE_INCOME);   // rage points the core ~awarded
            int32 const bonusRagePts = int32(baseRage * missingFrac * g_cfRageMaxMult);
            if (bonusRagePts <= 0)
                return;

            uint32 const gc = p->GetGUID().GetCounter();
            g_reentry.insert(gc);
            p->ModifyPower(POWER_RAGE, bonusRagePts * 10);   // internal rage is x10
            g_reentry.erase(gc);
        }

        void Register() override
        {
            DoCheckProc += AuraCheckProcFn(loom_perk_carnage::CheckProc);
            OnEffectProc += AuraEffectProcFn(loom_perk_carnage::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
        }
    };

    // ════════════════════════════════════════════════════════════════════════════
    //  ASCENDED FORM — r10 capstone: remove Ascendant Form duration + cooldown (Shaman)
    // ════════════════════════════════════════════════════════════════════════════
    // SpellScript on Elemental Ascendance (227009): after a rank-10 holder casts it, zero its cooldown so it can
    // be re-entered at will, and make the form/ability auras infinite so the Shaman stays ascended. Ranks 1-9
    // shave a fraction of the cooldown (panel/tooltip curve).
    class loom_spell_ascended_form : public SpellScript
    {
        PrepareSpellScript(loom_spell_ascended_form);

        void HandleAfterCast()
        {
            Unit* caster = GetCaster();
            Player* p = caster ? caster->ToPlayer() : nullptr;
            if (!g_enabled || !p || !IsShaman(p))
                return;
            uint8 const rank = LoomPerks_GetRank(p, PERK_ASCENDED);
            if (!rank)
                return;

            if (rank >= 10)
            {
                // CAPSTONE: no cooldown — wipe it so Elemental Ascendance / the Ascendant Form can be held forever.
                p->RemoveSpellCooldown(SPELL_ELEMENTAL_ASCEND, true);
                // Make the active form / ability auras infinite for the holder.
                for (uint32 sid : { SPELL_ELEMENTAL_ASCEND, SPELL_ASCEND_FORM_ENTER })
                    if (Aura* a = p->GetAura(sid))
                    {
                        a->SetMaxDuration(-1);
                        a->SetDuration(-1);
                    }
            }
            else
            {
                // Ranks 1-9: reduce the remaining cooldown by 10% per rank (toward, but not reaching, removal).
                uint32 const cd = p->GetSpellCooldownDelay(SPELL_ELEMENTAL_ASCEND);
                int32 const reduce = int32(float(cd) * (0.10f * float(rank)));
                if (cd > 0 && reduce > 0)
                    p->ModifySpellCooldown(SPELL_ELEMENTAL_ASCEND, -reduce);
                // ...and extend the form/ability duration by 20% per rank.
                for (uint32 sid : { SPELL_ELEMENTAL_ASCEND, SPELL_ASCEND_FORM_ENTER })
                    if (Aura* a = p->GetAura(sid))
                        if (int32 const dur = a->GetMaxDuration(); dur > 0)
                        {
                            int32 const ext = dur + int32(float(dur) * 0.20f * float(rank));
                            a->SetMaxDuration(ext);
                            a->SetDuration(ext);
                        }
            }
        }

        void Register() override
        {
            AfterCast += SpellCastFn(loom_spell_ascended_form::HandleAfterCast);
        }
    };

    // ════════════════════════════════════════════════════════════════════════════
    //  Shared PlayerScript — drive the reversible ledgers on form change / update / logout
    // ════════════════════════════════════════════════════════════════════════════
    class LoomFormPerksPlayerScript : public PlayerScript
    {
    public:
        LoomFormPerksPlayerScript() : PlayerScript("LoomFormPerksPlayerScript") {}

        // Track the last-seen form so we re-run the reversible grants exactly when the player enters/leaves a
        // custom form (cheap: only when the byte actually changes).
        std::unordered_map<uint32, uint8> m_lastForm;

        void OnPlayerUpdate(Player* player, uint32 /*p_time*/) override
        {
            if (!player)
                return;
            uint32 const gc = player->GetGUID().GetCounter();
            uint8 const cur = ActiveForm(player);
            auto it = m_lastForm.find(gc);
            if (it != m_lastForm.end() && it->second == cur)
                return;   // no form change -> nothing to recompute
            m_lastForm[gc] = cur;

            // A form transition can flip either perk on/off — recompute both reversible grants.
            RecomputeWindsaberSpeed(player);
            RecomputeCarnageBleed(player);
        }

        void OnPlayerLogout(Player* player) override
        {
            if (!player)
                return;
            uint32 const gc = player->GetGUID().GetCounter();
            // The reversible Carnage/Windsaber grants live on granted auras that die with the Player object — no
            // manual stat teardown needed; just clear our per-player bookkeeping.
            m_lastForm.erase(gc);
            g_reentry.erase(gc);
        }
    };

    // ── config ──────────────────────────────────────────────────────────────────────
    class LoomFormPerksWorldScript : public WorldScript
    {
    public:
        LoomFormPerksWorldScript() : WorldScript("LoomFormPerksWorldScript") {}

        void OnBeforeConfigLoad(bool /*reload*/) override
        {
            g_enabled = sConfigMgr->GetOption<bool>("Loom.Perks.Enable", true) &&
                        sConfigMgr->GetOption<bool>("Loom.Enable", true);

            g_wsSpeedPctPerRank   = sConfigMgr->GetOption<int32>("Loom.Perks.Windsaber.SpeedPctPerRank", 2);
            g_wsBleedApPctPerStk  = sConfigMgr->GetOption<int32>("Loom.Perks.Windsaber.BleedApPctPerStack", 5);
            g_wsBleedMaxStacks    = sConfigMgr->GetOption<uint32>("Loom.Perks.Windsaber.BleedMaxStacks", 5);
            g_wsBleedBaseWindowMs = sConfigMgr->GetOption<uint32>("Loom.Perks.Windsaber.BleedBaseWindowMs", 3000);
            g_wsBleedBasePeriodMs = sConfigMgr->GetOption<uint32>("Loom.Perks.Windsaber.BleedBasePeriodMs", 1000);

            g_cfBleedPctPerRank   = sConfigMgr->GetOption<int32>("Loom.Perks.Carnage.BleedPctPermillePerRank", 15);
            g_cfRageMaxMult       = sConfigMgr->GetOption<float>("Loom.Perks.Carnage.RageMissingHpMult", 1.0f);
        }
    };
}

// ── exports ─────────────────────────────────────────────────────────────────────────
// Chained from LoomPerkEffects_Recompute (login/equip/rank-up/respec seam) so the reversible Windsaber speed +
// Carnage bleed-damage grants re-scale on rank-up and tear down on respec, exactly like Armor Mastery / Hunter.
void LoomFormPerks_Recompute(Player* player)
{
    RecomputeWindsaberSpeed(player);
    RecomputeCarnageBleed(player);
}

void AddSC_loom_form_perks()
{
    new LoomFormPerksWorldScript();
    new LoomFormPerksPlayerScript();
    RegisterSpellScript(loom_perk_windsaber);
    RegisterSpellScript(loom_perk_carnage);
    RegisterSpellScript(loom_spell_ascended_form);
}
