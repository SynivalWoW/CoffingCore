/*
 * mod-loom — LoomPetBehavior.cpp
 *
 * ONE unified behavior layer for ALL player-owned pets / guardians / minions:
 *   PETS      = hunter pets, mage water elemental, the LoomCompanions TempSummon.
 *   MINIONS   = warlock Imp / Voidwalker / Succubus / Felhunter / Infernal / Felguard.
 *   GUARDIANS = DK Army of the Dead, Totems (STATIONARY), Mirror Images.
 * Every one of these auto-loots its kills to the owner. Totems are stationary, so
 * they still auto-loot + receive the stance immunity/auras but SKIP the 150yd force-
 * aggro and the 1000yd despawn movement leash.
 *
 * The owned predicate is GetCharmerOrOwnerPlayerOrPlayerItself(): owned iff the
 * resolved player exists and is not the creature itself.
 *
 * Stance = Creature::GetReactState() (REACT_PASSIVE / DEFENSIVE / AGGRESSIVE). There
 * is NO stance-change hook, so AllCreatureScript::OnAllCreatureUpdate POLLS it,
 * caches it per-GUID, and on a change runs TeardownStance(prev) + ApplyStanceMods(new).
 * The same throttled tick also drives the 1000yd despawn and the AGGRESSIVE 150yd
 * owner-centered force-engage.
 *
 * THE 5 BEHAVIORS (user-locked):
 *  (1) AUTO-LOOT a kill to the OWNER even with zero owner damage — gold -> ModifyMoney,
 *      crafting mats (ITEM_CLASS_TRADEGOODS) -> the Loom Resource Bank vault, other
 *      items -> bags, bags-full -> the Postmaster (mail).
 *  (2) DESPAWN at 1000yd from the owner.
 *  (3) AGGRESSIVE: +25% atk speed / +25% crit / +25% hit / +5% dmg done / +5% dmg
 *      TAKEN; auto-attack any hostile within 150yd of the owner regardless of owner
 *      movement.
 *  (4) DEFENSIVE: +25% damage reduction (all schools), -10% damage dealt, CC-immune
 *      (PvE only); also assist any party/raid member that is attacked.
 *  (5) PASSIVE: immune to ALL damage + ALL CC (PvE only); grant +10% of the PET's own
 *      stats to the owner + party/raid within 1000yd (reversible snapshot, cloned from
 *      LoomAttunement.cpp).
 *
 * PvE-ONLY immunity (user-locked): the Defensive CC-immunity AND the Passive full
 * damage+CC immunity apply ONLY in open-world PvE. They are stripped in Battlegrounds,
 * Arenas, and flagged open-world PvP. The %-BUFFS apply everywhere; only the IMMUNITY
 * is PvE-gated. Damage immunity is implemented in the UnitScript damage hooks (NOT via
 * ApplySpellImmune, which ignores attacker type and would block players in PvP).
 *
 * Custom stance auras live in mod_loom_petbehavior_world.sql in the free 9xxxxx id
 * block, EquippedItemClass = -1 (the 250001-250072 perk-aura trap: a 0 there makes the
 * aura item-dependent -> it no-ops on a creature and spams LOG_ERROR).
 *
 * CORE EDITS (see the two // [LoomPetBehavior] markers):
 *   Pet.cpp:677          leash GetVisibilityRange() -> the 1000yd despawn config.
 *   PetAI.cpp:~528       AGGRESSIVE owner-centered 150yd custom searcher + relaxed
 *                        return/follow gate.
 */
#include "LoomComm.h"
#include "LoomLootRouting.h"
#include "Cell.h"
#include "CellImpl.h"
#include "Chat.h"
#include "Config.h"
#include "Creature.h"
#include "CreatureAI.h"
#include "DatabaseEnv.h"
#include "GridNotifiers.h"
#include "GridNotifiersImpl.h"
#include "Group.h"
#include "GroupReference.h"
#include "Item.h"
#include "ItemTemplate.h"
#include "Log.h"
#include "LootMgr.h"
#include "Mail.h"
#include "Pet.h"
#include "MotionMaster.h"
#include "ObjectAccessor.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "SharedDefines.h"
#include "TemporarySummon.h"
#include "Unit.h"
#include "World.h"
#include "WorldSession.h"
#include <array>
#include <cmath>
#include <map>
#include <unordered_map>
#include <unordered_set>
#include <vector>

// ─────────────────────────────────────────────────────────────────────────────
//  Custom stance-aura ids (mod_loom_petbehavior_world.sql; EquippedItemClass = -1)
// ─────────────────────────────────────────────────────────────────────────────
namespace
{
    // AGGRESSIVE passive auras (the %-buffs that ride a static Spell.dbc aura).
    constexpr uint32 SPELL_AGG_CRIT      = 9650001;  // +25% weapon crit %  (SPELL_AURA_MOD_WEAPON_CRIT_PERCENT)
    constexpr uint32 SPELL_AGG_HIT       = 9650002;  // +25% hit chance      (SPELL_AURA_MOD_HIT_CHANCE)
    constexpr uint32 SPELL_AGG_DMG_DONE  = 9650003;  // +5%  damage done     (SPELL_AURA_MOD_DAMAGE_PERCENT_DONE, mask 127)
    constexpr uint32 SPELL_AGG_DMG_TAKEN = 9650004;  // +5%  damage taken    (SPELL_AURA_MOD_DAMAGE_PERCENT_TAKEN, mask 127)
    // DEFENSIVE passive auras.
    constexpr uint32 SPELL_DEF_DMG_TAKEN = 9650010;  // -25% damage taken    (SPELL_AURA_MOD_DAMAGE_PERCENT_TAKEN, mask 127)
    constexpr uint32 SPELL_DEF_DMG_DONE  = 9650011;  // -10% damage done     (SPELL_AURA_MOD_DAMAGE_PERCENT_DONE, mask 127)

