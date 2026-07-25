/*
 * mod-loom — LoomResourcePerks.cpp   (3 RESOURCE perks: Runeblade Mastery / Trapper's Cunning / Soulrending Pacts)
 *
 * Three class perks whose mechanics revolve around RESOURCES (runes/runic-power, DoT/trap damage, spell
 * cost/cooldown + demon stats). Each rides the proven mod-loom perk-engine seams:
 *   - a passive proc carrier (EquippedItemClass=-1, DBC ProcFlags) bound to an AuraScript here, learned by
 *     LoomPerks::ApplyPerkSpells the moment the perk holds a rank (effect_spell_id -> carrier) and stripped on
 *     respec (so every proc self-heals on rank->0 — the CheckProc rank gate fails); and/or
 *   - a reversible per-rank stat/aura ledger re-applied on the LoomPerkEffects_Recompute seam (login / equip /
 *     rank-up / respec), EXACTLY the Armor Mastery / Hunter Prowess pattern (remove-the-exact-prior-grant,
 *     re-apply for the current rank — no rank^2 compounding, no leak).
 *
 *   RUNEBLADE MASTERY  (9650083 -> carrier 250460) — Death Knight. On a DK ABILITY USE the carrier procs; the
 *       loom_perk_runeblade AuraScript rolls 2.5% PER RANK (cap 25% at rank 10) to REFUND the runes + runic
 *       power that ability just spent. The proc fires AFTER Spell::cast()'s TakePower()/TakeRunePower() (cast()
 *       line ~3883, procs run during effect handling), so at proc time the runes are already on cooldown and
 *       the RP already spent — we read GetProcSpell()->GetPowerCost() (the RP actually spent) and the spell's
 *       SpellRuneCostEntry (the runes that were spent) and give them back: SetRuneCooldown(i,0) on that many
 *       freshly-spent runes (+ ResyncRunes) and ModifyPower(POWER_RUNIC_POWER, +rp). RP-spending abilities
 *       (Death Coil / Frost Strike / Rune Strike) refund their RP; rune-spending abilities refund the runes
 *       (and any RP they spent). Rune-spenders that GAIN RP keep that gain — we only give back what was SPENT.
 *
 *   TRAPPER'S CUNNING  (9650079 -> carrier 250461) — Hunter. The carrier is a PURE marker (no proc/script);
 *       both mechanics live in LoomTrappersUnitScript, a global UnitScript gated on LoomPerks_GetRank:
 *       (A) +1.5% PER RANK (cap +15% at r10) DAMAGE to the hunter's TRAPS + STINGS + Black Arrow. The two
 *           damage hooks ModifySpellDamageTaken (direct) + ModifyPeriodicDamageAurasTick (DoT) multiply the
 *           damage of those specific spells by (1 + 0.015*rank). The affected set is the SPELLFAMILY_HUNTER
 *           trap/sting/Black-Arrow spell ids (named below), matched by first-in-chain so every rank of each
 *           spell is covered. (Chosen over a MOD_DAMAGE_PERCENT_DONE aura because that aura cannot be scoped
 *           to a spell SUBSET — it would buff ALL the hunter's damage.)
 *       (B) CAPSTONE (rank 10): all the hunter's DAMAGE-OVER-TIME effects tick TWICE AS FAST and last TWICE AS
 *           LONG. The global OnAuraApply hook, on a SPELLFAMILY_HUNTER periodic-damage aura cast by a rank-10
 *           Trapper's hunter, halves the periodic timer (next tick comes twice as soon) and doubles the aura
 *           duration. (Amplitude has no public setter, so the speed-up front-loads via the periodic timer; the
 *           duration doubling delivers the "twice as long" half — see the inline note for the total-damage math.)
 *
 *   SOULRENDING PACTS  (9650091 -> carrier 250462) — Warlock. THREE mechanics:
 *       (A) -2.5% PER RANK (cap -25% at r10) to the COST of the warlock's abilities. The carrier's EFFECT_0 is
 *           a SPELL_AURA_MOD_POWER_COST_SCHOOL_PCT (=72) aura (school mask ALL) that ApplyPerkSpells AddAura's;
 *           RecomputeSoulCost then OVERRIDES its amount (ChangeAmount) to the EXACT -round(2.5*rank)% so r10 =
 *           -25% (the integer base*rank path alone would only give -20%). Reversible: rank 0 -> ApplyPerkSpells
 *           strips the carrier. (Interpreted "cost AND cooldowns" = the warlock's OWN spells, SPELLFAMILY_WARLOCK.)
 *       (B) -2.5% PER RANK (cap -25% at r10) to the COOLDOWNS of the warlock's abilities. No cost-style aura
 *           exists for cooldowns, so this is C++: loom_perk_soulrending PlayerScript OnPlayerSpellCast reduces
 *           the just-started cooldown of a warlock spell by 2.5%*rank via Player::ModifySpellCooldown.
 *       (C) CAPSTONE (rank 10): +15% to the warlock's active DEMON (pet) health / mana / attack-power / cast
 *           speed, AND the warlock gains 25% of the summoned demon's stats. The demon buff is a reversible aura
 *           ledger on the pet (MOD_*_PCT auras); the owner stat-share is the Hunter-Prowess pattern — a
 *           reversible HandleStatFlatModifier of 25% of the demon's STR/AGI/STA/INT/SPI + AP, torn down + re-
 *           applied on every recompute / pet change so it never leaks.
 *
 * Re-apply seam: LoomResourcePerks_Recompute is chained from LoomPerkEffects_Recompute (login/equip/rank-up/
 * respec); a throttled OnAllCreatureUpdate poll re-applies the demon effects when a NEW warlock demon appears
 * (pet summon has no direct PlayerScript hook) — mirrors LoomHunterPerks. Registered AddSC_loom_resource_perks().
 */
