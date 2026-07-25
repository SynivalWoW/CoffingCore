# CoffingQuest client patch — build & art-pack import

How to turn the staged content into a `patch` MPQ the client loads, and how the
big art extraction (`C:\MPQ Editor\New folder`) relates to it.

## The art pack in one line
`C:\MPQ Editor\New folder` = **45.1 GB / 364,155 files of pure ART** (170k BLP,
60k M2, 25k WMO, 89k skin, 17k anim). **No DBCs, no server data.** Models are
already **WotLK-native** (M2 `MD20` v264, WMO v17) — it's a *retroported* modern
pack, so it loads on 3.3.5 as-is. It is **client** content only ("a patch for the
server" = the patch MPQ players download; the worldserver itself uses none of it).

**Do NOT pack all 45 GB.** A 45 GB patch is undeployable and ~all of it is
unreferenced. Import only what the server/UI actually points at (curated).

## What is staged now → `C:\MPQ Editor\Patch-CQ3`
- `Interface\Icons\*`  — 22,663 icons (every modern spell/item icon; covers the
  mod-loom item_template icons, custom spells, and the bundled UIs).
- `Interface\Glues\*`  — 1,238 login/glue art files (pairs with Noa's GlueXML).

That's the referenced slice today. **Custom models/WMOs are added later, one at a
time, only when a DBC actually references them** (e.g. a CreatureDisplayInfo /
ItemDisplayInfo row points at `Creature\foo\foo.m2`). Until a DBC references it, a
model in the patch is dead weight.

### Junk to exclude if you ever pull more from the pack
`.phys`, `.bone`, `.skel`, `.json`, `.cmd`, and the `unknown\*.blp`
(FileDataID-named) — modern leftovers the 3.3.5 client ignores. Keep `.m2`,
`.skin`, `.anim`, `.blp`, `.wmo`.

## Build the MPQ (Ladik's MPQEditor)
The staging folder mirrors MPQ internal paths, so building is a straight folder
add. In **MPQEditor.exe**:

1. *File → New MPQ* → name it so it **loads after** the base archives. On this
   server the proven last-loader is **`Data\enUS\patch-enUS-Z.MPQ`** (or any
   `patch-?.MPQ` that sorts late). Pick a max-file-count comfortably above the
   staged count (e.g. 32768).
2. Drag `Patch-CQ3\Interface` into the archive root (keep the `Interface\...`
   path). *Add → with subfolders.*
3. Flush/Compact, close. Drop the MPQ in the client's `Data\enUS\`.

Console alternative (run on your machine; it's interactive/GUI-ish headless):
`MPQEditor.exe /console build.txt` where build.txt contains:
```
new "C:\path\Data\enUS\patch-enUS-Z.MPQ" 32768
add "C:\path\Data\enUS\patch-enUS-Z.MPQ" "C:\MPQ Editor\Patch-CQ3\*" "" /r /c
flush "C:\path\Data\enUS\patch-enUS-Z.MPQ"
```

## Custom icons for the mod-loom items (optional polish)
`mod_loom_items_world.sql` makes the resource/currency items (AE/TE essences,
mystic scroll, boosters, Coins/Bolts) use **existing stock icons** via displayid
sub-queries — so they work with **no DBC patching**. To give them bespoke icons
from this art pack:
1. Pick icons from `Interface\Icons\` (already staged).
2. Add an **ItemDisplayInfo.dbc** row per item with `InventoryIcon[0]` = the icon
   name (no path/ext), into a `DBFilesClient\ItemDisplayInfo.dbc` in this patch.
3. Repoint each `item_template.displayid` to the new ItemDisplayInfo id.
(ItemDisplayInfo is a client+server DBC; edit with the Retroport toolkit / a DBC
editor — not doable as raw text.)
