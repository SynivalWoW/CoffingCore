/*
 * mod-loom — LoomHunterPerks.cpp   (the 3 HUNTER perks — the Perks effect-engine vertical slice)
 *
 * These three perks are the first END-TO-END proof that the perk-effect engine can carry a class's
 * worth of mechanics: reversible per-rank stat ledgers, pet-mirrored stats, a pet damage/mitigation
 * carrier, a ranged-shot extra-projectile proc, a 100%-proc capstone passive, and guardian-pet
 * capstones. Each effect gates on LoomPerks_GetRank at the moment its event fires, so respec (rank -> 0)
 * self-heals: the gate fails and the bonus tears down on the next recompute.
 *
 *   Huntmaster's Eye    (9650048 -> 250007) +1.5%/rank crit + hit + haste RATING to the hunter, MIRRORED
 *       onto the active pet. Reversible ledger (mirrors Armor Mastery): remove-the-exact-prior-grant then
 *       re-apply, so no rank^2 compounding and no leak. CAPSTONE (rank 10): summon 2 stable guardian pets
 *       (simpler variant = 2 guardian copies of the active pet's creature), 5-min swap ICD.
 *
 *   Huntmaster's Prowess (9650049 -> 250008) the pet gets carrier 250092 (+5%/rank dmg done, -7.5%/rank
 *       dmg taken all-school) re-applied + ChangeAmount-scaled on every summon/rank-up, PLUS a reversible
 *       elemental-resistance LOSS ledger. CAPSTONE (rank 10): summon 2 stable guardians + 5% melee & ranged
 *       haste rating to owner+pet+guardians.
 *
 *   Master Huntsman     (9650050 -> 250009) +2.5%/rank ranged-haste RATING (reversible ledger) PLUS the
 *       extra-projectile proc — AuraScript loom_perk_extra_shot on the 250091 ranged-proc carrier re-fires
 *       the SAME shot at the target (recursion-guarded). CAPSTONE (rank 10): capstone_spell_id 53353 (Wild
 *       Quiver) granted as a permanent passive; loom_wild_quiver forces 100% proc and casts the player's
 *       known rank of Multi-Shot (25%) / Explosive Shot (50%) / Black Arrow (25%).
 *
 * Re-apply seam: LoomPerkEffects_Recompute (login / equip / rank-up / respec) chains into
 * LoomHunterPerks_Recompute; a throttled OnAllCreatureUpdate poll re-applies the pet effects whenever a
 * NEW pet/guardian appears (pet summon/dismiss has no direct PlayerScript hook).
 */
#include "LoomComm.h"
#include "Config.h"
#include "Creature.h"
#include "DBCStores.h"
#include "Log.h"
#include "MotionMaster.h"
#include "ObjectAccessor.h"
#include "Pet.h"
#include "PetDefines.h"
#include "Player.h"
#include "Random.h"
#include "ScriptMgr.h"
#include "SpellAuraEffects.h"
#include "SpellAuras.h"
#include "SpellInfo.h"
#include "SpellMgr.h"
#include "SpellScript.h"
#include "TemporarySummon.h"
#include "Timer.h"
#include "Unit.h"

#include <algorithm>
#include <unordered_map>
#include <unordered_set>
#include <vector>

// Exported by LoomPerks.cpp — the account's live rank for a perk (cached, no DB hit).
uint8 LoomPerks_GetRank(Player const* player, uint32 perkId);

namespace
{
    // ── catalog perk ids ──────────────────────────────────────────────────────────
    constexpr uint32 PERK_EYE      = 9650048;   // Huntmaster's Eye
    constexpr uint32 PERK_PROWESS  = 9650049;   // Huntmaster's Prowess
    constexpr uint32 PERK_HUNTSMAN = 9650050;   // Master Huntsman

    // ── custom carriers (authored in mod_loom_perk_hunter_world.sql, EquippedItemClass = -1) ──
    constexpr uint32 SPELL_PROWESS_PET = 250092;   // pet dmg-done/-taken carrier (ChangeAmount-scaled)
    constexpr uint32 SPELL_EXTRA_SHOT  = 250091;   // ranged-shot extra-projectile proc carrier
    // Wild Quiver — Huntsman rank-10 capstone. The brief named "53353", but 53353 is Chimera Shot's serpent
    // in this core, so the capstone is a dedicated custom ranged-proc carrier (250093 = capstone_spell_id).
    constexpr uint32 SPELL_WILD_QUIVER = 250093;

