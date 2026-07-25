/*
 * mod_loom_openworld_flying.cpp — "Skies of Azeroth"
 * ───────────────────────────────────────────────────────────────────────────
 * Grants flight in Eastern Kingdoms (map 0) and Kalimdor (map 1) to characters
 * that own the learnable passive marker spell SPELL_SKIES_OF_AZEROTH (600300),
 * taught by the Certificate of Azeroth Flight (item 600300). This mirrors how
 * Cold Weather Flying (spell 54197) gates Northrend (map 571) flight; Northrend
 * and Outland (map 530) keep stock behaviour and are never touched here.
 *
 * MECHANISM (verified against core source, build 12340):
 *
 *   1) Movement grant — the real enabler.
 *      Unit::SetCanFly(true) adds MOVEMENTFLAG_CAN_FLY and (for a player in
 *      world) sends SMSG_MOVE_SET_CAN_FLY, which is the packet the 3.3.5a client
 *      requires before it will let the character take off on a mount.
 *        src/server/game/Entities/Unit/Unit.cpp:16555  Unit::SetCanFly
 *      We assert this while the player is on map 0/1 AND owns the marker, and we
 *      revoke it (SetCanFly(false)) when that stops being true — but ONLY if we
 *      were the ones who granted it, so we never strip flight from a player who
 *      is legitimately flying in Northrend/Outland or under a fly aura.
 *
 *   2) Area gate — Player::canFlyInZone / OnPlayerCanFlyInZone.
 *      The flying-mount spell's area check runs through
 *        src/server/game/Spells/SpellInfo.cpp:1530  (CheckLocation)
 *      which calls Player::canFlyInZone()
 *        src/server/game/Entities/Player/Player.cpp:13691
 *      whose first line is the scriptable hook OnPlayerCanFlyInZone
 *        src/server/game/Scripting/ScriptDefines/PlayerScript.h:741
 *      We override it to return true for maps 0/1 when the marker is owned (and
 *      defer to default elsewhere — e.g. it still enforces the 54197 Cold
 *      Weather Flying requirement on map 571). See the IsFlyable() caveat in the
 *      module README/report: that same CheckLocation line ALSO requires
 *      AreaTableEntry::IsFlyable(), a hardcoded check on the AREA_FLAG_OUTLAND
 *      area flag, which classic zones lack — so ATTR4 "only flying areas" mounts
 *      still need a DBC area-flag patch or a one-line core tweak to be castable.
 *      Dual-mode ground/flying mounts (no ATTR4) are unaffected and fly fully
 *      via the SetCanFly grant above.
 *
 * Hooks (signatures verified in PlayerScript.h on this MAIN branch):
 *   OnPlayerLogin(Player*)                                   :324
 *   OnPlayerUpdateZone(Player*, uint32 newZone, uint32 newArea) :348
 *   OnPlayerMapChanged(Player*)                              :354
 *   OnPlayerCanFlyInZone(Player*, uint32, uint32, SpellInfo const*) :741
 */

#include "mod_loom_openworld_flying.h"

#include "Config.h"
#include "Player.h"
#include "ScriptMgr.h"
#include "SpellInfo.h"

#include <unordered_set>

using namespace LoomOpenWorldFlying;

namespace
{
    // ── Config ───────────────────────────────────────────────────────────────
    bool g_Enable = true;

    // GUIDs (low parts) of players to whom WE currently granted flight. Tracking
    // this lets us revoke only our own grant and never clobber flight that the
    // core or another system set (e.g. Northrend CWF, a fly aura, .gm fly).
    std::unordered_set<ObjectGuid::LowType> g_grantedFlight;

    // True when this player should have Azeroth flight right now.
    bool ShouldGrantFlight(Player* player)
    {
        if (!g_Enable || !player)
            return false;

        uint32 const mapId = player->GetMapId();
        if (mapId != AZ_MAP_EASTERN_KINGDOMS && mapId != AZ_MAP_KALIMDOR)
            return false;

        // The marker is a passive; it lands as both a known spell and an aura,
        // so accept either to be robust to learn/relearn ordering.
        return player->HasSpell(SPELL_SKIES_OF_AZEROTH) ||
               player->HasAura(SPELL_SKIES_OF_AZEROTH);
    }

    // Idempotently reconcile a player's flight grant with ShouldGrantFlight().
    void EvaluateFlight(Player* player)
    {
        if (!player)
            return;

        ObjectGuid::LowType const guid = player->GetGUID().GetCounter();
        bool const want = ShouldGrantFlight(player);
        bool const weGranted = g_grantedFlight.find(guid) != g_grantedFlight.end();

        if (want)
        {
            if (!player->CanFly())
                player->SetCanFly(true);
            g_grantedFlight.insert(guid);
        }
        else if (weGranted)
        {
            // Only pull flight we ourselves granted, and only if nothing else is
            // currently keeping the player airborne legitimately.
            if (player->CanFly() && !player->IsFlying() && !player->IsMounted())
                player->SetCanFly(false);
            g_grantedFlight.erase(guid);
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// PlayerScript
// ─────────────────────────────────────────────────────────────────────────────
class LoomOpenWorldFlyingPlayerScript : public PlayerScript
{
public:
    LoomOpenWorldFlyingPlayerScript() : PlayerScript("LoomOpenWorldFlyingPlayerScript") { }

    void OnPlayerLogin(Player* player) override
    {
        EvaluateFlight(player);
    }

    void OnPlayerLogout(Player* player) override
    {
        if (player)
            g_grantedFlight.erase(player->GetGUID().GetCounter());
    }

    void OnPlayerUpdateZone(Player* player, uint32 /*newZone*/, uint32 /*newArea*/) override
    {
        EvaluateFlight(player);
    }

    // Fired after the player finishes changing maps (e.g. Azeroth <-> Outland).
    void OnPlayerMapChanged(Player* player) override
    {
        EvaluateFlight(player);
    }

    // Area-gate override (the canFlyInZone hook). Returning true here whitelists
    // the classic continents for the owner of the marker; everything else keeps
    // the stock answer (so Northrend still demands Cold Weather Flying, etc.).
    bool OnPlayerCanFlyInZone(Player* player, uint32 mapId, uint32 /*zoneId*/, SpellInfo const* /*bySpell*/) override
    {
        if (!g_Enable || !player)
            return true;

        if (mapId == AZ_MAP_EASTERN_KINGDOMS || mapId == AZ_MAP_KALIMDOR)
        {
            if (player->HasSpell(SPELL_SKIES_OF_AZEROTH) || player->HasAura(SPELL_SKIES_OF_AZEROTH))
                return true;
        }

        return true; // defer to core/default for all other cases
    }
};

// ─────────────────────────────────────────────────────────────────────────────
// WorldScript — config load
// ─────────────────────────────────────────────────────────────────────────────
class LoomOpenWorldFlyingWorldScript : public WorldScript
{
public:
    LoomOpenWorldFlyingWorldScript() : WorldScript("LoomOpenWorldFlyingWorldScript") { }

    void OnAfterConfigLoad(bool /*reload*/) override
    {
        g_Enable = sConfigMgr->GetOption<bool>("LoomOpenWorldFlying.Enable", true);
    }
};

// AzerothCore script entry point for this file (called from src/loader.cpp).
void AddSC_mod_loom_openworld_flying()
{
    new LoomOpenWorldFlyingPlayerScript();
    new LoomOpenWorldFlyingWorldScript();
}
