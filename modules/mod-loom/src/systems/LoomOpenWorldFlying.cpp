/*
 * mod-loom — LoomOpenWorldFlying.cpp
 *
 * FIX #9 — open-world flying. By default the 3.3.5a client refuses to mount a
 * flying mount in Eastern Kingdoms (map 0) and Kalimdor (map 1): the area is not
 * flagged "flyable", so the server rejects the cast with "You can't use that
 * here". The flyability test is AreaTableEntry::IsFlyable(), which is simply
 * `flags & AREA_FLAG_OUTLAND` (0x400) — see
 *   src/server/shared/DataStores/DBCStructure.h  AreaTableEntry::IsFlyable()
 *   src/server/shared/DataStores/DBCEnums.h       AREA_FLAG_OUTLAND = 0x00000400
 *
 * This unit opens up flying across both continents SERVER-SIDE ONLY (no client
 * DBC edit): at startup it walks sAreaTableStore and ORs AREA_FLAG_OUTLAND into
 * the flags of every area on map 0 or map 1, via the same const_cast-over-the-
 * DBC-store idiom the core itself uses for area-flag fixups
 * (src/server/game/Spells/SpellInfoCorrections.cpp ~line 5286). We never set
 * AREA_FLAG_NO_FLY_ZONE, so no area is turned into a no-fly zone.
 *
 * Gating mirrors the other mod-loom WorldScripts (e.g. LoomMounts.cpp):
 *   Loom.OpenWorldFlying.Enable (default true) && Loom.Enable (default true).
 * The work happens in OnStartup() — that runs after the DBC stores are loaded,
 * which OnBeforeConfigLoad does not guarantee. The enable flag is latched in
 * OnBeforeConfigLoad so a config reload can disable it before the next boot.
 */

#include "Config.h"
#include "DBCStores.h"
#include "DBCStructure.h"
#include "Log.h"
#include "ScriptMgr.h"

namespace
{
    bool g_enabled = true;
}

// ============================================================================
// WorldScript — flags every map 0 / map 1 area as flyable at startup.
// ============================================================================
class LoomOpenWorldFlyingWorldScript : public WorldScript
{
public:
    LoomOpenWorldFlyingWorldScript() : WorldScript("LoomOpenWorldFlyingWorldScript") {}

    void OnBeforeConfigLoad(bool /*reload*/) override
    {
        g_enabled = sConfigMgr->GetOption<bool>("Loom.OpenWorldFlying.Enable", true) &&
                    sConfigMgr->GetOption<bool>("Loom.Enable", true);

        LOG_INFO("module", "mod-loom: open-world flying {}.", g_enabled ? "ENABLED" : "DISABLED");
    }

    void OnStartup() override
    {
        if (!g_enabled)
            return;

        uint32 patched = 0;
        for (uint32 i = 0; i < sAreaTableStore.GetNumRows(); ++i)
        {
            if (AreaTableEntry* areaEntry = const_cast<AreaTableEntry*>(sAreaTableStore.LookupEntry(i)))
            {
                // Eastern Kingdoms (0) and Kalimdor (1) only. ORing OUTLAND makes
                // IsFlyable() return true; we never touch AREA_FLAG_NO_FLY_ZONE.
                if (areaEntry->mapid == 0 || areaEntry->mapid == 1)
                {
                    areaEntry->flags |= AREA_FLAG_OUTLAND;
                    ++patched;
                }
            }
        }

        LOG_INFO("module", "mod-loom: open-world flying — flagged {} areas (maps 0/1) as flyable.", patched);
    }
};

void AddSC_loom_open_world_flying()
{
    new LoomOpenWorldFlyingWorldScript();
}