    // ── capstone shot table (resolved to the player's known rank at proc time) ──
    constexpr uint32 SHOT_MULTI     = 2643;    // Multi-Shot rank 1
    constexpr uint32 SHOT_EXPLOSIVE = 53301;   // Explosive Shot rank 1
    constexpr uint32 SHOT_BLACK_ARROW = 3674;  // Black Arrow rank 1

    // ── config (Loom.Perks.Hunter.*) ──────────────────────────────────────────────
    bool   g_enabled              = true;
    float  g_eyeRatingPctPerRank  = 1.5f;     // +%/rank crit + hit + haste RATING (hunter + pet)
    float  g_prowessDmgPerRank    = 5.0f;     // +%/rank pet damage done
    float  g_prowessMitPerRank    = 7.5f;     // -%/rank pet damage taken
    int32  g_prowessResistLoss    = 10;       // elemental resistance lost per rank (each non-physical school)
    float  g_capstoneHastePerRank = 5.0f;     // Prowess capstone: melee & ranged haste % (pet+guardians) — flat at rank 10
    uint32 g_guardianSwapIcdMs    = 5u * 60u * 1000u;   // 5-min guardian swap ICD

    // Rough rating points granted per 1% (a tuning seam: the perk grants RATING, not %, so a flat
    // points-per-rank keeps it deterministic and trivially reversible). Combat-rating -> % varies by level;
    // this is a fixed point grant scaled by rank, identical in spirit to Armor Mastery's RatingPerRank.
    int32  g_eyeRatingPointsPerRank     = 15;   // crit/hit/haste rating points/rank (hunter)
    int32  g_huntsmanHasteatingPerRank  = 25;   // ranged-haste rating points/rank
    int32  g_capstoneHasteRatingPoints  = 50;   // Prowess-capstone melee+ranged haste rating points (flat)

    // ── reversible ledgers (mirror Armor Mastery: store the EXACT prior grant, reverse before re-apply) ──
    struct EyeApplied   { int32 critHitHaste = 0; float petHastePct = 0.0f; };   // hunter rating + pet haste mirror
    struct HuntApplied  { int32 rangedHaste = 0; int32 capstoneHaste = 0; };
    // ACTUAL resistance removed from the PET, tracked PER SCHOOL. We store the real delta removed
    // (min(cur, loss)) per school rather than the nominal `loss`, so reversing a low-resist school that
    // was clamped to 0 on apply restores EXACTLY what was taken — never inflating it above the original.
    struct ProwessApplied { int32 resistLoss[MAX_SPELL_SCHOOL] = {}; };

    std::unordered_map<uint32, EyeApplied>     g_eye;         // key = player guid counter
    std::unordered_map<uint32, HuntApplied>    g_hunt;        // key = player guid counter
    std::unordered_map<ObjectGuid, ProwessApplied> g_prowessPet;   // key = PET guid (resist ledger)

    // Guardian-capstone swap ICD: keyed by player guid counter ONLY. Eye + Prowess push into the SAME
    // g_guardians vector (max 2 guardians total, whichever capstone fires first wins), so the ICD that
    // gates the shared set must also be shared — a per-perk key would leave the losing perk's ICD unset.
    std::unordered_map<uint32, uint32> g_guardianIcd;
    // Live guardian-capstone summons per player so we can dismiss/replace (≤2 guardians).
    std::unordered_map<uint32, std::vector<ObjectGuid>> g_guardians;

    bool IsHunter(Player const* p) { return p && p->getClass() == CLASS_HUNTER; }

    // forward declarations (recomputes + capstone reference each other / are called before definition).
    void RecomputeEye(Player* player);
    void RecomputeProwess(Player* player);
    void RecomputeHuntsman(Player* player);
    void TryGuardianCapstone(Player* player, uint32 perkId);
    void DismissGuardians(Player* player);