    // Config (Loom.PetBehavior.*)
    bool   g_enabled       = true;
    float  g_despawnYd     = 1000.0f;   // also read by the Pet.cpp core leash (Loom.PetBehavior.DespawnYards)
    float  g_aggroYd       = 150.0f;    // also read by the PetAI.cpp core searcher (Loom.PetBehavior.AggroYards)
    uint32 g_tickMs        = 400;       // heavy-work throttle (stance scan + despawn + aggro)
    float  g_atkSpeedPct   = 25.0f;     // AGGRESSIVE attack-speed buff (positive = FASTER, see note below)
    float  g_partyAuraPct  = 0.10f;     // PASSIVE +10% pet-stat party aura
    uint32 g_assistCdMs    = 1000;      // DEFENSIVE party-assist per-pet throttle

    [[maybe_unused]] uint32 AccountOf(Player* p) { return p && p->GetSession() ? p->GetSession()->GetAccountId() : 0; }   // now only the shared LoomLootRouting helper uses account routing; kept for parity

    // ── PvP context gate ─────────────────────────────────────────────────────
    // PvE-only immunity is DISABLED when: the owner is in a bg/arena map, OR the owner
    // is open-world PvP-flagged, OR the specific attacker is a Player. The %-buffs are
    // NOT gated here — only the immunity callers consult this.
    bool OwnerInPvpContext(Player* owner)
    {
        if (!owner) return true;                 // no owner -> treat as unsafe -> no immunity
        if (Map* m = owner->GetMap())
            if (m->IsBattlegroundOrArena()) return true;
        if (owner->IsPvP()) return true;         // open-world PvP flag
        return false;
    }

    // ── owned predicate ──────────────────────────────────────────────────────
    Player* OwnerOf(Creature* c)
    {
        if (!c) return nullptr;
        Player* p = c->GetCharmerOrOwnerPlayerOrPlayerItself();
        return (p && p->ToUnit() != c->ToUnit()) ? p : nullptr;
    }

    bool IsOwnedPetlike(Creature* c, Player*& ownerOut)
    {
        if (!c || !c->IsInWorld()) return false;
        Player* p = OwnerOf(c);
        if (!p) return false;
        ownerOut = p;
        return true;
    }

    // ═════════════════════════════════════════════════════════════════════════
    //  STANCE %-MODS  (apply/remove on stance change; strip-before-apply)
    // ═════════════════════════════════════════════════════════════════════════
    //
    // ATTACK SPEED (verified against Unit::ApplyAttackTimePercentMod + ApplyPercentModFloatVar,
    // Unit.cpp:13441/13446): a POSITIVE val SHRINKS m_modAttackSpeedPct -> FASTER attacks on
    // THIS core. (The scope note's "negative = faster" is inverted for AzerothCore; verified by
    // reading the impl.) So +25% speed = ApplyAttackTimePercentMod(att, +25.0f, apply). Teardown
    // passes the SAME positive val with apply=false, or it stacks/leaks.
    void ApplyAttackSpeed(Creature* c, bool apply)
    {
        if (!c) return;
        c->ApplyAttackTimePercentMod(BASE_ATTACK,   g_atkSpeedPct, apply);
        c->ApplyAttackTimePercentMod(OFF_ATTACK,    g_atkSpeedPct, apply);
        c->ApplyAttackTimePercentMod(RANGED_ATTACK, g_atkSpeedPct, apply);
    }

    void AddOrRemoveAura(Creature* c, uint32 spellId, bool apply)
    {
        if (!c || !spellId) return;
        if (apply)
        {
            if (!c->HasAura(spellId))
                c->AddAura(spellId, c);             // self-cast passive (EquippedItemClass=-1 so it sticks)
        }
        else
            c->RemoveAurasDueToSpell(spellId);
    }

    // CC mechanic set the Defensive/Passive stances are immune to (PvE only).
    constexpr uint32 k_ccMechanics[] = {
        MECHANIC_STUN, MECHANIC_ROOT, MECHANIC_FEAR, MECHANIC_DISORIENTED /*confuse*/, MECHANIC_POLYMORPH,
        MECHANIC_SLEEP, MECHANIC_FREEZE, MECHANIC_SILENCE, MECHANIC_SNARE, MECHANIC_HORROR,
        MECHANIC_BANISH, MECHANIC_CHARM
    };

    void ApplyCcImmunity(Creature* c, bool apply)
    {
        if (!c) return;
        for (uint32 mech : k_ccMechanics)
            c->ApplySpellImmune(0, IMMUNITY_MECHANIC, mech, apply);
    }

    // Track which owned creatures currently hold CC-immunity so we can strip it the instant the
    // owner enters a PvP context (and re-grant when they leave it) without losing the stance.
    std::unordered_set<ObjectGuid> g_ccImmune;     // creatures that SHOULD have CC immunity by stance
    std::unordered_set<ObjectGuid> g_ccImmuneOn;   // creatures that ACTUALLY have it applied right now