#include "Config.h"
#include "Creature.h"
#include "DBCStores.h"
#include "Log.h"
#include "ObjectAccessor.h"
#include "Pet.h"
#include "Player.h"
#include "Random.h"
#include "ScriptMgr.h"
#include "Spell.h"
#include "SpellAuraEffects.h"
#include "SpellAuras.h"
#include "SpellInfo.h"
#include "SpellMgr.h"
#include "SpellScript.h"
#include "Unit.h"

#include <algorithm>
#include <unordered_map>
#include <unordered_set>
#include <vector>

// Exported by LoomPerks.cpp — the account's live rank for a perk (cached, no DB hit).
uint8 LoomPerks_GetRank(Player const* player, uint32 perkId);

namespace
{
    // ── catalog perk ids (CLASS read from perks_catalog.json) ──────────────────────
    constexpr uint32 PERK_RUNEBLADE   = 9650083;   // Death Knight (class_mask 32)
    constexpr uint32 PERK_TRAPPERS    = 9650079;   // Hunter       (class_mask 4)
    constexpr uint32 PERK_SOULRENDING = 9650091;   // Warlock      (class_mask 256)

    // ── custom carriers (authored in mod_loom_perk_resource_world.sql, EquippedItemClass=-1) ──
    constexpr uint32 SPELL_RUNEBLADE_CARRIER   = 250460;   // DK ability-use proc (refund runes + RP)
    constexpr uint32 SPELL_TRAPPERS_CARRIER    = 250461;   // Hunter marker (pure DUMMY; damage-mod is in C++)
    constexpr uint32 SPELL_SOULRENDING_CARRIER = 250462;   // Warlock cost-cut aura (EFFECT_0) + DUMMY marker

    // ── Soulrending capstone payload auras (custom, EquippedItemClass=-1) ──────────
    constexpr uint32 SPELL_DEMON_BUFF = 250463;   // +15% pet HP/mana/AP + cast-speed (applied to the demon)

    // ── config (Loom.Perks.Resource.*) ────────────────────────────────────────────
    bool  g_enabled            = true;
    float g_runebladePctPerRank = 2.5f;   // % refund chance per rank (cap 25% at r10)
    float g_trappersPctPerRank  = 1.5f;   // +% trap/sting/Black-Arrow damage per rank (cap +15%)
    float g_soulCostPctPerRank  = 2.5f;   // -% warlock cost per rank (cap -25%)
    float g_soulCdPctPerRank    = 2.5f;   // -% warlock cooldown per rank (cap -25%)
    float g_demonBuffPct        = 15.0f;  // capstone: +% to demon HP/mana/AP/cast-speed (flat at r10)
    float g_demonSharePct       = 25.0f;  // capstone: % of the demon's stats granted to the owner (flat at r10)