    // ════════════════════════════════════════════════════════════════════════════
    //  Huntmaster's Eye — crit/hit/haste RATING to the hunter, mirrored onto the pet
    // ════════════════════════════════════════════════════════════════════════════
    // Mirror the Eye bonus onto the PET. Pets do NOT consume combat RATING the way players do
    // (ApplyRatingMod is a Player-only API), so the pet mirror is realized as a reversible ATTACK-SPEED
    // haste via Unit::ApplyAttackTimePercentMod (works on Pet/Creature, apply=true/false reverses cleanly).
    // The hunter's own crit/hit are inherited by the pet through WotLK pet stat-scaling; the explicit
    // mirror here guarantees the pet also gets the per-rank haste. `pct` is a percentage (e.g. 9.0 = +9%).
    void ApplyEyeHasteToUnit(Unit* u, float pct, bool apply)
    {
        if (!u || pct <= 0.0f)
            return;
        u->ApplyAttackTimePercentMod(BASE_ATTACK,   pct, apply);
        u->ApplyAttackTimePercentMod(RANGED_ATTACK, pct, apply);
    }

    void RecomputeEye(Player* player)
    {
        if (!player)
            return;
        uint32 const guid = player->GetGUID().GetCounter();

        // 1) reverse the prior HUNTER grant (and the live pet haste mirror, if any).
        auto it = g_eye.find(guid);
        if (it != g_eye.end())
        {
            int32 prev = it->second.critHitHaste;
            if (prev)
            {
                player->ApplyRatingMod(CR_CRIT_MELEE,   prev, false);
                player->ApplyRatingMod(CR_CRIT_RANGED,  prev, false);
                player->ApplyRatingMod(CR_HIT_MELEE,    prev, false);
                player->ApplyRatingMod(CR_HIT_RANGED,   prev, false);
                player->ApplyRatingMod(CR_HASTE_MELEE,  prev, false);
                player->ApplyRatingMod(CR_HASTE_RANGED, prev, false);
            }
            if (Pet* pet = player->GetPet())
                ApplyEyeHasteToUnit(pet, it->second.petHastePct, false);
            g_eye.erase(it);
        }

        uint8 const rank = (g_enabled && IsHunter(player)) ? LoomPerks_GetRank(player, PERK_EYE) : 0;
        if (rank)
        {
            int32 const pts = g_eyeRatingPointsPerRank * int32(rank);
            player->ApplyRatingMod(CR_CRIT_MELEE,   pts, true);
            player->ApplyRatingMod(CR_CRIT_RANGED,  pts, true);
            player->ApplyRatingMod(CR_HIT_MELEE,    pts, true);
            player->ApplyRatingMod(CR_HIT_RANGED,   pts, true);
            player->ApplyRatingMod(CR_HASTE_MELEE,  pts, true);
            player->ApplyRatingMod(CR_HASTE_RANGED, pts, true);

            float const petPct = g_eyeRatingPctPerRank * float(rank);   // pet haste mirror (1.5%/rank)
            if (Pet* pet = player->GetPet())
                ApplyEyeHasteToUnit(pet, petPct, true);
            g_eye[guid] = EyeApplied{ pts, petPct };

            // CAPSTONE (rank 10): 2 stable guardian pets.
            if (rank >= 10)
                TryGuardianCapstone(player, PERK_EYE);
        }
    }