    void SetCcImmuneState(Creature* c, bool wantByStance, Player* owner)
    {
        ObjectGuid g = c->GetGUID();
        if (wantByStance) g_ccImmune.insert(g); else g_ccImmune.erase(g);

        bool shouldBeOn = wantByStance && !OwnerInPvpContext(owner);
        bool isOn       = g_ccImmuneOn.count(g) != 0;
        if (shouldBeOn && !isOn) { ApplyCcImmunity(c, true);  g_ccImmuneOn.insert(g); }
        else if (!shouldBeOn && isOn) { ApplyCcImmunity(c, false); g_ccImmuneOn.erase(g); }
    }

    // Forward decls (Passive party aura — defined in the Part-B section).
    void PassiveAura_OnStanceLeave(Creature* pet);

    void TeardownStance(Creature* c, uint8 prev, Player* owner)
    {
        if (!c) return;
        switch (prev)
        {
            case REACT_AGGRESSIVE:
                ApplyAttackSpeed(c, false);
                AddOrRemoveAura(c, SPELL_AGG_CRIT,      false);
                AddOrRemoveAura(c, SPELL_AGG_HIT,       false);
                AddOrRemoveAura(c, SPELL_AGG_DMG_DONE,  false);
                AddOrRemoveAura(c, SPELL_AGG_DMG_TAKEN, false);
                break;
            case REACT_DEFENSIVE:
                AddOrRemoveAura(c, SPELL_DEF_DMG_TAKEN, false);
                AddOrRemoveAura(c, SPELL_DEF_DMG_DONE,  false);
                SetCcImmuneState(c, false, owner);
                break;
            case REACT_PASSIVE:
                SetCcImmuneState(c, false, owner);
                PassiveAura_OnStanceLeave(c);
                break;
            default: break;
        }
    }

    void ApplyStanceMods(Creature* c, uint8 stance, Player* owner)
    {
        if (!c) return;
        switch (stance)
        {
            case REACT_AGGRESSIVE:
                ApplyAttackSpeed(c, true);                       // +25% FASTER
                AddOrRemoveAura(c, SPELL_AGG_CRIT,      true);   // +25% crit
                AddOrRemoveAura(c, SPELL_AGG_HIT,       true);   // +25% hit
                AddOrRemoveAura(c, SPELL_AGG_DMG_DONE,  true);   // +5% dmg done
                AddOrRemoveAura(c, SPELL_AGG_DMG_TAKEN, true);   // +5% dmg taken
                break;
            case REACT_DEFENSIVE:
                AddOrRemoveAura(c, SPELL_DEF_DMG_TAKEN, true);   // -25% dmg taken (all schools)
                AddOrRemoveAura(c, SPELL_DEF_DMG_DONE,  true);   // -10% dmg done
                SetCcImmuneState(c, true, owner);                // PvE-only CC immunity
                break;
            case REACT_PASSIVE:
                SetCcImmuneState(c, true, owner);                // PvE-only CC immunity
                // damage immunity = the UnitScript hooks; party aura = the WorldScript driver.
                break;
            default: break;
        }
    }

    // per-GUID stance cache (poll-based change detection)
    std::unordered_map<ObjectGuid, uint8> g_stance;

    // ═════════════════════════════════════════════════════════════════════════
    //  AUTO-LOOT  (Behavior 1)
    // ═════════════════════════════════════════════════════════════════════════
    //
    // The corpse-routing logic (gold/mats->vault/bags/Postmaster + FFA/quest skip + corpse clear)
    // AND the per-corpse de-dup were lifted UNCHANGED into the shared LoomLootRouting helper so the
    // pet/guardian path here and the new player-own-kill path (LoomLootFilter.cpp) route identically.
    // Pet behavior is byte-for-byte preserved: same TransferCorpse body, same shared g_routed de-dup
    // (formerly the file-local g_looted set), called from the same KILL hooks below.

    // DEFENSIVE party-assist per-pet throttle. File-scope (not a UnitScript member) so the AllCreatureScript
    // OnCreatureRemoveWorld can prune it on pet removal (else it grows unbounded keyed per pet GUID).
    std::unordered_map<ObjectGuid, uint32> g_assist;
}

// ═════════════════════════════════════════════════════════════════════════════
//  PART B — PASSIVE +10% party stat aura (reversible snapshot, cloned from
//           LoomAttunement.cpp: per-(recipient,pet) keyed g_applied + remove-
//           before-add + a WorldScript driver + ACTIVE removal on every exit).
// ═════════════════════════════════════════════════════════════════════════════
namespace
{
    using StatMap = std::map<int32, int32>;

    static int32 const KEY_ARMOR      = -1;
    static int32 const KEY_RES_HOLY   = -2;
    static int32 const KEY_RES_FIRE   = -3;
    static int32 const KEY_RES_NATURE = -4;
    static int32 const KEY_RES_FROST  = -5;
    static int32 const KEY_RES_SHADOW = -6;
    static int32 const KEY_RES_ARCANE = -7;
    static int32 const KEY_AP         = -8;   // melee+ranged attack power
    static int32 const KEY_SPELLDMG   = -9;   // spell power (max school)