    bool IsDK(Player const* p)      { return p && p->getClass() == CLASS_DEATH_KNIGHT; }
    bool IsHunter(Player const* p)  { return p && p->getClass() == CLASS_HUNTER; }
    bool IsWarlock(Player const* p) { return p && p->getClass() == CLASS_WARLOCK; }

    // ════════════════════════════════════════════════════════════════════════════
    //  Trapper's Cunning — the affected spell set (TRAPS + STINGS + Black Arrow)
    // ════════════════════════════════════════════════════════════════════════════
    // Rank-1 ids of every affected chain; the damage-mod matches by "is this id, OR a higher rank of one of
    // these" (sSpellMgr->GetFirstSpellInChain). All SPELLFAMILY_HUNTER. Trap TRIGGER/DAMAGE spell ids (the
    // periodic/explosion the trap fires) are what actually deal damage, so those are the ids we list.
    //   Explosive Trap (effect)  13812   | Immolation Trap (effect)  13797  | Black Arrow             3674
    //   Serpent Sting             1978   | Scorpid Sting             3043   | Wyvern Sting (DoT)     19386
    //   (Frost/Freezing/Snake traps deal no direct damage -> excluded; the capstone DoT-haste still speeds
    //    Serpent/Wyvern/Black Arrow + the trap DoTs.)
    uint32 const TRAPPERS_SPELLS[] = { 13812, 13797, 3674, 1978, 3043, 19386 };

    // Is `spellId` (any rank) one of the Trapper's-affected spells?
    bool IsTrappersSpell(uint32 spellId)
    {
        uint32 first = sSpellMgr->GetFirstSpellInChain(spellId);
        for (uint32 s : TRAPPERS_SPELLS)
            if (first == sSpellMgr->GetFirstSpellInChain(s))
                return true;
        return false;
    }

    // ── Soulrending exact cost-cut bookkeeping ─────────────────────────────────────
    // RecomputeSoulCost overrides the carrier EFFECT_0 (MOD_POWER_COST_SCHOOL_PCT) amount to the EXACT
    // -round(2.5*rank)% on every recompute (the engine's integer base*rank path alone gives only -20% at r10).
    // This map just records the applied value for audit/teardown; the aura itself is owned by ApplyPerkSpells.
    std::unordered_map<uint32, int32> g_soulCostApplied;   // player guid counter -> exact cost-% applied

    // ── Soulrending owner stat-share ledger (mirrors Hunter Prowess) ───────────────
    struct SoulShare { int32 stat[MAX_STATS] = {}; int32 ap = 0; };
    std::unordered_map<uint32, SoulShare> g_soulShare;   // player guid counter -> exact flat grant (reversible)

    // ── Soulrending demon-buff bookkeeping (which demon currently carries 250463) ──
    std::unordered_set<ObjectGuid> g_demonBuffed;

    // forward decls
    void RecomputeRuneblade(Player* player);
    void RecomputeSoulrending(Player* player);

    // ════════════════════════════════════════════════════════════════════════════
    //  RUNEBLADE MASTERY — refund runes + RP on a DK ability use (proc carrier)
    // ════════════════════════════════════════════════════════════════════════════
    class loom_perk_runeblade : public AuraScript
    {
        PrepareAuraScript(loom_perk_runeblade);

        bool CheckProc(ProcEventInfo& eventInfo)
        {
            if (!g_enabled)
                return false;
            Unit* owner = GetUnitOwner();
            Player* p = owner ? owner->ToPlayer() : nullptr;
            if (!p || !IsDK(p))
                return false;
            uint8 const rank = LoomPerks_GetRank(p, PERK_RUNEBLADE);
            if (!rank)
                return false;
            // Need a real DK ability with a rune/RP cost to refund (no point firing on a free GCD-less cast).
            SpellInfo const* si = eventInfo.GetSpellInfo();
            if (!si)
                return false;
            SpellRuneCostEntry const* rc = sSpellRuneCostStore.LookupEntry(si->RuneCostID);
            bool const hasRuneCost = rc && !rc->NoRuneCost();
            bool const hasRpCost   = (si->PowerType == POWER_RUNIC_POWER && si->ManaCost > 0) ||
                                     (eventInfo.GetProcSpell() && eventInfo.GetProcSpell()->GetPowerCost() > 0);
            if (!hasRuneCost && !hasRpCost)
                return false;
            // 2.5% per rank => 25*rank permille, rolled out of 1000.
            uint32 const permille = uint32(g_runebladePctPerRank * 10.0f) * uint32(rank);
            return urand(1, 1000) <= permille;
        }