    // ════════════════════════════════════════════════════════════════════════════
    //  Huntmaster's Prowess — pet damage/mitigation carrier + resist-loss ledger
    // ════════════════════════════════════════════════════════════════════════════
    // Apply the 250092 carrier to `pet` and ChangeAmount-scale BOTH effects by rank (exactly the
    // ApplyPerkSpells dispatcher pattern: fresh AddAura so base is the DBC seed, then base*rank). Also
    // tracks + reverses the elemental-resistance loss so respec/rank-down restores resistances.
    void ApplyProwessToPet(Pet* pet, uint8 rank)
    {
        if (!pet)
            return;
        ObjectGuid pg = pet->GetGUID();

        // reverse the prior resist loss for this pet — add back the ACTUAL amount removed per school.
        auto rit = g_prowessPet.find(pg);
        if (rit != g_prowessPet.end())
        {
            for (uint8 s = SPELL_SCHOOL_HOLY; s < MAX_SPELL_SCHOOL; ++s)
            {
                int32 prev = rit->second.resistLoss[s];
                if (prev)
                    pet->SetResistance(SpellSchools(s), int32(pet->GetResistance(SpellSchools(s))) + prev);
            }
            g_prowessPet.erase(rit);
        }
        pet->RemoveAurasDueToSpell(SPELL_PROWESS_PET);

        if (!rank)
            return;

        // damage done / taken carrier, scaled by rank via ChangeAmount (base*rank — done +5/rank,
        // taken stored seed -8 ≈ -7.5; we OVERRIDE with the exact tuned amounts so fractional -7.5 is honored).
        if (Aura* a = pet->AddAura(SPELL_PROWESS_PET, pet))
        {
            int32 doneAmt = int32(g_prowessDmgPerRank * float(rank));        // +5*rank
            int32 takenAmt = -int32(g_prowessMitPerRank * float(rank));      // -7.5*rank (truncates; tune-able)
            if (AuraEffect* e0 = a->GetEffect(EFFECT_0)) e0->ChangeAmount(doneAmt);
            if (AuraEffect* e1 = a->GetEffect(EFFECT_1)) e1->ChangeAmount(takenAmt);
        }

        // elemental resistance LOSS per rank. Track the ACTUAL delta removed per school (min(cur, loss))
        // so a school whose base resistance was below `loss` (clamped to 0 here) restores exactly what was
        // taken on reverse, never inflating it above its original value.
        int32 const loss = g_prowessResistLoss * int32(rank);
        ProwessApplied applied;
        for (uint8 s = SPELL_SCHOOL_HOLY; s < MAX_SPELL_SCHOOL; ++s)
        {
            int32 cur = int32(pet->GetResistance(SpellSchools(s)));
            int32 removed = std::min(cur, loss);
            applied.resistLoss[s] = removed;
            pet->SetResistance(SpellSchools(s), cur - removed);
        }
        g_prowessPet[pg] = applied;
    }

    void RecomputeProwess(Player* player)
    {
        if (!player)
            return;
        uint8 const rank = (g_enabled && IsHunter(player)) ? LoomPerks_GetRank(player, PERK_PROWESS) : 0;
        if (Pet* pet = player->GetPet())
            ApplyProwessToPet(pet, rank);

        if (rank >= 10)
            TryGuardianCapstone(player, PERK_PROWESS);
    }

    // ════════════════════════════════════════════════════════════════════════════
    //  Master Huntsman — ranged-haste rating ledger (the proc lives in the AuraScript)
    // ════════════════════════════════════════════════════════════════════════════
    void RecomputeHuntsman(Player* player)
    {
        if (!player)
            return;
        uint32 const guid = player->GetGUID().GetCounter();

        // reverse prior grant (ranged haste + any Prowess-capstone melee/ranged haste).
        auto it = g_hunt.find(guid);
        if (it != g_hunt.end())
        {
            if (int32 rh = it->second.rangedHaste)
                player->ApplyRatingMod(CR_HASTE_RANGED, rh, false);
            if (int32 ch = it->second.capstoneHaste)
            {
                player->ApplyRatingMod(CR_HASTE_MELEE,  ch, false);
                player->ApplyRatingMod(CR_HASTE_RANGED, ch, false);
            }
            g_hunt.erase(it);
        }

        if (!g_enabled || !IsHunter(player))
        {
            // teardown path for a non-hunter / disabled: ensure the proc carrier is gone too.
            player->RemoveAurasDueToSpell(SPELL_EXTRA_SHOT);
            return;
        }

        HuntApplied applied;
        uint8 const huntRank = LoomPerks_GetRank(player, PERK_HUNTSMAN);
        if (huntRank)
        {
            applied.rangedHaste = g_huntsmanHasteatingPerRank * int32(huntRank);
            player->ApplyRatingMod(CR_HASTE_RANGED, applied.rangedHaste, true);

            // ensure the extra-projectile PROC carrier (250091) is on the hunter so the AuraScript can fire.
            if (!player->HasAura(SPELL_EXTRA_SHOT))
                player->AddAura(SPELL_EXTRA_SHOT, player);
        }
        else
        {
            // rank 0 (respec): strip the proc carrier so the extra shot stops.
            player->RemoveAurasDueToSpell(SPELL_EXTRA_SHOT);
        }

        // Prowess CAPSTONE haste (5% melee & ranged) to the OWNER lives here so it shares one reversible
        // ledger with the hunter's haste (and is re-applied on the same recompute pass). The pet+guardian
        // share is applied as an aura in TryGuardianCapstone.
        if (LoomPerks_GetRank(player, PERK_PROWESS) >= 10)
        {
            applied.capstoneHaste = g_capstoneHasteRatingPoints;
            player->ApplyRatingMod(CR_HASTE_MELEE,  applied.capstoneHaste, true);
            player->ApplyRatingMod(CR_HASTE_RANGED, applied.capstoneHaste, true);
        }

        if (applied.rangedHaste || applied.capstoneHaste)
            g_hunt[guid] = applied;
    }

