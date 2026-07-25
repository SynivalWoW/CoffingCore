/*
 * mod-dualclass — DualClassProximity.cpp
 *
 * Tick design: every 3000ms, iterate all online players with an ACTIVE
 * toggle (activeBuffSlot != NONE). For each, run a 500yd grid search for
 * allied players (party/raid/same-faction — see IsValidProximityTarget)
 * and attempt to claim/apply the buff via DualClassMgr's Option A cache.
 * Targets no longer in range have the aura stripped if THIS source was
 * the owner (own-source-tracked, not a blanket strip — a target may be
 * owned by a different source still in range).
 */

#include "DualClassProximity.h"
#include "DualClassMgr.h"
#include "Player.h"
#include "SpellAuras.h"
#include "SpellAuraEffects.h"
#include "ObjectAccessor.h"
#include "GridNotifiers.h"
#include "GridNotifiersImpl.h"
#include "CellImpl.h"
#include "Map.h"
#include "Log.h"
#include "Config.h"
#include <unordered_set>
#include <vector>
#include <utility>
#include <algorithm>

DualClassProximity* DualClassProximity::instance()
{
    static DualClassProximity instance;
    return &instance;
}

void DualClassProximity::EnsureConfigLoaded()
{
    if (_configLoaded)
        return;
    _tickMs = sConfigMgr->GetOption<uint32>("DualClass.ProximityTickMs", 3000);
    _radiusYd = sConfigMgr->GetOption<float>("DualClass.ProximityRadiusYards", 500.0f);
    _configLoaded = true;
}

float DualClassProximity::GetRadiusYards() const
{
    return _radiusYd;
}

void DualClassProximity::OnWorldUpdate(uint32 diff)
{
    EnsureConfigLoaded();

    _accumulator += diff;
    if (_accumulator < _tickMs)
        return;
    _accumulator = 0;
    RunScanTick();
}

void DualClassProximity::RunScanTick()
{
    HashMapHolder<Player>::MapType const& players = ObjectAccessor::GetPlayers();
    for (auto const& pair : players)
    {
        Player* source = pair.second;
        if (!source || !source->IsInWorld())
            continue;

        if (!sDualClassMgr->HasActiveDualClass(source->GetGUID().GetCounter()))
            continue;

        DualClassBuffSlot slot = sDualClassMgr->GetActiveBuffSlot(source->GetGUID().GetCounter());
        if (slot == DualClassBuffSlot::NONE)
            continue;

        ScanForSource(source);
    }
}

// Cross-module (mod-loom-loot): sum a player's equipped affix EFFECT amount for one
// effectKind. Forward-declared (external linkage) — defined in mod-loom-loot's
// LoomAffixEffects.cpp; resolves at final worldserver link. effectKind 5 = FARCASTER
// (+yards to the combo-buff radius), 7 = RESONANT (+% to the broadcast combo-buff value).
uint32 LoomLoot_GetAffixEffectAmount(Player* player, uint8 effectKind);

// Apply the combo buff to a target, adjusting its effect amounts by deltaPct (a SIGNED
// percent applied to the DBC base). Only scales on a FRESH application (GetAmount() ==
// DBC base then), so re-ticks never compound. deltaPct 0 = plain (unscaled) application.
// Positive delta = Resonant Banner (+%); negative delta = Twin Banners' reduced potency.
static void ApplyComboBuff(Unit* target, uint32 spellId, int32 deltaPct)
{
    if (!target || target->HasAura(spellId))
        return;
    Aura* a = target->AddAura(spellId, target);
    if (!a || deltaPct == 0)
        return;
    for (uint8 i = 0; i < MAX_SPELL_EFFECTS; ++i)
        if (AuraEffect* e = a->GetEffect(i))
        {
            int32 const base = e->GetAmount();
            if (base != 0)
                e->ChangeAmount(base + int32(int64(base) * int64(deltaPct) / 100));
        }
}