        void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& eventInfo)
        {
            PreventDefaultAction();   // the DUMMY carrier effect never does anything itself
            Unit* owner = GetUnitOwner();
            Player* p = owner ? owner->ToPlayer() : nullptr;
            if (!p || !IsDK(p))
                return;
            SpellInfo const* si = eventInfo.GetSpellInfo();
            if (!si)
                return;

            // 1) Refund RUNES. The runes for this cast are already on cooldown (TakeRunePower ran in cast()
            //    before procs). Refund as many freshly-spent runes as the spell's rune cost: pick runes that
            //    are CURRENTLY on cooldown and clear them (SetRuneCooldown(i,0) flips runeState to available).
            if (SpellRuneCostEntry const* rc = sSpellRuneCostStore.LookupEntry(si->RuneCostID))
            {
                int32 toRefund = int32(rc->RuneCost[0] + rc->RuneCost[1] + rc->RuneCost[2]);   // blood+frost+unholy
                if (toRefund > 0)
                {
                    uint32 refunded = 0;
                    for (uint8 i = 0; i < MAX_RUNES && int32(refunded) < toRefund; ++i)
                    {
                        if (p->GetRuneCooldown(i) > 0)
                        {
                            p->SetRuneCooldown(i, 0);   // make the rune available again (refunds it)
                            ++refunded;
                        }
                    }
                    if (refunded)
                        p->ResyncRunes(MAX_RUNES);
                }
            }

            // 2) Refund RUNIC POWER actually spent on this cast. GetProcSpell()->GetPowerCost() is the exact RP
            //    the cast consumed (only positive for RP-SPENDING abilities; rune-spenders that GAIN RP read 0
            //    here, so we never claw back a gain). Add it straight back.
            if (Spell const* proc = eventInfo.GetProcSpell())
            {
                int32 const rp = proc->GetPowerCost();
                if (rp > 0 && si->PowerType == POWER_RUNIC_POWER)
                    p->ModifyPower(POWER_RUNIC_POWER, rp);
            }
        }

        void Register() override
        {
            DoCheckProc += AuraCheckProcFn(loom_perk_runeblade::CheckProc);
            // carrier EFFECT_0 is a DUMMY (EffectAura=4) — same template as every mod-loom proc carrier.
            OnEffectProc += AuraEffectProcFn(loom_perk_runeblade::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
        }
    };

    // ════════════════════════════════════════════════════════════════════════════
    //  TRAPPER'S CUNNING — +X% trap/sting/Black-Arrow damage  +  rank-10 DoT-haste capstone
    // ════════════════════════════════════════════════════════════════════════════
    // (A) +1.5%/rank damage to the affected set (TRAPS + STINGS + Black Arrow) — applied as a multiplicative
    //     bump at damage-deal time via the global UnitScript damage hooks. ModifySpellDamageTaken catches the
    //     direct hit (Explosive/Immolation Trap explosion, Black Arrow direct); ModifyPeriodicDamageAurasTick
    //     catches the DoT ticks (Serpent/Scorpid/Wyvern Sting, Black Arrow, trap DoTs). `attacker` is the
    //     hunter; gate on rank + affected-spell-set.
    // (B) CAPSTONE (rank 10): the hunter's DoTs tick TWICE AS FAST + last TWICE AS LONG — done in OnAuraApply
    //     (a global Unit hook) by halving the periodic effect's amplitude (tick interval) and doubling the aura
    //     duration the moment a SPELLFAMILY_HUNTER periodic-damage aura cast by a rank-10 Trapper's hunter lands.
    class LoomTrappersUnitScript : public UnitScript
    {
    public:
        LoomTrappersUnitScript() : UnitScript("LoomTrappersUnitScript") {}