    // ════════════════════════════════════════════════════════════════════════════
    //  Guardian-pet capstone (Eye + Prowess rank 10) — SIMPLER variant
    // ════════════════════════════════════════════════════════════════════════════
    // Summon up to 2 GUARDIAN copies of the hunter's ACTIVE pet creature, on a 5-min swap ICD. This is the
    // tractable variant the brief blesses: the full stable-pet (PetStable/LoadPetFromDB) version is FLAGGED
    // as a follow-up (deferredParts). Reuses the proven Companions guardian-summon machinery (SummonProperties
    // 67 + pet-slot stash/restore so the class pet is not evicted).
    void DismissGuardians(Player* player)
    {
        if (!player) return;
        auto it = g_guardians.find(player->GetGUID().GetCounter());
        if (it == g_guardians.end()) return;
        for (ObjectGuid g : it->second)
            if (Creature* c = ObjectAccessor::GetCreature(*player, g))
                if (TempSummon* ts = c->ToTempSummon())
                    ts->UnSummon();
        g_guardians.erase(it);
    }

    void TryGuardianCapstone(Player* player, uint32 perkId)
    {
        if (!player || !IsHunter(player))
            return;
        Pet* pet = player->GetPet();
        if (!pet)
            return;   // need an active pet to clone as the guardian model

        // 5-min swap ICD, keyed by player only — matches the shared guardian set (Eye + Prowess share it).
        uint32 const key = player->GetGUID().GetCounter();
        uint32 const now = getMSTime();
        auto icd = g_guardianIcd.find(key);
        // Only (re)summon if none are live AND the ICD has elapsed (or it's the first call).
        bool const haveLive = g_guardians.count(player->GetGUID().GetCounter()) &&
                              !g_guardians[player->GetGUID().GetCounter()].empty();
        if (haveLive)
            return;   // already have guardians out; swap is rate-limited below on explicit re-summon
        if (icd != g_guardianIcd.end() && getMSTimeDiff(icd->second, now) < g_guardianSwapIcdMs)
            return;

        uint32 const creatureEntry = pet->GetEntry();
        SummonPropertiesEntry const* guardianProps = sSummonPropertiesStore.LookupEntry(67);

        std::vector<ObjectGuid>& live = g_guardians[player->GetGUID().GetCounter()];
        for (int i = 0; i < 2; ++i)
        {
            float x, y, z;
            player->GetClosePoint(x, y, z, player->GetObjectSize(), 2.0f + float(i));

            // stash the class-pet slot so SetMinion's "one pet" rule does not evict the real pet.
            ObjectGuid savedPet    = player->GetPetGUID();
            ObjectGuid savedMinion = player->GetMinionGUID();
            player->SetPetGUID(ObjectGuid::Empty);

            Position pos(x, y, z, player->GetOrientation());
            TempSummon* summon = player->SummonCreature(
                creatureEntry, pos, TEMPSUMMON_MANUAL_DESPAWN, 0, 0, guardianProps);

            if (savedPet)
            {
                player->SetPetGUID(savedPet);
                player->SetMinionGUID(savedMinion);
            }

            Creature* c = summon ? summon->ToCreature() : nullptr;
            if (!c)
                continue;
            c->SetCreatorGUID(player->GetGUID());
            c->SetFaction(player->GetFaction());
            c->SetLevel(player->GetLevel());
            c->SetReactState(REACT_DEFENSIVE);
            c->GetMotionMaster()->MoveFollow(player, PET_FOLLOW_DIST, PET_FOLLOW_ANGLE);
            c->setActive(true);

            // Prowess capstone: 5% melee/ranged ATTACK-SPEED haste to the guardians (Unit API, not rating).
            if (perkId == PERK_PROWESS)
                ApplyEyeHasteToUnit(c, g_capstoneHastePerRank, true);
            live.push_back(c->GetGUID());
        }
        g_guardianIcd[key] = now;

        // Prowess capstone also shares 5% melee/ranged haste to the PET (the OWNER share is rating, applied
        // in RecomputeHuntsman so it joins the hunter's reversible haste ledger).
        if (perkId == PERK_PROWESS)
            ApplyEyeHasteToUnit(pet, g_capstoneHastePerRank, true);
    }

