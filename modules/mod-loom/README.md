# Loom on Conquest of AzerothCore

Use the existing static CoAC module build. Reconfigure to discover the new
siblings; the normal server updater owns the pending database migrations.
The client addon lives in Patch-ZZZZSyn1.mpq and uses CoAC's addon transport.

## Current implementation

- **Loom Hub:** micro-menu launcher and /loomhub; a grouped left sidebar and
  persistent Classic, Material, and Cognac themes. Wallet, perks, skill boards, pairing, creature auto-loot
  settings, and Checkpoints. Wardrobe and Vanity use CoAC's native UI when
  available. Prestige counters use the native API; Chromie handles resets.
- **Wallet and Perks:** existing balances and receipts are preserved. The 60
  shared designs and capstones are visible. Field Scholar and Wayfinder are
  implemented; Bound Heart remains a distinct legacy entry to preserve ranks.
  Other shared designs stay locked until their mechanics exist.
- **Paragon and Ascendance:** three boards per class, four for Druid, and one
  active Ascendance. Starter boards share topology and effect families.
- **Dual Class:** persistent pairing without modifying native spells, talents,
  powers, or class. Does not grant secondary spells, perks, or set bonuses.
- **Loot:** claimable open-world creature loot is collected by default, solo or grouped,
  with no perk or addon requirement. The Hub offers a per-character opt-out.
  Group assignment and roll rules are unchanged; bag overflow stays on the corpse.
- **Checkpoints:** prior Wayfinder behavior is retained; discovery and travel
  still require live verification.

## Remaining ports

| System | Next integration boundary |
| --- | --- |
| Class perks / sets | Audit CoAC spell/rank tags. Require 15 implemented perks per playable class; combine both active sets. |
| Dual-class combat | Track Loom-owned spells separately; validate secondary specialization and power adapters. |
| Affixes / Heroic tags | Allocate noncolliding IDs and preserve item-instance transfers. Legacy 611xxx IDs collide with native CoAC spells. |
| Attunement | Track equipped instances; apply the requested 2% via native stat modifiers, not the legacy entry-keyed permanent bonuses. |
| World Harvester / resource bank | Use object-specific range, skill, lock, ownership, and quest gates; add transactional resource routing. |
| Last Vigil / Stronghold / Guild | Replace the Manastorm reward dependency; validate phase ownership and guild entitlements, including recovery quests. |
| Torment | Normal plus I–X only. Opcode 2970 previews eligibility; it does not change difficulty, rewards or world state. Keep bonus rolls separate from corpse loot. |

### Torment isolation handoff

The Hub sends Normal as `1`, Torment I as `2`, and Torment X as `11`. These are Loom wire IDs, not CoAC dungeon difficulty enums. The higher Ebonhold tiers remain research only. Check eligibility on the server (alive, out of combat, outside instances, rested).

For the next server milestone, start with Normal and I. In `MapMgr::CreateMap`, ordinary continents use the base map; scripted private outdoor copies use an owner and allowed members. Do not use a character's private copy as a shared public tier. Preserve native quest phases inside each layer. In `MapInstanced::CreateInstanceForPlayer`, normal dungeon and raid routing consults the destination instance save and native difficulty. Do not treat a Torment wire ID as a native difficulty or replace existing binds.

Solo acceptance: kill a specific outdoor spawn on I, return via an inn to Normal before its respawn, and verify the Normal creature is alive. Repeat across a continent transfer and relog. Verify that an existing native raid bind survives switching and returning. Only advertise a successful switch once the destination map is entered; failed transfers must leave both the saved and effective tier unchanged.
| Open-world flying | Verify positive mount-zone policy and matching client data. A veto hook cannot authorize new flight areas. |
| Saved builds / enchants | Validate imports, spell identity, and ownership against CoAC. |

No new Loom Challenges or Manastorm system is introduced. Native CoAC modules
are not removed or reconfigured by this source change.
