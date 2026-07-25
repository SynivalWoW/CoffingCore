/*
 * mod-loom-loot — LoomAffixEffects.cpp   (B2: proc/effect affixes)
 *
 * Most affixes are NAMING-ONLY: the native forged-tier ItemRandomSuffix carries their
 * stats and this file never touches them. A small set instead GRANT a scripted effect
 * aura on equip. This file is the effect layer for those:
 *
 *   LoomAffixEffects_Recompute(player)  — called from mod_loom_loot.cpp's login / equip /
 *       unequip hooks. Walks the equipped set, aggregates each effectKind's strength
 *       (per instance = maxPct/8 * rank, summed, capped 100), then grants/removes the
 *       carrier auras "remove-prior-then-apply-fresh" (mirrors LoomPerkEffects_Recompute).
 *
 *   Double Shot (carrier 611000)  — a passive DUMMY proc aura (DBC ProcTypeMask = ranged).
 *       Its AuraScript rolls the aggregated chance and, on success, fires ONE free ranged
 *       weapon hit (custom spell 611010). AddExtraAttacks is MELEE-ONLY on this core
 *       (Unit::AttackerStateUpdate early-returns for ranged), so a triggered ranged cast is
 *       the correct free-shot mechanism — NOT the perk's AddExtraAttacks(1).
 *
 *   Spell Effectiveness (carrier 611001)  — a passive aura carrying, at the SAME amount on
 *       all three effects: EFFECT_0 = +% spell damage (all schools), EFFECT_1 = +% healing,
 *       EFFECT_2 = DUMMY marker read by the +duration hook below.
 *
 *   LoomAffix_DurationScaler  — an AllSpellScript on the existing ScriptMgr hook
 *       OnCalcMaxDuration (NO core edit / NO core recompile). Reads the caster's Spell
 *       Effectiveness marker (611001 EFFECT_2) and lengthens every player-cast aura by that
 *       percent — so DoTs tick more and buffs/debuffs last longer. Stock 3.3.5 has no
 *       positive SPELL_AURA_MOD_DURATION path (Unit::ModSpellDuration's positive branch is
 *       empty), which is exactly why the script hook is the correct lever.
 */
#include "Config.h"
#include "DatabaseEnv.h"
#include "Item.h"
#include "ItemTemplate.h"
#include "Log.h"
#include "Player.h"
#include "Random.h"
#include "ScriptMgr.h"
#include "AllSpellScript.h"
#include "SpellAuraEffects.h"
#include "SpellAuras.h"
#include "Spell.h"
#include "SpellInfo.h"
#include "SpellScript.h"
#include "Timer.h"
#include "Util.h"
#include "mod_loom_loot.h"

#include <algorithm>
#include <mutex>
#include <unordered_map>
#include <unordered_set>

// Cross-module (mod-dualclass): is the character an enabled dual-class, and what are
// its two classes? Forward-declared (external linkage) — defined in
// mod-dualclass/src/DualClassInfoApi.cpp; resolves at final worldserver link.
bool DualClassInfo_Get(uint32 guidLow, uint8& primaryOut, uint8& secondaryOut);
// Crossfire payload: a random unlocked cloned-signature spell to free-cast (0 = none).
uint32 DualClassInfo_GetRandomSignature(uint32 guidLow, uint8 level);
// Mercurial: is spellId one of the character's cloned dual-class signatures?
bool DualClassInfo_IsSignature(uint32 guidLow, uint32 spellId);