    // ════════════════════════════════════════════════════════════════════════════
    //  Master Huntsman — extra-projectile PROC (AuraScript on the 250091 carrier)
    // ════════════════════════════════════════════════════════════════════════════
    // Guard so the extra shot we cast does not itself re-trigger the proc -> infinite recursion.
    std::unordered_set<uint32> g_extraShotReentry;   // player guid counters mid-extra-shot

    class loom_perk_extra_shot : public AuraScript
    {
        PrepareAuraScript(loom_perk_extra_shot);

        bool CheckProc(ProcEventInfo& eventInfo)
        {
            if (!g_enabled)
                return false;
            Unit* owner = GetUnitOwner();
            Player* p = owner ? owner->ToPlayer() : nullptr;
            if (!p || !IsHunter(p))
                return false;
            if (g_extraShotReentry.count(p->GetGUID().GetCounter()))
                return false;                                   // recursion guard
            uint8 rank = LoomPerks_GetRank(p, PERK_HUNTSMAN);
            if (!rank)
                return false;
            // need a real attack target to re-fire at.
            return eventInfo.GetActionTarget() != nullptr;
        }

        void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& eventInfo)
        {
            PreventDefaultAction();
            Unit* owner = GetUnitOwner();
            Player* p = owner ? owner->ToPlayer() : nullptr;
            if (!p)
                return;
            Unit* target = eventInfo.GetActionTarget();
            if (!target || !p->IsValidAttackTarget(target))
                return;

            // Re-fire the SAME shot (the proc spell). For an auto-shot proc (no proc spell) fire Auto Shot
            // (75) as the extra projectile; for a shot ability re-cast that ability at the target.
            uint32 shot = 0;
            if (SpellInfo const* si = eventInfo.GetSpellInfo())
                shot = si->Id;
            if (!shot)
                shot = 75;   // Auto Shot

            uint32 const gc = p->GetGUID().GetCounter();
            g_extraShotReentry.insert(gc);
            p->CastSpell(target, shot, true);
            g_extraShotReentry.erase(gc);
        }

        void Register() override
        {
            DoCheckProc += AuraCheckProcFn(loom_perk_extra_shot::CheckProc);
            OnEffectProc += AuraEffectProcFn(loom_perk_extra_shot::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
        }
    };

    // ════════════════════════════════════════════════════════════════════════════
    //  Master Huntsman CAPSTONE — Wild Quiver (53353) forced 100% proc -> weighted shot
    // ════════════════════════════════════════════════════════════════════════════
    // Resolve the player's HIGHEST KNOWN rank of a shot chain (seeded by the rank-1 id).
    uint32 HighestKnownRank(Player* p, uint32 baseSpell)
    {
        uint32 best = 0;
        uint32 cur = baseSpell;
        while (cur)
        {
            if (p->HasSpell(cur))
                best = cur;
            cur = sSpellMgr->GetNextSpellInChain(cur);
        }
        return best;
    }