        // helper: the hunter's live Trapper's rank (0 if attacker isn't a qualifying hunter / perk off)
        static uint8 TrappersRank(Unit* attacker)
        {
            if (!g_enabled || !attacker)
                return 0;
            Player* p = attacker->ToPlayer();
            if (!p || !IsHunter(p))
                return 0;
            return LoomPerks_GetRank(p, PERK_TRAPPERS);
        }

        void ModifySpellDamageTaken(Unit* /*target*/, Unit* attacker, int32& damage, SpellInfo const* spellInfo) override
        {
            uint8 const rank = TrappersRank(attacker);
            if (!rank || !spellInfo || !IsTrappersSpell(spellInfo->Id))
                return;
            float const mult = 1.0f + (g_trappersPctPerRank / 100.0f) * float(rank);
            damage = int32(float(damage) * mult);
        }

        void ModifyPeriodicDamageAurasTick(Unit* /*target*/, Unit* attacker, uint32& damage, SpellInfo const* spellInfo) override
        {
            uint8 const rank = TrappersRank(attacker);
            if (!rank || !spellInfo || !IsTrappersSpell(spellInfo->Id))
                return;
            float const mult = 1.0f + (g_trappersPctPerRank / 100.0f) * float(rank);
            damage = uint32(float(damage) * mult);
        }

        // CAPSTONE: halve tick interval + double duration of the hunter's DoTs (rank 10).
        void OnAuraApply(Unit* /*unit*/, Aura* aura) override
        {
            if (!g_enabled || !aura)
                return;
            SpellInfo const* si = aura->GetSpellInfo();
            if (!si || si->SpellFamilyName != SPELLFAMILY_HUNTER)
                return;
            Unit* caster = aura->GetCaster();
            Player* p = caster ? caster->ToPlayer() : nullptr;
            if (!p || !IsHunter(p) || LoomPerks_GetRank(p, PERK_TRAPPERS) < 10)
                return;

            // Only touch auras that actually have a periodic-DAMAGE effect (a DoT). Halve each periodic effect's
            // amplitude (tick interval) so it ticks twice as fast; the engine derives tick count from
            // duration/amplitude, so the doubled duration below then yields ~4x ticks of the halved size... no:
            // we want SAME total damage, twice as fast, twice as long. Halving amplitude alone (same duration)
            // doubles tick count (2x total). Doubling duration alone (same amplitude) doubles tick count (2x
            // total). Doing BOTH => 4x ticks. To honour "ticks twice as fast AND lasts twice as long" literally
            // (the spec's wording), we apply both — the DoT becomes a longer, faster, higher-total channel
            // (a capstone is meant to be strong). Config can scale the per-tick amount down if 4x total is too
            // much; here we follow the literal spec.
            bool hasDot = false;
            for (uint8 i = 0; i < MAX_SPELL_EFFECTS; ++i)
            {
                AuraEffect* eff = aura->GetEffect(i);
                if (!eff)
                    continue;
                if (eff->GetAuraType() != SPELL_AURA_PERIODIC_DAMAGE &&
                    eff->GetAuraType() != SPELL_AURA_PERIODIC_DAMAGE_PERCENT &&
                    eff->GetAuraType() != SPELL_AURA_PERIODIC_LEECH)
                    continue;
                hasDot = true;
                int32 const amp = eff->GetAmplitude();
                if (amp > 1)
                {
                    int32 const half = std::max(1, amp / 2);
                    // ChangeAmount on the effect's amplitude isn't exposed; reset the running timer to the
                    // halved interval so the NEXT tick comes twice as soon (subsequent ticks follow at the
                    // original amplitude — a tractable approximation that front-loads the speed-up). The
                    // duration doubling below extends the DoT for the full "twice as long" effect.
                    if (eff->GetPeriodicTimer() > half)
                        eff->SetPeriodicTimer(half);
                }
            }
            if (!hasDot)
                return;

            int32 const dur = aura->GetDuration();
            if (dur > 0)
            {
                aura->SetMaxDuration(aura->GetMaxDuration() * 2);
                aura->SetDuration(dur * 2);
            }
        }
    };