namespace
{
    // Custom spell ids (611xxx affix-effect band; authored in
    // mod_loom_loot_affix_spell_dbc.sql, dual-targeted into the client Spell.dbc).
    constexpr uint32 SPELL_AFFIX_DOUBLE_SHOT = 611000; // passive DUMMY proc carrier (ranged)
    constexpr uint32 SPELL_AFFIX_SPELL_EFF   = 611001; // passive +%dmg / +%heal / +duration marker
    constexpr uint32 SPELL_AFFIX_FREE_SHOT   = 611010; // instant ranged weapon-damage (fired on proc)
    constexpr uint32 SPELL_AFFIX_TWINSOUL    = 611002; // dual-class: +off-class stat (3 MOD_STAT effects)
    constexpr uint32 SPELL_AFFIX_CROSSFIRE   = 611004; // dual-class: passive DUMMY proc (on offensive ability)
    constexpr uint32 SPELL_AFFIX_MERCURIAL   = 611007; // dual-class: passive DUMMY proc (refund signature cost)
    constexpr uint32 SPELL_AFFIX_SIGIL       = 611006; // dual-class: ADD_PCT_MODIFIER carrier (-cost/-cooldown of signatures)
    // Role affixes — passive set-live percent carriers + the Wrath proc.
    constexpr uint32 SPELL_AFFIX_VICIOUS     = 611020; // DPS: +% damage done
    constexpr uint32 SPELL_AFFIX_STALWART    = 611021; // TANK: -% damage taken (amount set NEGATIVE)
    constexpr uint32 SPELL_AFFIX_FORTITUDE   = 611022; // TANK: +% max health
    constexpr uint32 SPELL_AFFIX_BLESSED     = 611023; // HEALER: +% healing done
    constexpr uint32 SPELL_AFFIX_RENEWAL     = 611024; // HEALER: +% healing received
    constexpr uint32 SPELL_AFFIX_WRATH       = 611025; // DPS: DUMMY proc carrier (on dealing damage)
    constexpr uint32 SPELL_AFFIX_WRATH_BURST = 611026; // DPS: arcane damage payload cast on proc
    constexpr uint32 SPELL_AFFIX_PANOPLY     = 611027; // dual-class SET: +% dmg + healing done carrier (escalated)

    // "Of the Twinsoul" grants the OFF-class's KEY primary stat. Map a class id to the
    // TWINSOUL carrier's effect index: EFFECT_0 = Strength, EFFECT_1 = Agility,
    // EFFECT_2 = Intellect (authored to match in mod_loom_loot_affix_spell_dbc.sql).
    // STR: Warrior/Paladin/DK · AGI: Hunter/Rogue · INT: Priest/Shaman/Mage/Warlock/Druid.
    inline uint8 TwinsoulStatEffect(uint8 classId)
    {
        switch (classId)
        {
            case 1: case 2: case 6:            return 0; // Strength
            case 3: case 4:                    return 1; // Agility
            default:                           return 2; // Intellect (5/7/8/9/11)
        }
    }

    // The actual Stats enum for a class's key stat (for reading the primary stat value
    // in Discipline of Convergence). Matches TwinsoulStatEffect's STR/AGI/INT split.
    inline Stats TwinsoulStatEnum(uint8 classId)
    {
        switch (classId)
        {
            case 1: case 2: case 6:            return STAT_STRENGTH;
            case 3: case 4:                    return STAT_AGILITY;
            default:                           return STAT_INTELLECT;
        }
    }

    // Per-player aggregated Double-Shot proc chance (0..100), keyed by GUID counter. Read
    // by the proc AuraScript's CheckProc (the single shared carrier can't hold a per-item
    // rank, so the recompute pre-aggregates the chance here). Guarded by its own mutex —
    // NOT g_LoomMutex (LoomLoot_GetItemAffixes self-locks that; re-entering it would deadlock).
    std::mutex                          g_affixEffMutex;
    std::unordered_map<uint32, uint32>  g_doubleShotChance;

    // Short script-side internal cooldown on the free shot (ms), avoids needing a spell_proc
    // Cooldown row and stops a burst of ranged ticks all proccing in the same frame.
    constexpr uint32 FREE_SHOT_ICD_MS = 250;
    std::unordered_map<uint32, uint32>  g_freeShotLastMs;

    // Crossfire: per-player aggregated proc chance (read by its AuraScript), a short ICD,
    // and a reentrancy guard so the free-cast signature can't re-trigger Crossfire.
    std::mutex                          g_crossfireMutex;
    std::unordered_map<uint32, uint32>  g_crossfireChance;
    std::unordered_map<uint32, uint32>  g_crossfireLastMs;
    std::unordered_set<uint32>          g_crossfireCasting;   // guids mid free-cast
    constexpr uint32 CROSSFIRE_ICD_MS = 1500;

    // Mercurial: per-player aggregated refund chance + a short ICD.
    std::mutex                          g_mercurialMutex;
    std::unordered_map<uint32, uint32>  g_mercurialChance;
    std::unordered_map<uint32, uint32>  g_mercurialLastMs;
    constexpr uint32 MERCURIAL_ICD_MS = 500;