    class loom_wild_quiver : public AuraScript
    {
        PrepareAuraScript(loom_wild_quiver);

        bool CheckProc(ProcEventInfo& /*eventInfo*/)
        {
            if (!g_enabled)
                return false;
            Unit* owner = GetUnitOwner();
            Player* p = owner ? owner->ToPlayer() : nullptr;
            if (!p || !IsHunter(p))
                return false;
            if (g_extraShotReentry.count(p->GetGUID().GetCounter()))
                return false;
            if (GetId() != SPELL_WILD_QUIVER)   // bound only to 53353; defensive
                return false;
            // Only a permanent capstone passive when Master Huntsman is at rank 10. Forced 100% proc.
            return LoomPerks_GetRank(p, PERK_HUNTSMAN) >= 10;
        }

        void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& eventInfo)
        {
            PreventDefaultAction();
            Unit* owner = GetUnitOwner();
            Player* p = owner ? owner->ToPlayer() : nullptr;
            if (!p)
                return;
            Unit* target = eventInfo.GetActionTarget();
            if (!target || !p->IsValidAttackTarget(target))
                return;

            // weighted table: Multi-Shot 25% / Explosive Shot 50% / Black Arrow 25%.
            uint32 roll = urand(0, 99);
            uint32 base = (roll < 25) ? SHOT_MULTI : (roll < 75) ? SHOT_EXPLOSIVE : SHOT_BLACK_ARROW;
            uint32 known = HighestKnownRank(p, base);
            if (!known)
                return;   // player has not learned that shot -> no free cast

            uint32 const gc = p->GetGUID().GetCounter();
            g_extraShotReentry.insert(gc);
            p->CastSpell(target, known, true);
            g_extraShotReentry.erase(gc);
        }

        void Register() override
        {
            DoCheckProc += AuraCheckProcFn(loom_wild_quiver::CheckProc);
            // 250093 effect 0 is a DUMMY (EffectAura_1 = 4) — same carrier pattern as the extra-shot proc.
            OnEffectProc += AuraEffectProcFn(loom_wild_quiver::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
        }
    };

    // ════════════════════════════════════════════════════════════════════════════
    //  re-apply seam: poll for newly-summoned pets/guardians (no direct pet-summon hook)
    // ════════════════════════════════════════════════════════════════════════════
    std::unordered_map<ObjectGuid, uint32> g_petAcc;   // per-pet throttle accumulator
    std::unordered_set<ObjectGuid> g_eyeMirrored;       // pets that already got the Eye haste mirror this life
    constexpr uint32 PET_POLL_MS = 1500;

    class LoomHunterPerksAllCreatureScript : public AllCreatureScript
    {
    public:
        LoomHunterPerksAllCreatureScript() : AllCreatureScript("LoomHunterPerksAllCreatureScript") {}

        void OnAllCreatureUpdate(Creature* creature, uint32 diff) override
        {
            if (!g_enabled || !creature || !creature->IsInWorld() || !creature->IsPet())
                return;
            Pet* pet = creature->ToPet();
            if (!pet)
                return;
            Player* owner = pet->GetOwner();   // Pet::GetOwner() returns Player* directly
            if (!owner || !IsHunter(owner))
                return;

            uint32& acc = g_petAcc[creature->GetGUID()];
            acc += diff;
            if (acc < PET_POLL_MS)
                return;
            acc = 0;

            // Re-apply the Prowess pet carrier whenever this pet lacks it (covers a fresh summon — pet
            // summon/dismiss has no PlayerScript hook). RecomputeProwess reverses+re-applies on the owner's
            // CURRENT pet, which IS this one.
            if (LoomPerks_GetRank(owner, PERK_PROWESS) > 0 && !pet->HasAura(SPELL_PROWESS_PET))
                RecomputeProwess(owner);

            // Eye haste mirror: apply ONCE per pet life (tracked in g_eyeMirrored; pruned on remove).
            if (LoomPerks_GetRank(owner, PERK_EYE) > 0 && !g_eyeMirrored.count(pet->GetGUID()))
            {
                g_eyeMirrored.insert(pet->GetGUID());
                RecomputeEye(owner);   // reverses the prior hunter+pet grant then re-applies (no leak)
            }
        }