    // Snapshot the PET's own stats (NOT scaled yet) into a StatMap.
    void SnapshotPetStats(Creature* pet, StatMap& out)
    {
        if (!pet) return;
        out[ITEM_MOD_STRENGTH]  += int32(pet->GetTotalStatValue(STAT_STRENGTH));
        out[ITEM_MOD_AGILITY]   += int32(pet->GetTotalStatValue(STAT_AGILITY));
        out[ITEM_MOD_STAMINA]   += int32(pet->GetTotalStatValue(STAT_STAMINA));
        out[ITEM_MOD_INTELLECT] += int32(pet->GetTotalStatValue(STAT_INTELLECT));
        out[ITEM_MOD_SPIRIT]    += int32(pet->GetTotalStatValue(STAT_SPIRIT));
        out[KEY_ARMOR]      += int32(pet->GetArmor());
        out[KEY_RES_HOLY]   += int32(pet->GetResistance(SPELL_SCHOOL_HOLY));
        out[KEY_RES_FIRE]   += int32(pet->GetResistance(SPELL_SCHOOL_FIRE));
        out[KEY_RES_NATURE] += int32(pet->GetResistance(SPELL_SCHOOL_NATURE));
        out[KEY_RES_FROST]  += int32(pet->GetResistance(SPELL_SCHOOL_FROST));
        out[KEY_RES_SHADOW] += int32(pet->GetResistance(SPELL_SCHOOL_SHADOW));
        out[KEY_RES_ARCANE] += int32(pet->GetResistance(SPELL_SCHOOL_ARCANE));
        out[KEY_AP]       += int32(pet->GetTotalAttackPowerValue(BASE_ATTACK));
        out[KEY_SPELLDMG] += pet->SpellBaseDamageBonusDone(SPELL_SCHOOL_MASK_MAGIC);
    }

    // Apply (or reverse, apply=false) one aggregated map to a recipient Player. Mirrors the
    // LoomAttunement ApplyAggregate dispatch for the stat kinds the pet exposes.
    void ApplyAggregate(Player* p, StatMap const& agg, bool apply)
    {
        if (!p) return;
        for (auto const& kv : agg)
        {
            int32 statType = kv.first;
            int32 val      = kv.second;
            if (!val) continue;
            switch (statType)
            {
                case KEY_ARMOR:      p->HandleStatFlatModifier(UNIT_MOD_ARMOR, TOTAL_VALUE, float(val), apply); break;
                case KEY_RES_HOLY:   p->HandleStatFlatModifier(UNIT_MOD_RESISTANCE_HOLY,   BASE_VALUE, float(val), apply); break;
                case KEY_RES_FIRE:   p->HandleStatFlatModifier(UNIT_MOD_RESISTANCE_FIRE,   BASE_VALUE, float(val), apply); break;
                case KEY_RES_NATURE: p->HandleStatFlatModifier(UNIT_MOD_RESISTANCE_NATURE, BASE_VALUE, float(val), apply); break;
                case KEY_RES_FROST:  p->HandleStatFlatModifier(UNIT_MOD_RESISTANCE_FROST,  BASE_VALUE, float(val), apply); break;
                case KEY_RES_SHADOW: p->HandleStatFlatModifier(UNIT_MOD_RESISTANCE_SHADOW, BASE_VALUE, float(val), apply); break;
                case KEY_RES_ARCANE: p->HandleStatFlatModifier(UNIT_MOD_RESISTANCE_ARCANE, BASE_VALUE, float(val), apply); break;
                case KEY_AP:
                    p->HandleStatFlatModifier(UNIT_MOD_ATTACK_POWER,        TOTAL_VALUE, float(val), apply);
                    p->HandleStatFlatModifier(UNIT_MOD_ATTACK_POWER_RANGED, TOTAL_VALUE, float(val), apply); break;
                case KEY_SPELLDMG:   p->ApplySpellDamageBonus(val, apply); break;
                case ITEM_MOD_STRENGTH:  p->HandleStatFlatModifier(UNIT_MOD_STAT_STRENGTH,  BASE_VALUE, float(val), apply); p->UpdateStatBuffMod(STAT_STRENGTH);  break;
                case ITEM_MOD_AGILITY:   p->HandleStatFlatModifier(UNIT_MOD_STAT_AGILITY,   BASE_VALUE, float(val), apply); p->UpdateStatBuffMod(STAT_AGILITY);   break;
                case ITEM_MOD_STAMINA:   p->HandleStatFlatModifier(UNIT_MOD_STAT_STAMINA,   BASE_VALUE, float(val), apply); p->UpdateStatBuffMod(STAT_STAMINA);   break;
                case ITEM_MOD_INTELLECT: p->HandleStatFlatModifier(UNIT_MOD_STAT_INTELLECT, BASE_VALUE, float(val), apply); p->UpdateStatBuffMod(STAT_INTELLECT); break;
                case ITEM_MOD_SPIRIT:    p->HandleStatFlatModifier(UNIT_MOD_STAT_SPIRIT,    BASE_VALUE, float(val), apply); p->UpdateStatBuffMod(STAT_SPIRIT);    break;
                default: break;
            }
        }
    }

    // The applied snapshot is keyed per (recipientGUID, petGUID) so two passive pets and overlapping
    // groups never wipe each other's grant. Value = the SCALED (10%) aggregate currently applied.
    std::map<std::pair<ObjectGuid, ObjectGuid>, StatMap> g_passiveApplied;

