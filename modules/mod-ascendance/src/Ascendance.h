/*
 * CoffingQuest — mod-ascendance
 * Ascendance 4th talent tree for Shaman (AzerothCore WotLK 3.3.5a).
 * Theme: Ascendant Form — elemental fusion of flame, storm and tide.
 *
 * Form 114 (FORM_SHAMAN_ASCENDANT), Talent tab 527, mana caster tree.
 *
 * Core identity mechanic — "Elemental Overload":
 *   Every offensive Ascendance ability builds a stack of the hidden
 *   Overload aura (227004, max 5).  At 5 stacks the next active ability
 *   is *empowered*: +100% effect and a Nature/Fire splash (227060), and
 *   the stacks are consumed.  Talents extend, accelerate or react to
 *   this loop; the Tier-7 capstone (Ascendance, 227009) transforms the
 *   Shaman into the Ascendant and channels elemental devastation.
 *
 * Hidden helper spells (227070-227099) and all rank spells (227100-227399)
 * require Spell.dbc entries — injected by the orchestrator from the
 * structured spec this module returns.  See sql/ for the world-DB wiring.
 */

#pragma once

#include "ObjectGuid.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "SpellAuraEffects.h"
#include "SpellAuras.h"
#include "SpellMgr.h"
#include "SpellScript.h"
#include "SpellScriptLoader.h"
#include "UnitDefines.h"
#include "SharedDefines.h"
#include "CellImpl.h"
#include "GridNotifiers.h"
#include "GridNotifiersImpl.h"
#include "Random.h"
#include "Util.h"

#include <unordered_map>

// ============================================================
//  Spell IDs
// ============================================================
enum AscendanceSpells
{
    // --- Core abilities (227001-227009) ---
    AS_SPELL_FORM          = 227001, // Ascendant Form shapeshift (capstone transform)
    AS_SPELL_ABILITY1      = 227002, // Lava Surge   (active — Fire nuke)
    AS_SPELL_CORE          = 227003, // Elemental Overload (core passive proc)
    AS_SPELL_STACK         = 227004, // Overload stack (hidden helper aura, max 5)
    AS_SPELL_ABILITY2      = 227005, // Tidal Wave   (active — Frost/heal cone)
    AS_SPELL_ABILITY3      = 227006, // Storm Barrage (active — Nature chain)
    AS_SPELL_ABILITY4      = 227007, // Searing Totemic Bolt (active — Fire bolt vol.)
    AS_SPELL_CAPSTONE      = 227009, // Ascendance (capstone — enter Ascendant Form)

    // --- Hidden helper / triggered spells (227070-227099) ---
    AS_SPELL_AOE           = 227060, // Overload splash (Fire+Nature AoE)  (pre-existing id)
    AS_SPELL_OVERLOAD_NOVA = 227070, // empowered splash nova around target
    AS_SPELL_FLAME_SHIELD  = 227071, // Molten Skin absorb shield
    AS_SPELL_TIDAL_HEAL    = 227072, // Tidal Wave / Flowing Spirit heal
    AS_SPELL_STORM_ARC     = 227073, // Storm Barrage chained arc damage
    AS_SPELL_ASCEND_NOVA   = 227074, // Ascendance periodic elemental nova
    AS_SPELL_LAVA_BURN     = 227075, // Conduit of Flame ignite DoT
    AS_SPELL_STATIC_HASTE  = 227076, // Static Charge haste buff (per stack)
    AS_SPELL_FROST_SLOW    = 227077, // Glacial Spike slow debuff
    AS_SPELL_ELE_BULWARK   = 227078, // Elemental Bulwark resistance buff
    AS_SPELL_MAELSTROM_BUF = 227079, // Maelstrom Surge SP/empower-accel marker buff