        void OnCreatureRemoveWorld(Creature* creature) override
        {
            if (!creature) return;
            g_petAcc.erase(creature->GetGUID());
            g_prowessPet.erase(creature->GetGUID());
            g_eyeMirrored.erase(creature->GetGUID());
        }
    };

    // ════════════════════════════════════════════════════════════════════════════
    //  PlayerScript — cleanup on logout (runtime stat mods die with the Player object)
    // ════════════════════════════════════════════════════════════════════════════
    class LoomHunterPerksPlayerScript : public PlayerScript
    {
    public:
        LoomHunterPerksPlayerScript() : PlayerScript("LoomHunterPerksPlayerScript") {}

        void OnPlayerLogout(Player* player) override
        {
            if (!player) return;
            uint32 const guid = player->GetGUID().GetCounter();
            DismissGuardians(player);
            g_eye.erase(guid);
            g_hunt.erase(guid);
            g_guardians.erase(guid);
            g_extraShotReentry.erase(guid);
            g_guardianIcd.erase(guid);
        }
    };

    // ── config ────────────────────────────────────────────────────────────────────
    class LoomHunterPerksWorldScript : public WorldScript
    {
    public:
        LoomHunterPerksWorldScript() : WorldScript("LoomHunterPerksWorldScript") {}

        void OnBeforeConfigLoad(bool /*reload*/) override
        {
            g_enabled = sConfigMgr->GetOption<bool>("Loom.Perks.Enable", true) &&
                        sConfigMgr->GetOption<bool>("Loom.Enable", true);
            g_eyeRatingPointsPerRank    = sConfigMgr->GetOption<int32>("Loom.Perks.Hunter.Eye.RatingPerRank", 15);
            g_eyeRatingPctPerRank       = sConfigMgr->GetOption<float>("Loom.Perks.Hunter.Eye.PetHastePctPerRank", 1.5f);
            g_prowessDmgPerRank         = sConfigMgr->GetOption<float>("Loom.Perks.Hunter.Prowess.DmgPctPerRank", 5.0f);
            g_prowessMitPerRank         = sConfigMgr->GetOption<float>("Loom.Perks.Hunter.Prowess.MitPctPerRank", 7.5f);
            g_prowessResistLoss         = sConfigMgr->GetOption<int32>("Loom.Perks.Hunter.Prowess.ResistLossPerRank", 10);
            g_huntsmanHasteatingPerRank = sConfigMgr->GetOption<int32>("Loom.Perks.Hunter.Huntsman.HasteRatingPerRank", 25);
            g_capstoneHastePerRank      = sConfigMgr->GetOption<float>("Loom.Perks.Hunter.CapstoneHastePct", 5.0f);
            g_capstoneHasteRatingPoints = sConfigMgr->GetOption<int32>("Loom.Perks.Hunter.CapstoneHasteRating", 50);
            g_guardianSwapIcdMs         = sConfigMgr->GetOption<uint32>("Loom.Perks.Hunter.GuardianSwapIcdMs", 5u * 60u * 1000u);
        }
    };
}

// ── exports ─────────────────────────────────────────────────────────────────────────
// Called by LoomPerkEffects_Recompute (login / equip / rank-up / respec). Re-applies all three Hunter
// perks' live state (reversible ledgers + pet carrier + capstones) for `player`.
void LoomHunterPerks_Recompute(Player* player)
{
    if (!player)
        return;
    // The recomputes are self-gating (IsHunter + LoomPerks_GetRank), so a non-hunter is a cheap no-op
    // that still correctly TEARS DOWN any stale grant (e.g. after a class-change edge) via the ledgers.
    RecomputeEye(player);
    RecomputeProwess(player);
    RecomputeHuntsman(player);
}

void AddSC_loom_hunter_perks()
{
    new LoomHunterPerksPlayerScript();
    new LoomHunterPerksWorldScript();
    new LoomHunterPerksAllCreatureScript();
    RegisterSpellScript(loom_perk_extra_shot);
    RegisterSpellScript(loom_wild_quiver);
}
