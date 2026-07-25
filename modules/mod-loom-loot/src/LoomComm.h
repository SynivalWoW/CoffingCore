/*
 * mod-loom-loot — LoomComm.h  (local copy of mod-loom's transport declarations)
 *
 * Provides DECLARATIONS only; the definitions (Loom::Send / Loom::RegisterHandler
 * / Loom::Split) link from mod-loom, which must be present alongside this module.
 * Keep the opcode values in sync with mod-loom/src/LoomComm.h.
 */
#ifndef MOD_LOOM_LOOT_COMM_H
#define MOD_LOOM_LOOT_COMM_H

#include "Define.h"
#include <functional>
#include <string>
#include <vector>

class Player;

namespace Loom
{
    constexpr char const* PREFIX = "AAM0x9";

    namespace CS
    {
        enum Op : uint32
        {
            REQUEST_ITEM_AFFIX_LABELS      = 316,
            // Affix Collection (this module owns the handlers). Clean 2600 band;
            // keep in sync with mod-loom/src/LoomComm.h.
            REQUEST_AFFIX_COLLECTION       = 2600,  // "" (catalog + owned)
            REQUEST_AFFIX_UNLOCK           = 2601,  // "<affixId>"
            REQUEST_AFFIX_COLLECTION_APPLY = 2602,  // "<affixId>,<bag>,<slot>"
            REQUEST_AFFIX_GRANT_ALL        = 2603,  // "" (GM only)
            // B2 — per-item affix rank upgrade (gold + Emblem of Frost).
            REQUEST_AFFIX_UPGRADE          = 2605,  // "<bag>,<slot>,<slotIdx>"
            REQUEST_AFFIX_ITEM_STATE       = 2606,  // "<bag>,<slot>"  (on-gear affixes + ranks)
        };
    }

    namespace SS
    {
        enum Op : uint32
        {
            SEND_ITEM_AFFIX_LABELS             = 515,
            // Affix Collection — keep in sync with mod-loom/src/LoomComm.h.
            SEND_AFFIX_COLLECTION              = 2600,  // "<ownedCsv>|<affixId>,<tier>,<gold>,<stat>,<name>;..."
            SEND_AFFIX_UNLOCK_RESULT           = 2601,  // "1,<affixId>" | "0,<reason>"
            SEND_AFFIX_COLLECTION_APPLY_RESULT = 2602,  // "1,<affixName>" | "0,<reason>"
            SEND_AFFIX_GRANT_ALL_RESULT        = 2603,  // "1,<count>" | "0,<reason>"
            // B2 — per-item affix rank upgrade.
            SEND_AFFIX_UPGRADE_RESULT          = 2605,  // "1,<newRank>,<gold>,<emblems>" | "0,<reason>"
            SEND_AFFIX_ITEM_STATE              = 2606,  // "<slotIdx>,<kind>,<affixId>,<rank>,<gold>,<emblems>,<name>;..." | "" (none)
        };
    }

    using Handler = std::function<void(Player* /*player*/, std::string const& /*body*/)>;

    void RegisterHandler(uint32 opcode, Handler handler);
    void Send(Player* player, uint32 opcode, std::string const& body);
    std::vector<std::string> Split(std::string const& s, char delim);
}

#endif // MOD_LOOM_LOOT_COMM_H
