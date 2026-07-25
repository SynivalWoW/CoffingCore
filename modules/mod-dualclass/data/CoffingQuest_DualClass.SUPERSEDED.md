# CoffingQuest_DualClass — moved (2026-07-17)

The client addon that lived here (`CoffingQuest_DualClass.lua`, written 2026-07-01) was **never deployed**
to the client, and its request could never be answered: it used
`SendAddonMessage(ADDON_PREFIX, "REQUEST_STATE", ...)`, but `DualClassAddonComm.cpp:67` compares
`msg != "REQUEST_STATE"` exactly — and AC hands that hook the RAW wire, i.e. `"CQDualClass\tREQUEST_STATE"`.
So the compare never matched and the display layer was dead (`dualclass_character` = 0 rows).

**Canonical addon is now:**
`modules/mod-loom/client/Interface/AddOns/CoffingQuest_DualClass/`  (the deployed client-addon tree)

It merges this file's `UnitClass()` shadow with a Loom Hub panel (combo display + proximity-buff
toggle) and a working request path. Both files declared `/dualclass`, so they must never ship together.

The old files are kept here as `*.superseded` for reference only. Do not deploy them.