    void RemovePassiveGrant(std::pair<ObjectGuid, ObjectGuid> const& key)
    {
        auto it = g_passiveApplied.find(key);
        if (it == g_passiveApplied.end()) return;
        if (Player* r = ObjectAccessor::FindPlayer(key.first))
        {
            ApplyAggregate(r, it->second, false);
            r->UpdateAllStats();
        }
        g_passiveApplied.erase(it);
    }

    // Remove EVERY grant sourced from this pet (pet left PASSIVE / despawned / dismissed).
    void PassiveAura_OnStanceLeave(Creature* pet)
    {
        if (!pet) return;
        ObjectGuid petGuid = pet->GetGUID();
        for (auto it = g_passiveApplied.begin(); it != g_passiveApplied.end(); )
        {
            if (it->first.second == petGuid)
            {
                if (Player* r = ObjectAccessor::FindPlayer(it->first.first))
                {
                    ApplyAggregate(r, it->second, false);
                    r->UpdateAllStats();
                }
                it = g_passiveApplied.erase(it);
            }
            else
                ++it;
        }
    }

    // Recompute the +10% grant from ONE passive pet onto ITS valid recipient set (owner always; plus
    // each group member same-map within 1000yd). Remove-before-add per recipient; actively prune any
    // recipient that fell out of range / left the group since last tick.
    void RecomputePassivePet(Player* owner, Creature* pet)
    {
        if (!owner || !pet) return;
        ObjectGuid petGuid = pet->GetGUID();

        // 1) snapshot the pet's stats ONCE at tick start (avoids the owner-buff -> pet-stat feedback loop)
        StatMap raw;
        SnapshotPetStats(pet, raw);
        StatMap scaled;
        for (auto const& kv : raw)
        {
            int32 v = int32(std::lround(double(kv.second) * double(g_partyAuraPct)));
            if (v) scaled[kv.first] += v;
        }

        // 2) build the current valid recipient set.
        std::unordered_set<ObjectGuid> valid;
        std::vector<Player*> recips;
        auto addRecip = [&](Player* r)
        {
            if (!r || !r->IsInWorld() || !r->GetSession()) return;
            if (valid.insert(r->GetGUID()).second)
                recips.push_back(r);
        };
        addRecip(owner);   // owner always
        if (Group* grp = owner->GetGroup())
            for (GroupReference* ref = grp->GetFirstMember(); ref; ref = ref->next())
                if (Player* m = ref->GetSource())
                    if (m->IsInWorld() && m->GetMap() == owner->GetMap() && owner->IsWithinDistInMap(m, g_despawnYd))
                        addRecip(m);

        // 3) prune recipients that are no longer valid for THIS pet.
        for (auto it = g_passiveApplied.begin(); it != g_passiveApplied.end(); )
        {
            if (it->first.second == petGuid && !valid.count(it->first.first))
            {
                if (Player* r = ObjectAccessor::FindPlayer(it->first.first))
                {
                    ApplyAggregate(r, it->second, false);
                    r->UpdateAllStats();
                }
                it = g_passiveApplied.erase(it);
            }
            else
                ++it;
        }

        // 4) remove-before-add for each current recipient.
        for (Player* r : recips)
        {
            auto key = std::make_pair(r->GetGUID(), petGuid);
            auto old = g_passiveApplied.find(key);
            if (old != g_passiveApplied.end())
            {
                ApplyAggregate(r, old->second, false);
                g_passiveApplied.erase(old);
            }
            if (!scaled.empty())
            {
                ApplyAggregate(r, scaled, true);
                g_passiveApplied[key] = scaled;
            }
            r->UpdateAllStats();
        }
    }

    // Find an owner's first owned creature currently in REACT_PASSIVE (drives the passive recompute).
    Creature* FindPassivePet(Player* owner);
}

// ═════════════════════════════════════════════════════════════════════════════
//  AGGRESSIVE 150yd owner-centered force-engage (Behavior 3, movement half)
//  The PetAI.cpp core edit adds the SelectNearestTargetInAttackDistance bump; this
//  belt-and-braces enforcer runs on the throttled tick so a STILL owner with a
//  roaming pet still scans 150yd around the PLAYER and starts an attack.
// ═════════════════════════════════════════════════════════════════════════════
namespace
{
    void EnforceAggressiveEngage(Creature* c, Player* owner)
    {
        if (!c || !owner || !c->IsAlive() || c->IsTotem()) return;
        if (c->GetReactState() != REACT_AGGRESSIVE) return;
        if (c->GetVictim() && c->GetVictim()->IsAlive()) return;   // don't yank off a live target
        // owner-centered raw-distance search (bypass CanStartAttack's MAX_SEARCHER clamp). The
        // searcher is CENTERED ON THE OWNER, so a still owner with a roaming pet still scans 150yd
        // around the PLAYER. The per-target Player/PvP guard below keeps the PvP gate intact.
        std::list<Unit*> targets;
        Acore::AnyUnfriendlyUnitInObjectRangeCheck check(owner, owner, g_aggroYd);
        Acore::UnitListSearcher<Acore::AnyUnfriendlyUnitInObjectRangeCheck> searcher(owner, targets, check);
        Cell::VisitObjects(owner, searcher, g_aggroYd);

        Unit* best = nullptr;
        float bestDist = g_aggroYd;
        for (Unit* u : targets)
        {
            if (!u || !u->IsAlive()) continue;
            if (!c->IsValidAttackTarget(u)) continue;
            // PvP guard: never auto-engage a Player target unless the owner is PvP-flagged too.
            if (u->IsPlayer() && u->ToPlayer()->IsPvP() && !owner->IsPvP()) continue;
            float d = owner->GetDistance(u);
            if (d <= bestDist) { bestDist = d; best = u; }
        }
        if (best && c->AI())
            c->AI()->AttackStart(best);
    }
}

