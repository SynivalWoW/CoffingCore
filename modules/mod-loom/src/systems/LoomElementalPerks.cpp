/*
 * mod-loom — LoomElementalPerks.cpp   (3 bespoke perks: Elemental Conflux / Tidewarden Within / Beacon of the Vigil)
 *
 * Three perks that adapt EXISTING WoW 3.3.5a mechanics (Lightning Overload, Maelstrom Weapon / Clearcasting,
 * Beacon of Light) into the proven mod-loom perk-engine seams — EXACTLY the LoomBespokePerks / LoomResourcePerks
 * pattern: a passive proc/marker carrier (EquippedItemClass=-1) learned by LoomPerks::ApplyPerkSpells the moment
 * the perk holds a rank (effect_spell_id -> carrier) and stripped on respec, plus reversible aura/ledger state
 * re-applied on the LoomElementalPerks_Recompute seam (chained from LoomPerkEffects_Recompute).
 *
 *   ELEMENTAL CONFLUX  (9650085 -> carrier 250470) — Shaman.
 *       (A) +1.5% PER RANK (cap +15% at r10) FIRE+FROST+NATURE spell damage. Delivered as the carrier's
 *           EFFECT_0 = SPELL_AURA_MOD_DAMAGE_PERCENT_DONE (=79), EffectMiscValue = the Fire|Frost|Nature school
 *           mask (0x4|0x10|0x8 = 28). The base DBC amount is +1; LoomPerks::ApplyPerkSpells' legacy base*rank
 *           path alone would give only +10% at r10, so RecomputeConflux OVERRIDES the effect amount (ChangeAmount)
 *           to the EXACT +round(1.5*rank)% so r10 = +15% (mirrors RecomputeSoulCost). Reversible: rank 0 ->
 *           ApplyPerkSpells strips the carrier, nothing to undo.
 *       (B) OVERLOAD enhancement (the Lightning Overload mechanic, stock spell_sha_lightning_overload -30675 +
 *           clones 45284 LB / 45297 CL). The carrier's EFFECT_1 is a DUMMY proc bound to loom_perk_conflux_overload.
 *           On the shaman's Lightning Bolt / Chain Lightning hit it casts the matching Overload clone at HALF
 *           damage (the exact stock formula) — so the perk grants Overload to ANY shaman holding it, talent or
 *           not. At RANK 10 only: the proc is GUARANTEED (stock CL is 33%, LB always; the perk forces 100% for
 *           BOTH) and the Overload itself has a 25% chance to CHAIN (fire a second Overload off itself), bounded
 *           by a per-player re-entry guard so the chain is finite. Below r10 the proc mirrors stock rates so the
 *           perk is a strict, scaling upgrade.
 *       (C) RANK 10 only — Chain Lightning loses its per-jump damage FALLOFF and its COOLDOWN for the holder.
 *           Falloff: LoomConfluxUnitScript::ModifySpellDamageTaken divides the CL hit back UP by the spell's
 *           EffectDamageMultiplier^(jump-1) so every jump deals full damage. Cooldown: loom_perk_conflux_cd
 *           PlayerScript clears the CL cooldown the instant it is set (rank-10 holder only).
 *
 *   TIDEWARDEN WITHIN  (9630014 -> carrier 250472) — Shaman.
 *       Maelstrom-Weapon-style engine (the Enhancement buff 53817 whose stacks reduce the next spell's cast time,
 *       5 stacks = instant). The carrier is a melee-hit DUMMY proc bound to loom_perk_tidewarden: each qualifying
 *       melee hit has a rank-scaled chance (10% PER RANK, cap 100% at r10) to add ONE stack of Tidewarden
 *       (250473), a 5-stack 20s self-buff. Each stack reduces the next spell cast time by 20% (the C++ sets the
 *       cast-time effect TOTAL to -20%*stacks via ChangeAmount), so 5 stacks = -100% = an INSTANT next cast —
 *       exactly Maelstrom Weapon. loom_perk_tidewarden_consume (PlayerScript) consumes the FULL stack after one
 *       real cast-time spell (Maelstrom is consumed on cast), mirroring loom_perk_surge_instant. INTERPRETATION
 *       FLAGGED in the return.
 *
 *   BEACON OF THE VIGIL (9630011 -> carrier 250474) — Paladin (class_mask 2; mirrors Beacon of Light 53563).
 *       A heal REDIRECT. The carrier is a PURE marker (no proc/script). LoomBeaconUnitScript::OnHeal, on a heal
 *       the rank-10... no: on ANY heal done by a Beacon-of-the-Vigil holder to a NON-beacon target, duplicates a
 *       rank-scaled % (4% PER RANK, cap 40% at r10) of that heal onto the holder's BEACON target via a direct
 *       Unit::DealHeal (recursion-guarded). The beacon target is chosen EXACTLY like stock Beacon of Light: the
 *       holder marks a beacon by casting Beacon of Light (53563) on an ally — that ally carries the 53563 aura;
 *       we read the unit the holder applied 53563 to. If the holder has no live Beacon-of-Light target, the perk
 *       does nothing (no auto-target — matches stock). INTERPRETATION FLAGGED in the return.
 *
 * Registered AddSC_loom_elemental_perks() in loader.cpp. Carriers + payloads authored in
 * mod_loom_perk_elemental_world.sql, EquippedItemClass=-1.
 */