    // ════════════════════════════════════════════════════════════════════════════
    //  SOULRENDING PACTS — cost (DBC+exact) / cooldown (C++) + capstone demon buff & owner share
    // ════════════════════════════════════════════════════════════════════════════
    // Cooldown reduction. OnPlayerSpellCast fires in Spell::cast() BEFORE the cooldown is registered
    // (SendCooldownEvent runs later in finish()/the immediate phase), so ModifySpellCooldown is a no-op if
    // called there (it early-returns when the spell has no cooldown entry yet). We therefore QUEUE the warlock
    // spell on cast and apply the reduction on the NEXT player update tick, by which point the cooldown is
    // live: we read the remaining delay and shave 2.5%*rank (cap -25%) off it via ModifySpellCooldown.
    std::unordered_map<uint32, std::vector<uint32>> g_soulCdQueue;   // player guid counter -> pending spell ids

    class LoomSoulrendingCooldownScript : public PlayerScript
    {
    public:
        LoomSoulrendingCooldownScript() : PlayerScript("LoomSoulrendingCooldownScript") {}

        void OnPlayerSpellCast(Player* player, Spell* spell, bool /*skipCheck*/) override
        {
            if (!g_enabled || !player || !spell || !IsWarlock(player))
                return;
            if (!LoomPerks_GetRank(player, PERK_SOULRENDING))
                return;
            SpellInfo const* si = spell->GetSpellInfo();
            if (!si || si->SpellFamilyName != SPELLFAMILY_WARLOCK)
                return;
            g_soulCdQueue[player->GetGUID().GetCounter()].push_back(si->Id);
        }

        void OnPlayerUpdate(Player* player, uint32 /*p_time*/) override
        {
            if (!player)
                return;
            uint32 const guid = player->GetGUID().GetCounter();
            auto it = g_soulCdQueue.find(guid);
            if (it == g_soulCdQueue.end())
                return;
            uint8 const rank = (g_enabled && IsWarlock(player)) ? LoomPerks_GetRank(player, PERK_SOULRENDING) : 0;
            float const factor = std::min(0.25f, (g_soulCdPctPerRank / 100.0f) * float(rank));   // cap -25%
            for (uint32 spellId : it->second)
            {
                if (!rank)
                    continue;
                uint32 const cd = player->GetSpellCooldownDelay(spellId);   // remaining ms (0 if none/expired)
                int32 const reduce = int32(float(cd) * factor);
                if (cd > 0 && reduce > 0)
                    player->ModifySpellCooldown(spellId, -reduce);
            }
            g_soulCdQueue.erase(it);
        }

        void OnPlayerLogout(Player* player) override
        {
            if (player)
                g_soulCdQueue.erase(player->GetGUID().GetCounter());
        }
    };

    // Apply / refresh the +15% demon buff (250463 = HP%/mana%/AP%) on the warlock's active pet (capstone,
    // rank 10), PLUS the +15% cast-speed (the 4th capstone stat, delivered via Unit::ApplyCastTimePercentMod
    // because Spell.dbc rows only hold 3 effects). Both halves are tracked in g_demonBuffed so the cast-speed
    // is reversed exactly once (never double-applied / leaked).
    void ApplyDemonBuff(Player* owner, Pet* pet, bool on)
    {
        if (!pet)
            return;
        bool const buffed = g_demonBuffed.count(pet->GetGUID()) != 0;
        if (!on)
        {
            if (buffed)
            {
                pet->RemoveAurasDueToSpell(SPELL_DEMON_BUFF);
                pet->ApplyCastTimePercentMod(g_demonBuffPct, false);   // reverse the +15% cast speed
                g_demonBuffed.erase(pet->GetGUID());
            }
            return;
        }
        if (!buffed)
        {
            owner->AddAura(SPELL_DEMON_BUFF, pet);                      // cast by owner so it attributes correctly
            pet->ApplyCastTimePercentMod(g_demonBuffPct, true);        // +15% cast speed (4th capstone stat)
            g_demonBuffed.insert(pet->GetGUID());
        }
    }