// ═════════════════════════════════════════════════════════════════════════════
//  DRIVER — AllCreatureScript: stance poll + despawn + aggressive enforce
// ═════════════════════════════════════════════════════════════════════════════
class LoomPetBehaviorAllCreatureScript : public AllCreatureScript
{
public:
    LoomPetBehaviorAllCreatureScript() : AllCreatureScript("LoomPetBehaviorAllCreatureScript") {}

    void OnAllCreatureUpdate(Creature* creature, uint32 diff) override
    {
        if (!g_enabled || !creature) return;

        // cheap early gate before the owned resolve.
        if (!creature->IsInWorld()) return;

        Player* owner = nullptr;
        if (!IsOwnedPetlike(creature, owner))
            return;

        // keep owned summons ticking past ~100yd visibility so the despawn check can ever fire.
        if (!creature->isActiveObject())
            creature->setActive(true);

        // throttle the heavy work per-creature.
        uint32& acc = _acc[creature->GetGUID()];
        acc += diff;
        if (acc < g_tickMs) return;
        acc = 0;

        bool stationary = creature->IsTotem();

        // ── 1000yd despawn (Behavior 2) — Pets handle their own leash via the Pet.cpp core edit;
        //    Guardians/Companions (TempSummon, no leash) UnSummon here. Totems never roam -> skip.
        if (!stationary && !creature->IsPet())
        {
            if (!owner->IsInWorld() || creature->GetMap() != owner->GetMap() ||
                !creature->IsWithinDistInMap(owner, g_despawnYd))
            {
                // tear stance state down before it vanishes (cleans the passive party aura too).
                auto sc = g_stance.find(creature->GetGUID());
                if (sc != g_stance.end()) { TeardownStance(creature, sc->second, owner); g_stance.erase(sc); }
                PassiveAura_OnStanceLeave(creature);
                g_ccImmune.erase(creature->GetGUID());
                g_ccImmuneOn.erase(creature->GetGUID());
                if (TempSummon* ts = creature->ToTempSummon())
                    ts->UnSummon();
                return;
            }
        }

        // ── stance poll + change detection (Behaviors 3/4/5 mods)
        uint8 cur = uint8(creature->GetReactState());
        auto it = g_stance.find(creature->GetGUID());
        if (it == g_stance.end())
        {
            g_stance[creature->GetGUID()] = cur;
            ApplyStanceMods(creature, cur, owner);
        }
        else if (it->second != cur)
        {
            TeardownStance(creature, it->second, owner);
            ApplyStanceMods(creature, cur, owner);
            it->second = cur;
        }
        else
        {
            // same stance, but the PvP context may have flipped — re-evaluate CC immunity live.
            if (cur == REACT_DEFENSIVE || cur == REACT_PASSIVE)
                SetCcImmuneState(creature, true, owner);
        }

        // ── aggressive 150yd owner-centered enforce (Behavior 3) — stationary totems skip.
        if (!stationary && cur == REACT_AGGRESSIVE)
            EnforceAggressiveEngage(creature, owner);

        // ── auto-loot for NON-pet/totem owned killers (Companions/Guardians) is handled at kill time:
        //    Pets+totems -> OnPlayerCreatureKilledByPet (Unit.cpp:~14077, gated IsPet()||IsTotem());
        //    Companions/Guardians -> the [LoomPetBehavior] core edit at Unit.cpp:~14282 resolves
        //    killer->owner and routes through OnPlayerCreatureKill, which TransferLoot()s the victim
        //    corpse (recipient-checked + g_looted de-duped). So nothing to do per-creature here.
    }

    void OnCreatureRemoveWorld(Creature* creature) override
    {
        if (!creature) return;
        ObjectGuid g = creature->GetGUID();
        // creature is leaving the world -> drop its passive grants + caches (the +10% lives on OTHER
        // players, so it will NOT self-clean like the attunement dividend).
        PassiveAura_OnStanceLeave(creature);
        g_stance.erase(g);
        g_ccImmune.erase(g);
        g_ccImmuneOn.erase(g);
        LoomLoot_ForgetCorpse(g);   // shared per-corpse auto-loot de-dup (was g_looted)
        g_assist.erase(g);   // prune the DEFENSIVE party-assist throttle (else unbounded per-GUID growth)
        _acc.erase(g);
    }

private:
    std::unordered_map<ObjectGuid, uint32> _acc;   // per-creature throttle accumulator
};