#include "Config.h"
#include "Log.h"
#include "ObjectAccessor.h"
#include "Player.h"
#include "Random.h"
#include "ScriptMgr.h"
#include "Spell.h"
#include "SpellAuraDefines.h"
#include "SpellAuraEffects.h"
#include "SpellAuras.h"
#include "SpellInfo.h"
#include "SpellMgr.h"
#include "SpellScript.h"
#include "Unit.h"

#include <algorithm>
#include <cmath>
#include <set>
#include <unordered_map>

// Exported by LoomPerks.cpp — the account's live rank for a perk (cached, no DB hit).
uint8 LoomPerks_GetRank(Player const* player, uint32 perkId);

namespace
{
    // ── catalog perk ids (class read from perks_catalog.json) ──────────────────────
    constexpr uint32 PERK_CONFLUX    = 9650085;   // Shaman  (class_mask 64)
    constexpr uint32 PERK_TIDEWARDEN = 9630014;   // Shaman  (class_mask 64)
    constexpr uint32 PERK_BEACON     = 9630011;   // Paladin (class_mask 2)

    // ── custom carriers (authored in mod_loom_perk_elemental_world.sql, EquippedItemClass=-1) ──
    constexpr uint32 SPELL_CONFLUX_CARRIER    = 250470;   // EFFECT_0 = +%FFN dmg aura, EFFECT_1 = DUMMY overload proc
    // The Tidewarden + Beacon carriers are bound to their scripts / learned purely via SQL (effect_spell_id ->
    // carrier, spell_script_names); C++ never references them by id, so they are documented here as maybe_unused.
    [[maybe_unused]] constexpr uint32 SPELL_TIDEWARDEN_CARRIER = 250472;   // melee-hit DUMMY proc -> Tidewarden buff
    [[maybe_unused]] constexpr uint32 SPELL_BEACON_CARRIER     = 250474;   // pure marker (heal-redirect is in C++)

    // ── custom payload spells ──────────────────────────────────────────────────────
    constexpr uint32 SPELL_TIDEWARDEN_BUFF = 250473;   // 5-stack 20s cast-time-reduction self-buff (Maelstrom-style)
    constexpr uint32 SPELL_BEACON_HEAL     = 250475;   // the duplicate heal landed on the beacon target

    // ── stock shaman spells we adapt ────────────────────────────────────────────────
    constexpr uint32 SPELL_OVERLOAD_LB = 45284;   // Lightning Bolt Overload clone (stock)
    constexpr uint32 SPELL_OVERLOAD_CL = 45297;   // Chain Lightning Overload clone (stock)
    constexpr uint32 SPELL_BEACON_OF_LIGHT = 53563;   // stock Beacon of Light (marks the beacon target)