    // --- Talent rank spell IDs (227100-227399) ---
    // Each multi-rank talent occupies a consecutive block [R1 .. R1+maxRank-1];
    // only the trained rank's aura is ever present.  Core scripts query the
    // active rank via Ascendance::RankIndex(R1, maxRank).
    // Tier 1
    AS_SPELL_KINDLED_POWER_R1   = 227101, // +Fire/Nature/Frost spell power %  (R1..R5)
    AS_SPELL_FLOWING_SPIRIT_R1  = 227111, // heal on Overload spend            (R1..R3)
    // Tier 2
    AS_SPELL_CONDUIT_FLAME_R1   = 227121, // Lava Surge applies ignite DoT     (R1..R5)
    AS_SPELL_STATIC_CHARGE_R1   = 227131, // crits grant haste stacks          (R1..R5)
    // Tier 3
    AS_SPELL_OVERLOAD_R1        = 227143, // Elemental Overload core passive   (1 rank)
    AS_SPELL_TIDAL_MASTERY_R1   = 227146, // +healing done                     (R1..R2)
    AS_SPELL_RESONANCE_R1       = 227151, // empowered abilities deal extra %  (R1..R5)
    // Tier 4
    AS_SPELL_GLACIAL_SPIKE_R1   = 227161, // Tidal Wave slows / Frost spec     (R1..R3)
    AS_SPELL_MOLTEN_SKIN_R1     = 227171, // periodic Fire absorb shield       (R1..R3)
    AS_SPELL_ELE_BULWARK_R1     = 227181, // +all-school resistance            (R1..R2)
    // Tier 5
    AS_SPELL_LAVA_SURGE_R1      = 227193, // Lava Surge active learner         (1 rank)
    AS_SPELL_TIDAL_WAVE_R1      = 227202, // Tidal Wave active learner         (1 rank)
    AS_SPELL_STORM_BARRAGE_R1   = 227213, // Storm Barrage active learner      (1 rank)
    AS_SPELL_MAELSTROM_SURGE_R1 = 227221, // faster Overload build + SP        (R1..R3)
    // Tier 6
    AS_SPELL_ASCENDANT_FLOW_R1  = 227231, // CAPSTONE MASTERY -10%CD/+20% per rank (R1..R3)
    AS_SPELL_SEARING_TOTEM_R1   = 227243, // Searing Totemic Bolt active learner   (1 rank)
    AS_SPELL_ELEMENTAL_FURY_R1  = 227251, // empowered novas +15% per rank / +crit (R1..R2)
    // Tier 7
    AS_SPELL_ASCENDANCE_R1      = 227293, // CAPSTONE active learner (Ascendance)   (1 rank)
};

// ============================================================
//  AscendanceMgr — per-player transient state singleton
// ============================================================
class AscendanceMgr
{
public:
    static AscendanceMgr* instance()
    {
        static AscendanceMgr inst;
        return &inst;
    }

    // -- Ascendance (capstone) active flag: empowers every ability --
    void SetAscendant(ObjectGuid guid, bool active)
    {
        if (active) _ascendant[guid] = true;
        else        _ascendant.erase(guid);
    }
    bool IsAscendant(ObjectGuid guid) const
    {
        auto it = _ascendant.find(guid);
        return it != _ascendant.end() && it->second;
    }

    // -- Molten Skin internal cooldown (per-rank refresh, 6s) --
    bool CanMoltenSkin(ObjectGuid guid, uint32 now)
    {
        auto it = _moltenIcd.find(guid);
        if (it != _moltenIcd.end() && now < it->second)
            return false;
        _moltenIcd[guid] = now + 6000;
        return true;
    }

    // -- Storm Barrage chain depth guard (so arcs terminate) --
    uint8 GetArcDepth(ObjectGuid guid) const
    {
        auto it = _arcDepth.find(guid);
        return it == _arcDepth.end() ? 0 : it->second;
    }
    void SetArcDepth(ObjectGuid guid, uint8 d)
    {
        if (d == 0) _arcDepth.erase(guid);
        else        _arcDepth[guid] = d;
    }