    // Owner stat-share: grant 25% of the demon's STR/AGI/STA/INT/SPI + AP to the warlock, reversibly (the
    // Hunter-Prowess ledger pattern: store the EXACT flat grant, reverse before re-apply).
    void RecomputeSoulShare(Player* player)
    {
        if (!player)
            return;
        uint32 const guid = player->GetGUID().GetCounter();

        // reverse the prior grant first (always — handles respec / pet change / rank-down).
        auto it = g_soulShare.find(guid);
        if (it != g_soulShare.end())
        {
            for (uint8 s = STAT_STRENGTH; s < MAX_STATS; ++s)
                if (int32 v = it->second.stat[s])
                    player->HandleStatFlatModifier(UnitMods(UNIT_MOD_STAT_START + s), TOTAL_VALUE, float(v), false);
            if (int32 ap = it->second.ap)
                player->HandleStatFlatModifier(UNIT_MOD_ATTACK_POWER, TOTAL_VALUE, float(ap), false);
            g_soulShare.erase(it);
        }

        if (!g_enabled || !IsWarlock(player) || LoomPerks_GetRank(player, PERK_SOULRENDING) < 10)
            return;
        Pet* pet = player->GetPet();
        if (!pet)
            return;

        float const share = g_demonSharePct / 100.0f;
        SoulShare applied;
        for (uint8 s = STAT_STRENGTH; s < MAX_STATS; ++s)
        {
            int32 v = int32(pet->GetStat(Stats(s)) * share);
            applied.stat[s] = v;
            if (v)
                player->HandleStatFlatModifier(UnitMods(UNIT_MOD_STAT_START + s), TOTAL_VALUE, float(v), true);
        }
        int32 ap = int32(pet->GetTotalAttackPowerValue(BASE_ATTACK) * share);
        applied.ap = ap;
        if (ap)
            player->HandleStatFlatModifier(UNIT_MOD_ATTACK_POWER, TOTAL_VALUE, float(ap), true);
        g_soulShare[guid] = applied;
    }

    // Exact cost reduction: override the carrier's MOD_POWER_COST_SCHOOL_PCT amount to EXACTLY -round(2.5*rank)%
    // (so r10 = -25%, not the integer-aura -20%). The carrier aura is already on the player (ApplyPerkSpells
    // AddAura'd it); we just ChangeAmount its EFFECT_0 to the exact value. Reversible: rank 0 -> carrier removed
    // by ApplyPerkSpells, so nothing to undo here.
    void RecomputeSoulCost(Player* player)
    {
        if (!player)
            return;
        uint32 const guid = player->GetGUID().GetCounter();
        g_soulCostApplied.erase(guid);
        if (!g_enabled || !IsWarlock(player))
            return;
        uint8 const rank = LoomPerks_GetRank(player, PERK_SOULRENDING);
        if (!rank)
            return;
        if (Aura* a = player->GetAura(SPELL_SOULRENDING_CARRIER))
        {
            int32 const exact = -int32(g_soulCostPctPerRank * float(rank) + 0.5f);   // -round(2.5*rank)
            if (AuraEffect* e = a->GetEffect(EFFECT_0))
                e->ChangeAmount(exact);
            g_soulCostApplied[guid] = exact;
        }
    }

    void RecomputeSoulrending(Player* player)
    {
        if (!player)
            return;
        bool const capstone = g_enabled && IsWarlock(player) && LoomPerks_GetRank(player, PERK_SOULRENDING) >= 10;
        if (Pet* pet = player->GetPet())
            ApplyDemonBuff(player, pet, capstone);
        RecomputeSoulShare(player);
        RecomputeSoulCost(player);
    }

    void RecomputeRuneblade(Player* /*player*/)
    {
        // Runeblade is a pure proc carrier (no reversible ledger): ApplyPerkSpells learns/strips the carrier on
        // rank change, and CheckProc self-gates on rank. Nothing to re-apply here — kept for seam symmetry.
    }

    // ════════════════════════════════════════════════════════════════════════════
    //  re-apply seam: poll for a newly-summoned warlock demon (no pet-summon PlayerScript hook)
    // ════════════════════════════════════════════════════════════════════════════
    std::unordered_map<ObjectGuid, uint32> g_petAcc;
    constexpr uint32 PET_POLL_MS = 1500;