    // Fire|Frost|Nature school mask (SPELL_SCHOOL_MASK_FIRE 0x4 | _FROST 0x10 | _NATURE 0x8 = 28).
    constexpr uint32 FFN_SCHOOL_MASK = 28;

    // ── config (Loom.Perks.Elemental.*) ─────────────────────────────────────────────
    bool  g_enabled               = true;
    float g_confluxDmgPctPerRank  = 1.5f;    // +% FFN spell damage per rank (cap +15% at r10)
    int32 g_confluxChainPct       = 25;      // r10: % chance the Overload chains off itself
    float g_tideStackChancePerRank = 10.0f;  // % chance per melee hit to add a stack, PER RANK (cap 100% at r10)
    int32 g_tideStackReductionPct = 20;      // each stack reduces next cast time by this % (5 stacks = -100%)
    uint32 g_tideMaxStacks        = 5;
    float g_beaconPctPerRank      = 4.0f;    // % of healing redirected to the beacon target, per rank (cap 40%)

    bool IsShaman(Player const* p)  { return p && p->getClass() == CLASS_SHAMAN; }
    bool IsPaladin(Player const* p) { return p && p->getClass() == CLASS_PALADIN; }

    // Per-player re-entry guards (GUID counter). Overload chain: the chained Overload's own damage could re-fire
    // the carrier's spell-done proc; the beacon redirect: the duplicate DealHeal re-enters OnHeal. Both mirror the
    // proven LoomBespokePerks g_tgReentry pattern so a chain/redirect is always finite.
    std::set<uint32> g_overloadReentry;
    std::set<uint32> g_beaconReentry;

    // ════════════════════════════════════════════════════════════════════════════
    //  ELEMENTAL CONFLUX (A) — exact +%FFN spell damage override (reversible via ApplyPerkSpells)
    // ════════════════════════════════════════════════════════════════════════════
    // The carrier EFFECT_0 (MOD_DAMAGE_PERCENT_DONE, FFN mask) is owned by ApplyPerkSpells; here we just override
    // its amount to the EXACT +round(1.5*rank)% (the integer base*rank path alone gives only +10% at r10).
    void RecomputeConflux(Player* player)
    {
        if (!player || !g_enabled || !IsShaman(player))
            return;
        uint8 const rank = LoomPerks_GetRank(player, PERK_CONFLUX);
        if (!rank)
            return;
        if (Aura* a = player->GetAura(SPELL_CONFLUX_CARRIER))
        {
            int32 const exact = int32(g_confluxDmgPctPerRank * float(rank) + 0.5f);   // +round(1.5*rank)
            if (AuraEffect* e = a->GetEffect(EFFECT_0))
                e->ChangeAmount(exact);
        }
    }

    // ════════════════════════════════════════════════════════════════════════════
    //  ELEMENTAL CONFLUX (B) — Overload proc (adapts spell_sha_lightning_overload)
    // ════════════════════════════════════════════════════════════════════════════
    // Cast the Overload clone for `procSpell` (LB or CL) at half damage, exactly the stock formula
    // (SpellAuraEffects spell_sha_lightning_overload::HandleProc). Used for the initial proc AND the r10 chain.
    void CastOverload(Player* p, SpellInfo const* procSpell, Unit* target, DamageInfo* dmg, bool crit)
    {
        if (!p || !procSpell || !target || !dmg)
            return;
        uint32 const overload = (procSpell->SpellFamilyFlags[0] & 0x2) ? SPELL_OVERLOAD_CL : SPELL_OVERLOAD_LB;
        int32 damage = dmg->GetDamage();
        if (crit)
            damage /= 2;     // stock: half for crits
        damage /= 2;         // stock: half overall
        if (damage <= 0)
            return;
        p->CastCustomSpell(overload, SPELLVALUE_BASE_POINT0, damage, target, true);
    }