    // Wrath (DPS proc): per-player aggregated chance + a short ICD.
    std::mutex                          g_wrathMutex;
    std::unordered_map<uint32, uint32>  g_wrathChance;
    std::unordered_map<uint32, uint32>  g_wrathLastMs;
    constexpr uint32 WRATH_ICD_MS = 400;

    // Grant/refresh a passive percent-carrier aura and set EFFECT_0's amount live (remove-
    // then-apply-fresh so it never compounds). amount 0 removes it. Used by the role passives.
    void ApplySetLiveAura(Player* p, uint32 spellId, int32 amount)
    {
        p->RemoveAurasDueToSpell(spellId);
        if (amount != 0)
            if (Aura* a = p->AddAura(spellId, p))
                if (AuraEffect* e = a->GetEffect(EFFECT_0))
                    e->ChangeAmount(amount);
    }

    // strength of one affix instance at its rank: maxPct/8 * rank, rank clamped 1..8.
    inline uint32 AffixEffectAmount(uint16 maxPct, uint8 rank)
    {
        uint8 const r = std::min<uint8>(8, std::max<uint8>(1, rank));
        return (uint32(maxPct) * uint32(r)) / 8u;
    }
}

// ── the proc carrier ─────────────────────────────────────────────────────────────────
class spell_loom_affix_double_shot : public AuraScript
{
    PrepareAuraScript(spell_loom_affix_double_shot);

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Player* p = GetUnitOwner() ? GetUnitOwner()->ToPlayer() : nullptr;
        if (!p)
            return false;

        // Recursion guard: the free shot is itself a ranged-class spell and would match the
        // carrier's ranged ProcTypeMask — never let it re-arm the proc.
        if (SpellInfo const* si = eventInfo.GetSpellInfo())
            if (si->Id == SPELL_AFFIX_FREE_SHOT)
                return false;

        // Script-side ICD.
        uint32 const guid = p->GetGUID().GetCounter();
        uint32 const now  = getMSTime();
        auto const it = g_freeShotLastMs.find(guid);
        if (it != g_freeShotLastMs.end() && getMSTimeDiff(it->second, now) < FREE_SHOT_ICD_MS)
            return false;