    void CleanupPlayer(ObjectGuid guid)
    {
        _ascendant.erase(guid);
        _moltenIcd.erase(guid);
        _arcDepth.erase(guid);
    }

private:
    AscendanceMgr() = default;

    std::unordered_map<ObjectGuid, bool>   _ascendant;
    std::unordered_map<ObjectGuid, uint32> _moltenIcd;
    std::unordered_map<ObjectGuid, uint8>  _arcDepth;
};

#define sAscendanceMgr AscendanceMgr::instance()

// ============================================================
//  Shared inline helpers
// ============================================================
namespace Ascendance
{
    inline bool InForm(Unit* u)
    {
        return u && u->GetShapeshiftForm() == FORM_SHAMAN_ASCENDANT;
    }

    // Active Ascendant capstone OR 5 banked Overload stacks empowers an ability.
    inline bool IsEmpowered(Unit* c)
    {
        if (!c)
            return false;
        if (Player* p = c->ToPlayer())
            if (sAscendanceMgr->IsAscendant(p->GetGUID()))
                return true;
        if (Aura* a = c->GetAura(AS_SPELL_STACK))
            return a->GetStackAmount() >= 5;
        return false;
    }

    // Consume 5 banked Overload stacks; returns true if a full stack was spent.
    // The Ascendant capstone empowers every cast WITHOUT consuming stacks.
    inline bool ConsumeMax(Unit* c)
    {
        if (!c)
            return false;
        if (Player* p = c->ToPlayer())
            if (sAscendanceMgr->IsAscendant(p->GetGUID()))
                return true;
        if (Aura* a = c->GetAura(AS_SPELL_STACK))
            if (a->GetStackAmount() >= 5)
            {
                c->RemoveAurasDueToSpell(AS_SPELL_STACK);
                return true;
            }
        return false;
    }

    // Multi-rank talents grant one distinct spell id per rank (consecutive,
    // firstRankId .. firstRankId+maxRank-1).  Only the trained rank's aura is
    // present.  Return that rank's effect amount (BasePoints) on EFFECT_0, or
    // 0 if no rank is trained.
    inline int32 RankAmount(Unit* c, uint32 firstRankId, uint8 maxRank)
    {
        if (!c)
            return 0;
        for (uint8 i = 0; i < maxRank; ++i)
            if (AuraEffect* eff = c->GetAuraEffect(firstRankId + i, EFFECT_0))
                return eff->GetAmount();
        return 0;
    }

    // 1-based rank index a player has trained for a consecutive rank block
    // (0 if none).  Used where the magnitude is a flat per-rank step.
    inline uint8 RankIndex(Unit* c, uint32 firstRankId, uint8 maxRank)
    {
        if (!c)
            return 0;
        for (uint8 i = 0; i < maxRank; ++i)
            if (c->HasAura(firstRankId + i))
                return uint8(i + 1);
        return 0;
    }

    // Add one Overload stack (Maelstrom Surge adds an extra).  Works
    // spec-agnostically because Elemental Overload is a passive talent.
    inline void AddStack(Unit* c)
    {
        if (!c)
            return;
        c->CastSpell(c, AS_SPELL_STACK, true);
        // Maelstrom Surge R1-R3: 33/66/100% chance for a bonus stack on build.
        if (uint8 msRank = RankIndex(c, AS_SPELL_MAELSTROM_SURGE_R1, 3))
            if (roll_chance_i(int32(msRank) * 33))
                c->CastSpell(c, AS_SPELL_STACK, true);
    }

    // Spell-power based scaling shared by several scripts (Fire+Nature+Frost mask).
    inline int32 SpellScaled(Unit* c, float coeff)
    {
        if (!c)
            return 0;
        int32 sp = c->SpellBaseDamageBonusDone(SPELL_SCHOOL_MASK_MAGIC);
        return int32(sp * coeff);
    }
}

// ============================================================
//  Forward declarations for registration functions
// ============================================================
void AddSC_ascendance();            // core (kept — matches existing stub)
void AddSC_ascendance_capstones();  // talents + mastery + capstone