    class loom_perk_conflux_overload : public AuraScript
    {
        PrepareAuraScript(loom_perk_conflux_overload);

        bool CheckProc(ProcEventInfo& eventInfo)
        {
            if (!g_enabled)
                return false;
            Unit* owner = GetUnitOwner();
            Player* p = owner ? owner->ToPlayer() : nullptr;
            if (!p || !IsShaman(p))
                return false;
            if (g_overloadReentry.count(p->GetGUID().GetCounter()))   // a chained Overload re-fired us — no nested chain
                return false;
            uint8 const rank = LoomPerks_GetRank(p, PERK_CONFLUX);
            if (!rank)
                return false;
            SpellInfo const* procSpell = eventInfo.GetSpellInfo();
            if (!procSpell || !eventInfo.GetActionTarget())
                return false;
            // Lightning Bolt (flag 0x1) or Chain Lightning (flag 0x2), SPELLFAMILY_SHAMAN — the stock predicate.
            if (procSpell->SpellFamilyName != SPELLFAMILY_SHAMAN || (procSpell->SpellFamilyFlags[0] & 0x3) == 0)
                return false;
            if (!eventInfo.GetDamageInfo())
                return false;
            // r10: GUARANTEED proc for BOTH LB and CL. Below r10: mirror stock (LB always, CL 33%) so the perk is
            // a strict scaling upgrade that culminates in the 100% capstone.
            if (rank >= 10)
                return true;
            if (procSpell->SpellFamilyFlags[0] & 0x2)   // Chain Lightning
                return roll_chance_i(33);
            return true;                                 // Lightning Bolt
        }

        void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& eventInfo)
        {
            PreventDefaultAction();
            Unit* owner = GetUnitOwner();
            Player* p = owner ? owner->ToPlayer() : nullptr;
            if (!p || !IsShaman(p))
                return;
            uint8 const rank = LoomPerks_GetRank(p, PERK_CONFLUX);
            if (!rank)
                return;
            SpellInfo const* procSpell = eventInfo.GetSpellInfo();
            Unit* target = eventInfo.GetActionTarget();
            DamageInfo* dmg = eventInfo.GetDamageInfo();
            if (!procSpell || !target || !dmg)
                return;
            bool const crit = (eventInfo.GetHitMask() & PROC_EX_CRITICAL_HIT) != 0;

            uint32 const gc = p->GetGUID().GetCounter();
            g_overloadReentry.insert(gc);   // bound any self-chain (the Overload's own damage won't re-proc us)
            CastOverload(p, procSpell, target, dmg, crit);
            // r10 capstone: 25% chance the Overload CHAINS — fire a second Overload off itself.
            if (rank >= 10 && roll_chance_i(g_confluxChainPct))
                CastOverload(p, procSpell, target, dmg, crit);
            g_overloadReentry.erase(gc);
        }