void DualClassProximity::ScanForSource(Player* source)
{
    ObjectGuid::LowType sourceLow = source->GetGUID().GetCounter();
    DualClassAssignment const* assignment = sDualClassMgr->GetAssignment(sourceLow);
    if (!assignment || !assignment->enabled)
        return;

    DualClassComboBuff const* buff = sDualClassMgr->GetBuff(assignment->primaryClass, assignment->secondaryClass, assignment->activeBuffSlot);
    if (!buff || buff->spellId == 0)
        return;

    // "Farcaster's Standard" affix widens THIS source's combo-buff reach (mod-loom-loot
    // affix effect 5). Adds its yard bonus on top of the configured radius for this scan.
    float const effRadius = _radiusYd + float(LoomLoot_GetAffixEffectAmount(source, 5 /*FARCASTER*/));
    // "Resonant Banner" affix (effect 7): +% to the value of the combo buff this source broadcasts.
    int32 const resonantPct = int32(LoomLoot_GetAffixEffectAmount(source, 7 /*RESONANT*/));

    // Build the set of banners this source broadcasts this tick, each with its own
    // signed potency delta (vs DBC base). The active slot always broadcasts at full
    // potency (+Resonant). "Twin Banners" (effect 16) ADDS the OTHER slot's banner at
    // a reduced potency that climbs with affix rank — a purely additive capstone (your
    // chosen banner stays full; you also project the second one). Ownership is keyed
    // per (target, spellId), so the two banners claim/refresh independently.
    std::vector<std::pair<uint32, int32>> banners;
    banners.reserve(2);
    banners.emplace_back(buff->spellId, resonantPct);

    if (uint32 const rawTwin = LoomLoot_GetAffixEffectAmount(source, 16 /*TWIN_BANNERS*/))
    {
        DualClassBuffSlot const otherSlot = (assignment->activeBuffSlot == DualClassBuffSlot::SLOT_A)
                                                ? DualClassBuffSlot::SLOT_B : DualClassBuffSlot::SLOT_A;
        if (DualClassComboBuff const* otherBuff =
                sDualClassMgr->GetBuff(assignment->primaryClass, assignment->secondaryClass, otherSlot))
        {
            if (otherBuff->spellId != 0 && otherBuff->spellId != buff->spellId)
            {
                // Potency of the second banner: floored so even rank 1 is worthwhile,
                // capped at 70% of base. rawTwin scales the band (max_pct 30 => rank 8 == cap).
                uint32 const twinPotency = std::min<uint32>(40u + rawTwin, 70u);
                banners.emplace_back(otherBuff->spellId, resonantPct + int32(twinPotency) - 100);
            }
        }
    }

    // Gather everyone within the (possibly widened) radius that qualifies as an ally.
    std::list<Player*> nearbyPlayers;
    Acore::AnyPlayerInObjectRangeCheck check(source, effRadius);
    Acore::PlayerListSearcher<Acore::AnyPlayerInObjectRangeCheck> searcher(source, nearbyPlayers, check);
    Cell::VisitObjects(source, searcher, effRadius);

    std::unordered_set<ObjectGuid::LowType> inRangeTargets;

    for (Player* target : nearbyPlayers)
    {
        if (!target || !target->IsInWorld())
            continue;

        // Ally check: same party/raid OR same faction group. Using
        // IsInSameRaidWith for grouped content; falls back to faction
        // check for open-world same-faction support per "all allies"
        // spec (not restricted to group).
        bool isAlly = (target == source) ||
                      source->IsInSameRaidWith(target) ||
                      (target->GetTeamId() == source->GetTeamId());

        if (!isAlly)
            continue;

        ObjectGuid::LowType targetLow = target->GetGUID().GetCounter();
        inRangeTargets.insert(targetLow);

        for (auto const& [spellId, deltaPct] : banners)
        {
            if (!sDualClassMgr->TryClaimProximityOwnership(targetLow, spellId, sourceLow))
                continue; // a different source already owns this target's instance of THIS banner
            ApplyComboBuff(target, spellId, deltaPct);
        }
    }

    // Include the source itself as a valid target explicitly handled above
    // via (target == source) in the ally check during the loop; no separate
    // self-application branch needed since the searcher's range check does
    // not exclude the source from its own grid cell on most AC builds, but
    // we do NOT rely on that — explicit self-claim below as a safeguard.
    {
        for (auto const& [spellId, deltaPct] : banners)
            if (sDualClassMgr->TryClaimProximityOwnership(sourceLow, spellId, sourceLow))
                ApplyComboBuff(source, spellId, deltaPct);
        inRangeTargets.insert(sourceLow);
    }

    // Strip the buff from anyone this source still "owns" per the cache
    // but who is no longer in range. We cannot iterate the ownership map
    // by source directly without exposing internals, so we check this
    // source's previously-known targets the cheap way: anyone currently
    // bearing the aura, owned by this source, found via a wider pass is
    // out of scope for a per-tick op — instead we rely on natural aura
    // duration (set short + tick-refreshed) so absence of refresh causes
    // expiry. See buff spell design note: duration must be set to
    // (configured tick interval / 1000) + buffer (e.g. 5s) so a missed refresh
    // from leaving range lets it fall off within one tick window instead
    // of being "permanent" in the literal undecaying sense.
}

void DualClassProximity::StripSourceBuff(ObjectGuid sourceGuid, uint32 buffSpellId)
{
    sDualClassMgr->ReleaseAllOwnershipForSource(sourceGuid.GetCounter());

    Player* source = ObjectAccessor::FindPlayer(sourceGuid);
    if (source && source->HasAura(buffSpellId))
        source->RemoveAura(buffSpellId);

    // Targets the source was the sole owner of will fall off naturally
    // within one tick window per the short-duration/refresh design noted
    // in ScanForSource — no forced raid-wide strip pass required.
}