        uint32 const chance = LoomAffix_GetDoubleShotChance(p);
        if (!chance)
            return false;
        return roll_chance_i(int32(std::min<uint32>(chance, 100)));
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Player* p = GetUnitOwner() ? GetUnitOwner()->ToPlayer() : nullptr;
        Unit*   victim = eventInfo.GetProcTarget();
        if (!p || !victim || !p->IsValidAttackTarget(victim))
            return;
        p->CastSpell(victim, SPELL_AFFIX_FREE_SHOT, true);   // triggered free ranged shot
        g_freeShotLastMs[p->GetGUID().GetCounter()] = getMSTime();
    }

    void Register() override
    {
        DoCheckProc  += AuraCheckProcFn(spell_loom_affix_double_shot::CheckProc);
        OnEffectProc += AuraEffectProcFn(spell_loom_affix_double_shot::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ── Crossfire (dual-class): on an offensive ability, free-cast a random signature ─────
class spell_loom_affix_crossfire : public AuraScript
{
    PrepareAuraScript(spell_loom_affix_crossfire);

    bool CheckProc(ProcEventInfo& /*eventInfo*/)
    {
        Player* p = GetUnitOwner() ? GetUnitOwner()->ToPlayer() : nullptr;
        if (!p)
            return false;
        uint32 const guid = p->GetGUID().GetCounter();
        // Reentrancy guard — the free-cast signature is itself an offensive ability and
        // would re-arm Crossfire; never let a free-cast recurse.
        {
            std::lock_guard<std::mutex> lk(g_crossfireMutex);
            if (g_crossfireCasting.count(guid))
                return false;
        }
        uint32 const now = getMSTime();
        auto const it = g_crossfireLastMs.find(guid);
        if (it != g_crossfireLastMs.end() && getMSTimeDiff(it->second, now) < CROSSFIRE_ICD_MS)
            return false;
        uint32 const chance = LoomAffix_GetCrossfireChance(p);
        if (!chance)
            return false;
        return roll_chance_i(int32(std::min<uint32>(chance, 100)));
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Player* p = GetUnitOwner() ? GetUnitOwner()->ToPlayer() : nullptr;
        if (!p)
            return;
        uint32 const guid = p->GetGUID().GetCounter();
        uint32 const sig = DualClassInfo_GetRandomSignature(guid, p->GetLevel());
        if (!sig)
            return;
        Unit* target = eventInfo.GetProcTarget();
        {
            std::lock_guard<std::mutex> lk(g_crossfireMutex);
            g_crossfireCasting.insert(guid);
        }
        // free-cast the signature at the proc target if hostile, else on self (buffs).
        if (target && p->IsValidAttackTarget(target))
            p->CastSpell(target, sig, true);
        else
            p->CastSpell(p, sig, true);
        {
            std::lock_guard<std::mutex> lk(g_crossfireMutex);
            g_crossfireCasting.erase(guid);
        }
        g_crossfireLastMs[guid] = getMSTime();
    }

    void Register() override
    {
        DoCheckProc  += AuraCheckProcFn(spell_loom_affix_crossfire::CheckProc);
        OnEffectProc += AuraEffectProcFn(spell_loom_affix_crossfire::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ── Mercurial Reserve (dual-class): chance to refund a signature's resource cost ──────
class spell_loom_affix_mercurial : public AuraScript
{
    PrepareAuraScript(spell_loom_affix_mercurial);

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Player* p = GetUnitOwner() ? GetUnitOwner()->ToPlayer() : nullptr;
        if (!p)
            return false;
        SpellInfo const* si = eventInfo.GetSpellInfo();
        if (!si || !DualClassInfo_IsSignature(p->GetGUID().GetCounter(), si->Id))
            return false;                                     // only our dual-class signatures
        uint32 const guid = p->GetGUID().GetCounter();
        uint32 const now  = getMSTime();
        auto const it = g_mercurialLastMs.find(guid);
        if (it != g_mercurialLastMs.end() && getMSTimeDiff(it->second, now) < MERCURIAL_ICD_MS)
            return false;
        uint32 const chance = LoomAffix_GetMercurialChance(p);
        if (!chance)
            return false;
        return roll_chance_i(int32(std::min<uint32>(chance, 100)));
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Player* p = GetUnitOwner() ? GetUnitOwner()->ToPlayer() : nullptr;
        SpellInfo const* si = eventInfo.GetSpellInfo();
        Spell const* s = eventInfo.GetProcSpell();
        if (!p || !si)
            return;
        // Refund what was ACTUALLY paid into the SAME pool it came from. For a rune-cost
        // signature (PowerType RUNE) GetPowerCost() is 0 — the rune cost isn't a scalar —
        // so this is a harmless no-op there (runes recycle on their own cooldown).
        int32 const cost = s ? s->GetPowerCost() : 0;
        if (cost > 0)
            p->ModifyPower(Powers(si->PowerType), +cost);
        g_mercurialLastMs[p->GetGUID().GetCounter()] = getMSTime();
    }

    void Register() override
    {
        DoCheckProc  += AuraCheckProcFn(spell_loom_affix_mercurial::CheckProc);
        OnEffectProc += AuraEffectProcFn(spell_loom_affix_mercurial::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ── Wrath (DPS role affix): chance on dealing damage to unleash an arcane burst ───────
class spell_loom_affix_wrath : public AuraScript
{
    PrepareAuraScript(spell_loom_affix_wrath);

    bool CheckProc(ProcEventInfo& eventInfo)
    {
        Player* p = GetUnitOwner() ? GetUnitOwner()->ToPlayer() : nullptr;
        if (!p)
            return false;
        // don't let the burst re-arm itself.
        if (SpellInfo const* si = eventInfo.GetSpellInfo())
            if (si->Id == SPELL_AFFIX_WRATH_BURST)
                return false;
        uint32 const guid = p->GetGUID().GetCounter();
        uint32 const now  = getMSTime();
        auto const it = g_wrathLastMs.find(guid);
        if (it != g_wrathLastMs.end() && getMSTimeDiff(it->second, now) < WRATH_ICD_MS)
            return false;
        uint32 const chance = LoomAffix_GetWrathChance(p);
        if (!chance)
            return false;
        return roll_chance_i(int32(std::min<uint32>(chance, 100)));
    }

    void HandleProc(AuraEffect const* /*aurEff*/, ProcEventInfo& eventInfo)
    {
        PreventDefaultAction();
        Player* p = GetUnitOwner() ? GetUnitOwner()->ToPlayer() : nullptr;
        Unit*   victim = eventInfo.GetProcTarget();
        if (!p || !victim || !p->IsValidAttackTarget(victim))
            return;
        p->CastSpell(victim, SPELL_AFFIX_WRATH_BURST, true);
        g_wrathLastMs[p->GetGUID().GetCounter()] = getMSTime();
    }

    void Register() override
    {
        DoCheckProc  += AuraCheckProcFn(spell_loom_affix_wrath::CheckProc);
        OnEffectProc += AuraEffectProcFn(spell_loom_affix_wrath::HandleProc, EFFECT_0, SPELL_AURA_DUMMY);
    }
};

// ── the +% aura-duration hook (no core edit; existing ScriptMgr seam) ──────────────────
class LoomAffix_DurationScaler : public AllSpellScript
{
public:
    LoomAffix_DurationScaler()
        : AllSpellScript("LoomAffix_DurationScaler", { ALLSPELLHOOK_ON_CALC_MAX_DURATION }) {}

    void OnCalcMaxDuration(Aura const* aura, int32& maxDuration) override
    {
        if (maxDuration <= 0)                                 // permanent / passive / instant -> skip
            return;
        Unit* caster = aura->GetCaster();
        if (!caster || caster->GetTypeId() != TYPEID_PLAYER)  // only player-cast auras scale
            return;
        // EFFECT_2 of the Spell-Effectiveness carrier is a DUMMY marker whose amount is the
        // aggregated +duration %. Absent => no scaling (common path, ~3 branches).
        if (AuraEffect const* m = caster->GetAuraEffect(SPELL_AFFIX_SPELL_EFF, EFFECT_2))
        {
            int32 const pct = m->GetAmount();
            if (pct != 0)
                AddPct(maxDuration, pct);                     // maxDuration += maxDuration * pct/100
        }
    }
};

// ── exports ────────────────────────────────────────────────────────────────────────
uint32 LoomAffix_GetDoubleShotChance(Player* player)
{
    if (!player)
        return 0;
    std::lock_guard<std::mutex> lk(g_affixEffMutex);
    auto const it = g_doubleShotChance.find(player->GetGUID().GetCounter());
    return it != g_doubleShotChance.end() ? it->second : 0;
}

uint32 LoomAffix_GetCrossfireChance(Player* player)
{
    if (!player)
        return 0;
    std::lock_guard<std::mutex> lk(g_crossfireMutex);
    auto const it = g_crossfireChance.find(player->GetGUID().GetCounter());
    return it != g_crossfireChance.end() ? it->second : 0;
}

uint32 LoomAffix_GetMercurialChance(Player* player)
{
    if (!player)
        return 0;
    std::lock_guard<std::mutex> lk(g_mercurialMutex);
    auto const it = g_mercurialChance.find(player->GetGUID().GetCounter());
    return it != g_mercurialChance.end() ? it->second : 0;
}

uint32 LoomAffix_GetWrathChance(Player* player)
{
    if (!player)
        return 0;
    std::lock_guard<std::mutex> lk(g_wrathMutex);
    auto const it = g_wrathChance.find(player->GetGUID().GetCounter());
    return it != g_wrathChance.end() ? it->second : 0;
}

uint32 LoomLoot_GetAffixEffectAmount(Player* player, uint8 effectKind)
{
    if (!player || !effectKind)
        return 0;
    uint32 total = 0;
    for (uint8 slot = EQUIPMENT_SLOT_START; slot < EQUIPMENT_SLOT_END; ++slot)
    {
        Item* item = player->GetItemByPos(INVENTORY_SLOT_BAG_0, slot);
        if (!item)
            continue;
        LoomItemAffixRoll const* roll = LoomLoot_GetItemAffixes(item->GetGUID().GetCounter());
        if (!roll)
            continue;
        for (LoomAffixInstance const& a : roll->affixes)
        {
            if (LoomLoot_IsAbsorbedAffix(a))
                continue;
            uint8  ek = 0;
            uint16 mp = 0;
            if (a.kind == LOOM_AFFIX_PREFIX)
            {
                if (LoomAffixPrefix const* p = LoomLoot_FindPrefix(a.affixId)) { ek = p->effectKind; mp = p->maxPct; }
            }
            else if (a.kind == LOOM_AFFIX_SUFFIX)
            {
                if (LoomAffixSuffix const* s = LoomLoot_FindSuffix(a.affixId)) { ek = s->effectKind; mp = s->maxPct; }
            }
            if (ek == effectKind && mp)
                total += AffixEffectAmount(mp, a.rank);
        }
    }
    return total;
}

void LoomAffixEffects_Recompute(Player* player)
{
    if (!player || !g_LoomConfig.Enable || !g_LoomConfig.AffixesEnable)
        return;

    // 1) aggregate effect strength across every equipped item's affixes.
    uint32 doubleShotChance = 0;   // Double Shot: summed proc chance
    uint32 spellEffPct      = 0;   // Spell Effectiveness: summed % (dmg == heal == duration)
    uint32 twinsoulAmount   = 0;   // Of the Twinsoul: summed flat off-class stat
    uint32 convergencePct   = 0;   // Discipline of Convergence: summed % of primary stat -> off-class
    uint32 crossfireChance  = 0;   // Crossfire: summed proc chance
    uint32 mercurialChance  = 0;   // Mercurial Reserve: summed refund proc chance
    uint32 sigilPct         = 0;   // Sigil of the Second Self: summed -% signature cost & cooldown
    // role affixes
    uint32 viciousPct = 0, wrathChance = 0, stalwartPct = 0, fortitudePct = 0, blessedPct = 0, renewalPct = 0;
    // Panoply (dual-class SET): count equipped pieces + sum their per-piece amounts (escalated below).
    uint32 panoplyCount = 0, panoplySum = 0;

    for (uint8 slot = EQUIPMENT_SLOT_START; slot < EQUIPMENT_SLOT_END; ++slot)
    {
        Item* item = player->GetItemByPos(INVENTORY_SLOT_BAG_0, slot);
        if (!item)
            continue;
        // GetItemAffixes self-locks g_LoomMutex and returns a pointer into the cache. This
        // recompute runs on the world thread (login/equip/unequip), same thread that mutates
        // the cache, so the pointer stays valid for this scope. Do NOT hold g_LoomMutex here.
        LoomItemAffixRoll const* roll = LoomLoot_GetItemAffixes(item->GetGUID().GetCounter());
        if (!roll)
            continue;
        for (LoomAffixInstance const& a : roll->affixes)
        {
            if (LoomLoot_IsAbsorbedAffix(a))
                continue;
            uint8  effKind = 0;
            uint16 maxPct  = 0;
            if (a.kind == LOOM_AFFIX_PREFIX)
            {
                if (LoomAffixPrefix const* p = LoomLoot_FindPrefix(a.affixId)) { effKind = p->effectKind; maxPct = p->maxPct; }
            }
            else if (a.kind == LOOM_AFFIX_SUFFIX)
            {
                if (LoomAffixSuffix const* s = LoomLoot_FindSuffix(a.affixId)) { effKind = s->effectKind; maxPct = s->maxPct; }
            }
            if (!effKind || !maxPct)
                continue;
            uint32 const amt = AffixEffectAmount(maxPct, a.rank);
            if (effKind == LOOM_AFX_EFFECT_DOUBLE_SHOT)      doubleShotChance += amt;
            else if (effKind == LOOM_AFX_EFFECT_SPELL_EFF)   spellEffPct      += amt;
            else if (effKind == LOOM_AFX_EFFECT_TWINSOUL)    twinsoulAmount   += amt;
            else if (effKind == LOOM_AFX_EFFECT_CONVERGENCE) convergencePct   += amt;
            else if (effKind == LOOM_AFX_EFFECT_CROSSFIRE)   crossfireChance  += amt;
            else if (effKind == LOOM_AFX_EFFECT_MERCURIAL)   mercurialChance  += amt;
            else if (effKind == LOOM_AFX_EFFECT_SIGIL)       sigilPct         += amt;
            else if (effKind == LOOM_AFX_EFFECT_VICIOUS)     viciousPct       += amt;
            else if (effKind == LOOM_AFX_EFFECT_WRATH)       wrathChance      += amt;
            else if (effKind == LOOM_AFX_EFFECT_STALWART)    stalwartPct      += amt;
            else if (effKind == LOOM_AFX_EFFECT_FORTITUDE)   fortitudePct     += amt;
            else if (effKind == LOOM_AFX_EFFECT_BLESSED)     blessedPct       += amt;
            else if (effKind == LOOM_AFX_EFFECT_RENEWAL)     renewalPct       += amt;
            else if (effKind == LOOM_AFX_EFFECT_PANOPLY)   { panoplySum += amt; ++panoplyCount; }
            // TWIN_BANNERS (16) is read directly by mod-dualclass's ScanForSource — not here.
        }
    }
    // role-affix caps: damage-taken reduction capped harder to avoid near-immunity.
    viciousPct   = std::min<uint32>(viciousPct, 100);
    wrathChance  = std::min<uint32>(wrathChance, 100);
    stalwartPct  = std::min<uint32>(stalwartPct, 50);
    fortitudePct = std::min<uint32>(fortitudePct, 100);
    blessedPct   = std::min<uint32>(blessedPct, 100);
    renewalPct   = std::min<uint32>(renewalPct, 100);
    doubleShotChance = std::min<uint32>(doubleShotChance, 100);
    spellEffPct      = std::min<uint32>(spellEffPct, 100);
    convergencePct   = std::min<uint32>(convergencePct, 100);
    crossfireChance  = std::min<uint32>(crossfireChance, 100);
    mercurialChance  = std::min<uint32>(mercurialChance, 100);
    sigilPct         = std::min<uint32>(sigilPct, 90);   // cap the cost/cooldown cut at -90%

    uint32 const guid = player->GetGUID().GetCounter();

    // 2a) Double Shot — the carrier is a static DUMMY; only its per-player chance changes.
    {
        std::lock_guard<std::mutex> lk(g_affixEffMutex);
        if (doubleShotChance) g_doubleShotChance[guid] = doubleShotChance;
        else                  g_doubleShotChance.erase(guid);
    }
    if (doubleShotChance)
    {
        if (!player->HasAura(SPELL_AFFIX_DOUBLE_SHOT))
            player->AddAura(SPELL_AFFIX_DOUBLE_SHOT, player);
    }
    else
        player->RemoveAurasDueToSpell(SPELL_AFFIX_DOUBLE_SHOT);

    // Crossfire — same static-DUMMY-proc model; only the per-player chance changes.
    {
        std::lock_guard<std::mutex> lk(g_crossfireMutex);
        if (crossfireChance) g_crossfireChance[guid] = crossfireChance;
        else                 g_crossfireChance.erase(guid);
    }
    if (crossfireChance)
    {
        if (!player->HasAura(SPELL_AFFIX_CROSSFIRE))
            player->AddAura(SPELL_AFFIX_CROSSFIRE, player);
    }
    else
        player->RemoveAurasDueToSpell(SPELL_AFFIX_CROSSFIRE);

    // Mercurial — static DUMMY proc; per-player refund chance in the map.
    {
        std::lock_guard<std::mutex> lk(g_mercurialMutex);
        if (mercurialChance) g_mercurialChance[guid] = mercurialChance;
        else                 g_mercurialChance.erase(guid);
    }
    if (mercurialChance)
    {
        if (!player->HasAura(SPELL_AFFIX_MERCURIAL))
            player->AddAura(SPELL_AFFIX_MERCURIAL, player);
    }
    else
        player->RemoveAurasDueToSpell(SPELL_AFFIX_MERCURIAL);

    // Sigil of the Second Self — an ADD_PCT_MODIFIER carrier (COST + COOLDOWN); the
    // mod-dualclass GlobalScript force-affects it onto the signature set. Remove-then-
    // apply-fresh so both effect amounts are the exact −sigilPct aggregate.
    player->RemoveAurasDueToSpell(SPELL_AFFIX_SIGIL);
    if (sigilPct)
    {
        if (Aura* a = player->AddAura(SPELL_AFFIX_SIGIL, player))
            for (uint8 i = 0; i < MAX_SPELL_EFFECTS; ++i)
                if (AuraEffect* e = a->GetEffect(i))
                    e->ChangeAmount(-int32(sigilPct));
    }

    // 2b) Spell Effectiveness — remove-then-apply-fresh so the amount is the exact aggregate
    // (never a prior ChangeAmount compounded across relogs/equips).
    player->RemoveAurasDueToSpell(SPELL_AFFIX_SPELL_EFF);
    if (spellEffPct)
    {
        if (Aura* a = player->AddAura(SPELL_AFFIX_SPELL_EFF, player))
            for (uint8 i = 0; i < MAX_SPELL_EFFECTS; ++i)
                if (AuraEffect* e = a->GetEffect(i))
                    e->ChangeAmount(int32(spellEffPct));
    }

    // 2c) Dual-class OFF-class stat (Of the Twinsoul + Discipline of Convergence). Both
    // grant the OFF-class's key stat and share carrier 611002 (three MOD_STAT effects
    // STR/AGI/INT); we sum them and set the one effect matching the off-class. Inert
    // unless the character is an enabled dual-class. RemoveAuras FIRST, then read the
    // primary stat — so the Convergence % basis excludes our own prior grant (no compounding).
    player->RemoveAurasDueToSpell(SPELL_AFFIX_TWINSOUL);
    if (twinsoulAmount || convergencePct)
    {
        uint8 primaryClass = 0, secondaryClass = 0;
        if (DualClassInfo_Get(guid, primaryClass, secondaryClass) && secondaryClass)
        {
            uint32 total = twinsoulAmount;
            if (convergencePct)
            {
                float const primaryStat = player->GetStat(TwinsoulStatEnum(primaryClass));
                total += uint32(primaryStat * float(convergencePct) / 100.0f);
            }
            if (total)
            {
                uint8 const effIdx = TwinsoulStatEffect(secondaryClass);
                if (Aura* a = player->AddAura(SPELL_AFFIX_TWINSOUL, player))
                    if (AuraEffect* e = a->GetEffect(effIdx))
                        e->ChangeAmount(int32(total));
            }
        }
    }

    // ── role affixes (DPS / Tank / Healer) ────────────────────────────────────────
    // Passive percent carriers (EFFECT_0 amount set live). Stalwart is a NEGATIVE
    // damage-taken modifier, so its amount is negated.
    ApplySetLiveAura(player, SPELL_AFFIX_VICIOUS,   int32(viciousPct));    // +% damage done
    ApplySetLiveAura(player, SPELL_AFFIX_STALWART,  -int32(stalwartPct));  // -% damage taken
    ApplySetLiveAura(player, SPELL_AFFIX_FORTITUDE, int32(fortitudePct));  // +% max health
    ApplySetLiveAura(player, SPELL_AFFIX_BLESSED,   int32(blessedPct));    // +% healing done
    ApplySetLiveAura(player, SPELL_AFFIX_RENEWAL,   int32(renewalPct));    // +% healing received

    // Wrath — static DUMMY proc; per-player chance in the map.
    {
        std::lock_guard<std::mutex> lk(g_wrathMutex);
        if (wrathChance) g_wrathChance[guid] = wrathChance;
        else             g_wrathChance.erase(guid);
    }
    if (wrathChance)
    {
        if (!player->HasAura(SPELL_AFFIX_WRATH))
            player->AddAura(SPELL_AFFIX_WRATH, player);
    }
    else
        player->RemoveAurasDueToSpell(SPELL_AFFIX_WRATH);

    // Panoply of the Combo (dual-class SET) — an ESCALATING +% damage & healing done that
    // grows with the number of equipped Panoply pieces (each additional piece is worth
    // more: +20% of the running total per extra piece). Only active while dual-classed.
    player->RemoveAurasDueToSpell(SPELL_AFFIX_PANOPLY);
    if (panoplyCount && panoplySum)
    {
        uint8 dcP = 0, dcS = 0;
        if (DualClassInfo_Get(guid, dcP, dcS) && dcS)   // matching YOUR dual-class combo
        {
            uint32 escalated = uint32(panoplySum * (1.0f + 0.20f * float(panoplyCount - 1)));
            escalated = std::min<uint32>(escalated, 60);   // cap the full-set spike
            if (escalated)
                if (Aura* a = player->AddAura(SPELL_AFFIX_PANOPLY, player))
                    for (uint8 i = 0; i < MAX_SPELL_EFFECTS; ++i)
                        if (AuraEffect* e = a->GetEffect(i))
                            e->ChangeAmount(int32(escalated));
        }
    }
}

void AddSC_loom_affix_effects()
{
    RegisterSpellScript(spell_loom_affix_double_shot);
    RegisterSpellScript(spell_loom_affix_crossfire);
    RegisterSpellScript(spell_loom_affix_mercurial);
    RegisterSpellScript(spell_loom_affix_wrath);
    new LoomAffix_DurationScaler();
}