        void Register() override
        {
            DoCheckProc += AuraCheckProcFn(loom_perk_conflux_overload::CheckProc);
            // carrier EFFECT_1 is the DUMMY proc effect (EFFECT_0 is the +%FFN damage aura).
            OnEffectProc += AuraEffectProcFn(loom_perk_conflux_overload::HandleProc, EFFECT_1, SPELL_AURA_DUMMY);
        }
    };

    // ════════════════════════════════════════════════════════════════════════════
    //  ELEMENTAL CONFLUX (C) — Chain Lightning: remove jump falloff + cooldown (rank 10 only)
    // ════════════════════════════════════════════════════════════════════════════
    bool IsChainLightning(SpellInfo const* si)
    {
        return si && si->SpellFamilyName == SPELLFAMILY_SHAMAN && (si->SpellFamilyFlags[0] & 0x2);
    }

    // Per-cast Chain Lightning bookkeeping for the falloff-removal hook: the holder's CURRENT CL cast's FIRST
    // (explicit) target + a per-target jump counter. AC seeds m_damageMultipliers[k]=1 for the first target and
    // applies EffectDamageMultiplier^(jump) only to subsequent jumps, so to deliver FULL damage on every jump we
    // must multiply the Nth jump's incoming damage back up by mult^N. We track the jump index per holder so each
    // secondary target is corrected EXACTLY (not an approximation). Keyed by holder guid counter; reset on each new
    // CL cast (recorded in LoomConfluxCooldownScript::OnPlayerSpellCast).
    struct ClCast { ObjectGuid firstTarget; uint32 jump = 0; };
    std::unordered_map<uint32, ClCast> g_clCast;

    class LoomConfluxUnitScript : public UnitScript
    {
    public:
        LoomConfluxUnitScript() : UnitScript("LoomConfluxUnitScript") {}

        // Remove Chain Lightning's per-jump damage FALLOFF for a rank-10 Conflux holder. The first (explicit) target
        // takes full damage already (jump 0) and is skipped; each subsequent jump's incoming damage has been reduced
        // by mult^jump (Spell.cpp m_damageMultipliers), so we multiply it back up by 1/mult^jump to restore full
        // damage. The jump index is tracked per holder for this CL cast (g_clCast), so the correction is exact.
        void ModifySpellDamageTaken(Unit* target, Unit* attacker, int32& damage, SpellInfo const* spellInfo) override
        {
            if (!g_enabled || !attacker || !target || !spellInfo)
                return;
            if (!IsChainLightning(spellInfo))
                return;
            Player* p = attacker->ToPlayer();
            if (!p || !IsShaman(p) || LoomPerks_GetRank(p, PERK_CONFLUX) < 10)
                return;
            float const mult = spellInfo->Effects[EFFECT_0].DamageMultiplier;
            if (mult <= 0.0f || mult >= 1.0f)
                return;   // no falloff to remove

            ClCast& cc = g_clCast[p->GetGUID().GetCounter()];
            if (target->GetGUID() == cc.firstTarget && cc.jump == 0)
                return;   // primary target — full damage already, never boost it
            ++cc.jump;    // 1 for the first jump, 2 for the second, ...
            float restore = 1.0f;
            for (uint32 j = 0; j < cc.jump; ++j)
                restore /= mult;                       // 1 / mult^jump
            restore = std::min(restore, 1.0f / (mult * mult * mult));   // clamp (defensive; CL has <=3 jumps)
            damage = int32(float(damage) * restore);
        }
    };

    // Clear Chain Lightning's cooldown for a rank-10 Conflux holder the moment it is cast (cooldown is set during
    // the cast's finish phase; OnPlayerSpellCast fires in cast() before that, so we clear on the next update too).
    class LoomConfluxCooldownScript : public PlayerScript
    {
    public:
        LoomConfluxCooldownScript() : PlayerScript("LoomConfluxCooldownScript") {}

        void OnPlayerSpellCast(Player* player, Spell* spell, bool /*skipCheck*/) override
        {
            if (!g_enabled || !player || !spell || !IsShaman(player))
                return;
            if (LoomPerks_GetRank(player, PERK_CONFLUX) < 10)
                return;
            SpellInfo const* si = spell->GetSpellInfo();
            if (!IsChainLightning(si))
                return;
            uint32 const guid = player->GetGUID().GetCounter();
            m_pendingClCd[guid] = si->Id;
            player->RemoveSpellCooldown(si->Id, true);   // immediate (covers the case the CD was already live)
            // Seed the falloff-removal bookkeeping for THIS cast: record the explicit (first) target + reset jumps.
            ClCast cc;
            if (Unit* first = spell->m_targets.GetUnitTarget())
                cc.firstTarget = first->GetGUID();
            cc.jump = 0;
            g_clCast[guid] = cc;
        }

        void OnPlayerUpdate(Player* player, uint32 /*diff*/) override
        {
            if (!player)
                return;
            auto it = m_pendingClCd.find(player->GetGUID().GetCounter());
            if (it == m_pendingClCd.end())
                return;
            uint32 const spellId = it->second;
            m_pendingClCd.erase(it);
            if (g_enabled && IsShaman(player) && LoomPerks_GetRank(player, PERK_CONFLUX) >= 10)
                player->RemoveSpellCooldown(spellId, true);   // clear the cooldown set during finish()
        }

        void OnPlayerLogout(Player* player) override
        {
            if (player)
            {
                uint32 const guid = player->GetGUID().GetCounter();
                m_pendingClCd.erase(guid);
                g_clCast.erase(guid);
            }
        }

    private:
        std::unordered_map<uint32, uint32> m_pendingClCd;   // guid counter -> CL spell id to clear next tick
    };

    // ════════════════════════════════════════════════════════════════════════════
    //  TIDEWARDEN WITHIN — Maelstrom-Weapon-style stacking instant-cast buff (Shaman)
    // ════════════════════════════════════════════════════════════════════════════
    // Add/refresh ONE stack of the Tidewarden buff (250473). Each stack = -20% next cast time; 5 = -100% (instant).
    // The DBC base amount is 0, so SetStackAmount would zero the effect; we set the visible stack THEN override the
    // cast-time effect TOTAL via ChangeAmount (the LoomBespokePerks Stormhide pattern).
    void AddTidewardenStack(Player* p)
    {
        Aura* a = p->GetAura(SPELL_TIDEWARDEN_BUFF);
        if (!a)
            a = p->AddAura(SPELL_TIDEWARDEN_BUFF, p);
        if (!a)
            return;
        uint32 const cur  = a->GetStackAmount();
        uint32 const next = std::min<uint32>(cur + 1, g_tideMaxStacks);
        if (next != cur)
            a->SetStackAmount(uint8(next));
        // total cast-time reduction = -(20% * stacks); 5 stacks => -100% = instant. Clamp at -100.
        int32 const total = -std::min<int32>(g_tideStackReductionPct * int32(next), 100);
        if (AuraEffect* e = a->GetEffect(EFFECT_0))
            e->ChangeAmount(total);
        a->RefreshDuration();
    }

    class loom_perk_tidewarden : public AuraScript
    {
        PrepareAuraScript(loom_perk_tidewarden);

        bool CheckProc(ProcEventInfo& eventInfo)
        {
            if (!g_enabled)
                return false;
            Unit* owner = GetUnitOwner();
            Player* p = owner ? owner->ToPlayer() : nullptr;
            if (!p || !IsShaman(p))
                return false;
            uint8 const rank = LoomPerks_GetRank(p, PERK_TIDEWARDEN);
            if (!rank)
                return false;
            Unit* victim = eventInfo.GetActionTarget();
            if (!victim || victim == p)
                return false;
            // 10% per rank, cap 100% at r10. The carrier's flat DBC ProcChance can't scale, so the roll lives here.
            int32 const chance = std::min<int32>(int32(g_tideStackChancePerRank * float(rank) + 0.5f), 100);
            return roll_chance_i(chance);
        }

        void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& /*eventInfo*/)
        {
            PreventDefaultAction();
            Unit* owner = GetUnitOwner();
            Player* p = owner ? owner->ToPlayer() : nullptr;
            if (!p || !IsShaman(p))
                return;
            if (!LoomPerks_GetRank(p, PERK_TIDEWARDEN))
                return;
            AddTidewardenStack(p);
        }

        void Register() override
        {
            DoCheckProc += AuraCheckProcFn(loom_perk_tidewarden::CheckProc);
            OnEffectProc += AuraEffectProcFn(loom_perk_tidewarden::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
        }
    };

    // Consume the FULL Tidewarden stack after one real cast-time spell (Maelstrom is spent on cast). The buff is
    // SPELL_AURA_MOD_CASTING_SPEED_NOT_STACK, applied before the cast's m_casttime is computed, so the buffed cast
    // already benefited by the time OnPlayerSpellCast fires here — remove the whole aura (one-shot). Mirrors
    // loom_perk_surge_instant; ignore instant spells (no cast time = nothing to discount) and the buff itself.
    class loom_perk_tidewarden_consume : public PlayerScript
    {
    public:
        loom_perk_tidewarden_consume() : PlayerScript("loom_perk_tidewarden_consume") {}

        void OnPlayerSpellCast(Player* player, Spell* spell, bool /*skipCheck*/) override
        {
            if (!g_enabled || !player || !spell)
                return;
            if (!player->HasAura(SPELL_TIDEWARDEN_BUFF))
                return;
            SpellInfo const* si = spell->GetSpellInfo();
            if (!si || si->Id == SPELL_TIDEWARDEN_BUFF)
                return;
            if (si->IsPassive() || si->CalcCastTime() <= 0)   // only a real cast-time spell consumes the stacks
                return;
            player->RemoveAurasDueToSpell(SPELL_TIDEWARDEN_BUFF);
        }
    };

    // ════════════════════════════════════════════════════════════════════════════
    //  BEACON OF THE VIGIL — heal redirect to the Beacon-of-Light target (Paladin)
    // ════════════════════════════════════════════════════════════════════════════
    // The holder's live beacon = the unit currently carrying the holder's Beacon of Light (53563). We record which
    // ally the holder last cast Beacon of Light onto (LoomBeaconMarkScript) and validate at redirect time that the
    // unit still carries the holder's 53563 — exactly mirroring stock Beacon of Light's single-beacon targeting.
    std::unordered_map<uint32, ObjectGuid> g_beaconTarget;   // holder guid counter -> beacon unit guid

    Unit* ResolveBeacon(Player* holder)
    {
        if (!holder)
            return nullptr;
        auto it = g_beaconTarget.find(holder->GetGUID().GetCounter());
        if (it == g_beaconTarget.end())
            return nullptr;
        Unit* beacon = ObjectAccessor::GetUnit(*holder, it->second);
        // Validate the beacon still carries the holder's Beacon of Light; otherwise it lapsed.
        if (!beacon || !beacon->IsAlive() || !beacon->HasAura(SPELL_BEACON_OF_LIGHT, holder->GetGUID()))
        {
            g_beaconTarget.erase(it);
            return nullptr;
        }
        return beacon;
    }

    // Track which unit the holder casts Beacon of Light onto (so we can redirect to it). Mirrors the stock beacon:
    // the holder marks exactly one beacon at a time.
    class LoomBeaconMarkScript : public PlayerScript
    {
    public:
        LoomBeaconMarkScript() : PlayerScript("LoomBeaconMarkScript") {}

        void OnPlayerSpellCast(Player* player, Spell* spell, bool /*skipCheck*/) override
        {
            if (!g_enabled || !player || !spell || !IsPaladin(player))
                return;
            if (!LoomPerks_GetRank(player, PERK_BEACON))
                return;
            SpellInfo const* si = spell->GetSpellInfo();
            if (!si || si->Id != SPELL_BEACON_OF_LIGHT)
                return;
            if (Unit* tgt = spell->m_targets.GetUnitTarget())
                g_beaconTarget[player->GetGUID().GetCounter()] = tgt->GetGUID();
        }

        void OnPlayerLogout(Player* player) override
        {
            if (player)
            {
                uint32 const guid = player->GetGUID().GetCounter();
                g_beaconTarget.erase(guid);
                g_beaconReentry.erase(guid);
            }
        }
    };

    class LoomBeaconUnitScript : public UnitScript
    {
    public:
        LoomBeaconUnitScript() : UnitScript("LoomBeaconUnitScript") {}

        // On every heal the holder lands, duplicate a rank-scaled % onto the beacon target (unless the heal IS the
        // beacon target, or our own redirect). Direct DealHeal, recursion-guarded so the redirect can't self-chain.
        void OnHeal(Unit* healer, Unit* reciever, uint32& gain) override
        {
            if (!g_enabled || !healer || !reciever || !gain)
                return;
            Player* p = healer->ToPlayer();
            if (!p || !IsPaladin(p))
                return;
            uint32 const guid = p->GetGUID().GetCounter();
            if (g_beaconReentry.count(guid))   // our own redirect's DealHeal re-entered OnHeal — stop
                return;
            uint8 const rank = LoomPerks_GetRank(p, PERK_BEACON);
            if (!rank)
                return;
            Unit* beacon = ResolveBeacon(p);
            if (!beacon || beacon == reciever)   // no beacon, or we are healing the beacon itself
                return;

            float const pct = std::min(0.40f, (g_beaconPctPerRank / 100.0f) * float(rank));   // cap 40% at r10
            uint32 const dup = uint32(float(gain) * pct);
            if (!dup)
                return;

            g_beaconReentry.insert(guid);
            // Land the duplicate as a real heal spell (250475) so it shows a heal visual + attributes to the holder.
            // It re-enters OnHeal, but the re-entry guard above makes that pass a no-op so the redirect never chains.
            p->CastCustomSpell(SPELL_BEACON_HEAL, SPELLVALUE_BASE_POINT0, int32(dup), beacon, true);
            g_beaconReentry.erase(guid);
        }
    };

    void RecomputeBeacon(Player* /*player*/)
    {
        // Beacon is a pure marker + UnitScript redirect (no reversible ledger). ApplyPerkSpells learns/strips the
        // marker carrier on rank change; OnHeal self-gates on rank. Kept for seam symmetry.
    }

    // ════════════════════════════════════════════════════════════════════════════
    //  config
    // ════════════════════════════════════════════════════════════════════════════
    class LoomElementalPerksWorldScript : public WorldScript
    {
    public:
        LoomElementalPerksWorldScript() : WorldScript("LoomElementalPerksWorldScript") {}

        void OnBeforeConfigLoad(bool /*reload*/) override
        {
            g_enabled = sConfigMgr->GetOption<bool>("Loom.Perks.Enable", true) &&
                        sConfigMgr->GetOption<bool>("Loom.Enable", true);
            g_confluxDmgPctPerRank   = sConfigMgr->GetOption<float>("Loom.Perks.Elemental.Conflux.DmgPctPerRank", 1.5f);
            g_confluxChainPct        = sConfigMgr->GetOption<int32>("Loom.Perks.Elemental.Conflux.ChainPct", 25);
            g_tideStackChancePerRank = sConfigMgr->GetOption<float>("Loom.Perks.Elemental.Tidewarden.StackChancePerRank", 10.0f);
            g_tideStackReductionPct  = sConfigMgr->GetOption<int32>("Loom.Perks.Elemental.Tidewarden.StackReductionPct", 20);
            g_tideMaxStacks          = sConfigMgr->GetOption<uint32>("Loom.Perks.Elemental.Tidewarden.MaxStacks", 5);
            g_beaconPctPerRank       = sConfigMgr->GetOption<float>("Loom.Perks.Elemental.Beacon.PctPerRank", 4.0f);
        }
    };
}

// ── exports ─────────────────────────────────────────────────────────────────────────
// Called by LoomPerkEffects_Recompute (login / equip / rank-up / respec). Re-applies the reversible state of the
// 3 perks (Conflux exact +%FFN damage; Tidewarden/Beacon are proc/marker/hook — nothing persistent to re-apply).
void LoomElementalPerks_Recompute(Player* player)
{
    if (!player)
        return;
    RecomputeConflux(player);
    RecomputeBeacon(player);
}

void AddSC_loom_elemental_perks()
{
    new LoomElementalPerksWorldScript();
    new LoomConfluxUnitScript();
    new LoomConfluxCooldownScript();
    new loom_perk_tidewarden_consume();
    new LoomBeaconMarkScript();
    new LoomBeaconUnitScript();
    RegisterSpellScript(loom_perk_conflux_overload);
    RegisterSpellScript(loom_perk_tidewarden);
}
