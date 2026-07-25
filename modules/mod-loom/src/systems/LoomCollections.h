/*
 * mod-loom — LoomCollections.h
 *
 * Appearance Collections (transmog wardrobe), recreated for client 3.3.5.12340.
 *
 * Model: an *appearance* is an item displayID (ItemDisplayInfo.dbc id). The
 * server derives the per-slot catalog from the loaded item_template store
 * (deduped by displayID, grouped by InventoryType), tracks which appearances an
 * ACCOUNT has collected (`account_loom_appearances`), and applies a chosen
 * appearance to an equipped slot by overriding the player's visible-item entry
 * (`character_loom_transmog`). On stock 3.3.5 the client renders any displayID
 * for the wearer's race/gender automatically, so no per-race/gender splitting is
 * needed for real items — only the displayID override.
 *
 * Wire contract (§3b of the Wardrobe finish design — final form; the client's
 * single SS handler owner is !LoomShim\collections.lua, LoomWardrobe is
 * send-only):
 *   appearanceID == item displayID; categoryID == item InventoryType.
 *   CS 2000 REQUEST_APPEARANCE_CATALOG   "<cat>,<page>"  (page 0-based, 200
 *                                        rows/page; legacy "<cat>" = whole
 *                                        category, kept)
 *   SS 2000 SEND_APPEARANCE_CATALOG      "<cat>,<page>,<total>|<disp>,<entry>,
 *                                        <qual>;..."  (legacy "<cat>|rows" kept)
 *   CS 2001 REQUEST_APPEARANCE_COLLECTED ""  (empty = force full snapshot)  or
 *                                        "<count>,<fnv32>"  (delta check: count +
 *                                        FNV-1a %08x over the ascending ids
 *                                        joined by single spaces)
 *   SS 2001 SEND_APPEARANCE_COLLECTED    "=<id> <id> ..." snapshot (reset+set) ·
 *                                        "<id> <id> ..." incremental merge ·
 *                                        "#" up-to-date (delta hash matched)
 *   CS 2002 REQUEST_SET_APPEARANCE       "<cat>,<appId>"  (appId 0 = restore the
 *                                        real item, 4294967295 = hide slot, else
 *                                        displayId to apply)
 *   SS 2002 SEND_SET_APPEARANCE_RESULT   "<cat>,1,<appId>" success (appId echoed) ·
 *                                        "<cat>,0,<reason>" failure ·
 *                                        "*<slot>:<appId>;..." transmog-state push
 *                                        (full per-slot map; slot = EQUIPMENT_SLOT
 *                                        0-18, appId 4294967295 = hidden; sent on
 *                                        login, after every successful set, and
 *                                        after answering any CS 2001)
 */
#ifndef MOD_LOOM_COLLECTIONS_H
#define MOD_LOOM_COLLECTIONS_H

#include "Define.h"

class Player;

namespace Loom
{
    namespace Collections
    {
        // Master enable (Loom.Collections.Enable && Loom.Enable).
        bool Enabled();
    }
}

void AddSC_loom_collections();

#endif // MOD_LOOM_COLLECTIONS_H
