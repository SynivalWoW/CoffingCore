/*
 * mod-dualclass — DualClassProximity.h
 * Implements the player-toggle, 500yd radius, 3-second tick proximity
 * buff system. WorldScript::OnUpdate driven (no separate thread).
 */

#ifndef DUALCLASS_PROXIMITY_H
#define DUALCLASS_PROXIMITY_H

#include "Common.h"
#include "ObjectGuid.h"

class Player;

class DualClassProximity
{
public:
    static DualClassProximity* instance();

    // Called from WorldScript::OnUpdate. Internally gated to fire every
    // configured tick interval (DualClass.ProximityTickMs, default 3000ms)
    // regardless of how often OnUpdate fires. Config is read once and
    // cached on first call — a live .conf reload will not retune this
    // mid-session without a server restart, which is acceptable for a
    // tuning value not expected to change during live play.
    void OnWorldUpdate(uint32 diff);

    // Forces an immediate strip of a source's proximity buff from all
    // targets it currently owns — called on logout, dual-class removal,
    // or toggle-off.
    void StripSourceBuff(ObjectGuid sourceGuid, uint32 buffSpellId);

    // Radius in yards for the proximity scan, read from
    // DualClass.ProximityRadiusYards (default 500).
    float GetRadiusYards() const;

private:
    DualClassProximity() = default;

    void RunScanTick();
    void ScanForSource(Player* source);
    void EnsureConfigLoaded();

    uint32 _accumulator = 0;
    uint32 _tickMs = 3000;
    float _radiusYd = 500.0f;
    bool _configLoaded = false;
};

#define sDualClassProximity DualClassProximity::instance()

#endif // DUALCLASS_PROXIMITY_H