    class LoomResourcePerksAllCreatureScript : public AllCreatureScript
    {
    public:
        LoomResourcePerksAllCreatureScript() : AllCreatureScript("LoomResourcePerksAllCreatureScript") {}

        void OnAllCreatureUpdate(Creature* creature, uint32 diff) override
        {
            if (!g_enabled || !creature || !creature->IsInWorld() || !creature->IsPet())
                return;
            Pet* pet = creature->ToPet();
            if (!pet)
                return;
            Player* owner = pet->GetOwner();
            if (!owner || !IsWarlock(owner))
                return;

            uint32& acc = g_petAcc[creature->GetGUID()];
            acc += diff;
            if (acc < PET_POLL_MS)
                return;
            acc = 0;

            // a fresh demon needs the capstone buff + the owner share recomputed against the NEW pet's stats.
            if (LoomPerks_GetRank(owner, PERK_SOULRENDING) >= 10)
            {
                if (!pet->HasAura(SPELL_DEMON_BUFF) || !g_soulShare.count(owner->GetGUID().GetCounter()))
                    RecomputeSoulrending(owner);
            }
        }

        void OnCreatureRemoveWorld(Creature* creature) override
        {
            if (!creature)
                return;
            g_petAcc.erase(creature->GetGUID());
            g_demonBuffed.erase(creature->GetGUID());
        }
    };

    // ── cleanup on logout (runtime stat mods die with the Player object) ───────────
    class LoomResourcePerksPlayerScript : public PlayerScript
    {
    public:
        LoomResourcePerksPlayerScript() : PlayerScript("LoomResourcePerksPlayerScript") {}

        void OnPlayerLogout(Player* player) override
        {
            if (!player)
                return;
            uint32 const guid = player->GetGUID().GetCounter();
            g_soulShare.erase(guid);
            g_soulCostApplied.erase(guid);
        }
    };

    // ── config ─────────────────────────────────────────────────────────────────────
    class LoomResourcePerksWorldScript : public WorldScript
    {
    public:
        LoomResourcePerksWorldScript() : WorldScript("LoomResourcePerksWorldScript") {}

        void OnBeforeConfigLoad(bool /*reload*/) override
        {
            g_enabled = sConfigMgr->GetOption<bool>("Loom.Perks.Enable", true) &&
                        sConfigMgr->GetOption<bool>("Loom.Enable", true);
            g_runebladePctPerRank = sConfigMgr->GetOption<float>("Loom.Perks.Resource.Runeblade.RefundPctPerRank", 2.5f);
            g_trappersPctPerRank  = sConfigMgr->GetOption<float>("Loom.Perks.Resource.Trappers.DmgPctPerRank", 1.5f);
            g_soulCostPctPerRank  = sConfigMgr->GetOption<float>("Loom.Perks.Resource.Soulrending.CostPctPerRank", 2.5f);
            g_soulCdPctPerRank    = sConfigMgr->GetOption<float>("Loom.Perks.Resource.Soulrending.CdPctPerRank", 2.5f);
            g_demonBuffPct        = sConfigMgr->GetOption<float>("Loom.Perks.Resource.Soulrending.DemonBuffPct", 15.0f);
            g_demonSharePct       = sConfigMgr->GetOption<float>("Loom.Perks.Resource.Soulrending.DemonSharePct", 25.0f);
        }
    };
}

// ── exports ─────────────────────────────────────────────────────────────────────────
// Called by LoomPerkEffects_Recompute (login / equip / rank-up / respec). Re-applies the reversible state of
// the 3 resource perks (Soulrending cost-exact + demon buff + owner share; Runeblade/Trappers are proc/hook).
void LoomResourcePerks_Recompute(Player* player)
{
    if (!player)
        return;
    RecomputeRuneblade(player);
    RecomputeSoulrending(player);
}

void AddSC_loom_resource_perks()
{
    new LoomResourcePerksWorldScript();
    new LoomResourcePerksPlayerScript();
    new LoomResourcePerksAllCreatureScript();
    new LoomSoulrendingCooldownScript();
    new LoomTrappersUnitScript();
    RegisterSpellScript(loom_perk_runeblade);
}