// resolve an owner's first PASSIVE owned creature (water elemental / companion / guardian / pet).
namespace
{
    Creature* FindPassivePet(Player* owner)
    {
        if (!owner) return nullptr;
        // the controlled pet first (cheapest)
        if (Pet* pet = owner->GetPet())
            if (pet->IsAlive() && pet->GetReactState() == REACT_PASSIVE)
                return pet;
        // guardians/companions: scan the owner's summon/guardian list.
        for (Unit* gu : owner->m_Controlled)
            if (Creature* c = gu ? gu->ToCreature() : nullptr)
                if (c->IsAlive() && c->GetReactState() == REACT_PASSIVE && OwnerOf(c) == owner)
                    return c;
        return nullptr;
    }
}

// ═════════════════════════════════════════════════════════════════════════════
//  AUTO-LOOT + DEFENSIVE assist + DAMAGE-IMMUNITY hooks (UnitScript / PlayerScript)
// ═════════════════════════════════════════════════════════════════════════════
class LoomPetBehaviorUnitScript : public UnitScript
{
public:
    LoomPetBehaviorUnitScript() : UnitScript("LoomPetBehaviorUnitScript") {}

    // ── Behavior 5 PvE-only FULL DAMAGE immunity (PASSIVE) ───────────────────
    // Owned PASSIVE -> zero damage, ONLY when the attacker is NOT a Player and the owner is not in a
    // bg/arena/world-PvP context. The DEFENSIVE -25% reduction is the 9650010 aura (everywhere); this
    // hook does NOT touch DEFENSIVE (avoids double-dipping) and never touches player attackers.
    void ModifyMeleeDamage(Unit* target, Unit* attacker, uint32& damage) override
    {
        ApplyDamageImmunity(target, attacker, damage);
    }

    void ModifySpellDamageTaken(Unit* target, Unit* attacker, int32& damage, SpellInfo const* /*si*/) override
    {
        if (damage <= 0) return;
        uint32 d = uint32(damage);
        ApplyDamageImmunity(target, attacker, d);
        damage = int32(d);
    }

    void ModifyPeriodicDamageAurasTick(Unit* target, Unit* attacker, uint32& damage, SpellInfo const* /*si*/) override
    {
        ApplyDamageImmunity(target, attacker, damage);
    }

    // ── Behavior 4 DEFENSIVE party-assist ────────────────────────────────────
    // When a grouped player is damaged, each FULL group member's owned DEFENSIVE creature within
    // range assists the attacker (throttled per-pet, never yanked off a live victim, PvP-guarded).
    void OnDamage(Unit* attacker, Unit* victim, uint32& /*damage*/) override
    {
        if (!g_enabled || !attacker || !victim) return;
        Player* hurt = victim->ToPlayer();
        if (!hurt) return;
        Group* grp = hurt->GetGroup();

        auto tryAssist = [&](Player* member)
        {
            if (!member || !member->IsInWorld()) return;
            // NOTE: the PvP guard is per-TARGET below (a player attacker vs a non-PvP owner is skipped) so
            // a member's pets still assist against hostile NPCs even in a PvP zone — only player-vs-player
            // assistance is gated. owned = the member's controlled creatures (slot pet + guardians/companions;
            // GetPet() may also appear in m_Controlled, but the per-pet assist throttle de-dups within a tick).
            std::vector<Creature*> owned;
            if (Pet* pet = member->GetPet()) owned.push_back(pet);
            for (Unit* gu : member->m_Controlled)
                if (Creature* c = gu ? gu->ToCreature() : nullptr)
                    if (OwnerOf(c) == member) owned.push_back(c);
            for (Creature* c : owned)
            {
                if (!c || !c->IsAlive() || c->IsTotem()) continue;
                if (c->GetReactState() != REACT_DEFENSIVE) continue;
                if (c->GetVictim() && c->GetVictim()->IsAlive()) continue;   // keep current target
                if (!c->IsValidAttackTarget(attacker)) continue;
                if (attacker->IsPlayer() && attacker->ToPlayer()->IsPvP() && !member->IsPvP()) continue;
                if (!c->IsWithinDistInMap(attacker, g_aggroYd)) continue;
                uint32 now = getMSTime();
                uint32& last = g_assist[c->GetGUID()];
                if (last && getMSTimeDiff(last, now) < g_assistCdMs) continue;
                last = now;
                if (c->AI()) c->AI()->AttackStart(attacker);
            }
        };

        if (grp)
            for (GroupReference* ref = grp->GetFirstMember(); ref; ref = ref->next())
                tryAssist(ref->GetSource());
        else
            tryAssist(hurt);
    }

private:
    void ApplyDamageImmunity(Unit* target, Unit* attacker, uint32& damage)
    {
        if (!g_enabled || !target || !damage) return;
        Creature* c = target->ToCreature();
        if (!c) return;
        Player* owner = OwnerOf(c);
        if (!owner) return;
        // PvE-ONLY: a Player attacker, or any bg/arena/world-PvP owner context, disables the immunity.
        if (attacker && attacker->IsPlayer()) return;
        if (OwnerInPvpContext(owner)) return;

        // IMPORTANT: the DEFENSIVE -25% damage reduction is owned by the 9650010 AURA (a %-buff that
        // applies EVERYWHERE, per the user lock "the %-buffs may apply everywhere"). Do NOT also reduce
        // here or it double-dips. This hook is ONLY the PvE-gated FULL immunity for the PASSIVE stance.
        if (c->GetReactState() == REACT_PASSIVE)
            damage = 0;   // full damage immunity (PvE only — gated above)
    }
};

class LoomPetBehaviorPlayerScript : public PlayerScript
{
public:
    LoomPetBehaviorPlayerScript() : PlayerScript("LoomPetBehaviorPlayerScript") {}

    // Behavior 1 primary path: fires for IsPet()||IsTotem() owned killers.
    void OnPlayerCreatureKilledByPet(Player* owner, Creature* killed) override
    {
        if (!g_enabled || !owner || !killed) return;
        if (LoomLoot_AlreadyRouted(killed->GetGUID())) return;
        LoomLoot_MarkRouted(killed->GetGUID());
        LoomLoot_TransferCorpse(owner, killed);
    }

    // Behavior 1 fallback: Companions/Guardians are not Pet/Totem, so OnPlayerCreatureKill (fired for
    // the OWNER when their owned non-pet lands the kill — recipient tap already resolves pet->owner)
    // catches them. We verify the corpse is tapped to this player before transferring.
    void OnPlayerCreatureKill(Player* owner, Creature* killed) override
    {
        if (!g_enabled || !owner || !killed) return;
        if (LoomLoot_AlreadyRouted(killed->GetGUID())) return;
        // only auto-route if this kill is tapped to the player (their pet/guardian did it).
        if (killed->GetLootRecipient() != owner) return;
        LoomLoot_MarkRouted(killed->GetGUID());
        LoomLoot_TransferCorpse(owner, killed);
    }

    void OnPlayerLogout(Player* player) override
    {
        if (!player) return;
        // the player is leaving: reverse every passive grant where they are the RECIPIENT (their own
        // mods die with the Player, but grants they SOURCED onto others must be reversed too).
        ObjectGuid pg = player->GetGUID();
        for (auto it = g_passiveApplied.begin(); it != g_passiveApplied.end(); )
        {
            bool isRecipient = (it->first.first == pg);
            if (isRecipient)
            {
                // recipient's Player is going away -> mods vanish with it; just drop the snapshot.
                it = g_passiveApplied.erase(it);
            }
            else
                ++it;
        }
        // grants this player SOURCED (pet petGuid owned by them) onto OTHER online players: reverse so
        // the bonus does not linger on others after the source logs out.
        for (auto it = g_passiveApplied.begin(); it != g_passiveApplied.end(); )
        {
            Creature* src = ObjectAccessor::GetCreature(*player, it->first.second);
            Player* petOwner = src ? OwnerOf(src) : nullptr;
            if (petOwner == player || (!src))   // pet gone or owned by the leaving player
            {
                if (Player* r = ObjectAccessor::FindPlayer(it->first.first))
                {
                    ApplyAggregate(r, it->second, false);
                    r->UpdateAllStats();
                }
                it = g_passiveApplied.erase(it);
            }
            else
                ++it;
        }
    }
};

// ═════════════════════════════════════════════════════════════════════════════
//  WORLDSCRIPT — config + the PASSIVE +10% party-aura recompute driver (~1.5s)
// ═════════════════════════════════════════════════════════════════════════════
class LoomPetBehaviorWorldScript : public WorldScript
{
public:
    LoomPetBehaviorWorldScript() : WorldScript("LoomPetBehaviorWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled      = sConfigMgr->GetOption<bool>("Loom.PetBehavior.Enable", true) &&
                         sConfigMgr->GetOption<bool>("Loom.Enable", true);
        g_despawnYd    = sConfigMgr->GetOption<float>("Loom.PetBehavior.DespawnYards", 1000.0f);
        g_aggroYd      = sConfigMgr->GetOption<float>("Loom.PetBehavior.AggroYards", 150.0f);
        g_tickMs       = sConfigMgr->GetOption<uint32>("Loom.PetBehavior.TickMs", 400);
        g_atkSpeedPct  = sConfigMgr->GetOption<float>("Loom.PetBehavior.AttackSpeedPct", 25.0f);
        g_partyAuraPct = sConfigMgr->GetOption<float>("Loom.PetBehavior.PassivePartyPct", 10.0f) * 0.01f;
        g_assistCdMs   = sConfigMgr->GetOption<uint32>("Loom.PetBehavior.AssistCooldownMs", 1000);
        if (g_tickMs < 100) g_tickMs = 100;
        if (g_partyAuraPct < 0.0f) g_partyAuraPct = 0.0f;
        LOG_INFO("module", "mod-loom: pet behavior {} (despawn {:.0f}yd, aggro {:.0f}yd, +{:.0f}% atkspd, passive {:.0f}%).",
                 g_enabled ? "ENABLED" : "DISABLED", g_despawnYd, g_aggroYd, g_atkSpeedPct, g_partyAuraPct * 100.0f);
    }

    void OnUpdate(uint32 diff) override
    {
        if (!g_enabled) return;
        _acc += diff;
        if (_acc < 1500) return;   // passive party-aura recompute cadence
        _acc = 0;
        for (auto const& it : ObjectAccessor::GetPlayers())
        {
            Player* owner = it.second;
            if (!owner || !owner->IsInWorld() || !owner->GetSession()) continue;
            if (Creature* pet = FindPassivePet(owner))
                RecomputePassivePet(owner, pet);
        }
    }

private:
    uint32 _acc = 0;
};

void AddSC_loom_petbehavior()
{
    new LoomPetBehaviorAllCreatureScript();
    new LoomPetBehaviorUnitScript();
    new LoomPetBehaviorPlayerScript();
    new LoomPetBehaviorWorldScript();
}
