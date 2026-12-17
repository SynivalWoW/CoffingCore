# Paragon board anatomy and the Loom mapping

Reference: Diablo IV's Paragon Board, as described in Blizzard's December 2021 quarterly update and the
Maxroll, IGN, PureDiablo and Mythic Drop board guides. The released board is a square tile grid (19x19 in the
2022 design; the 2021 prototype was 21x21). Loom uses a normalized 0-100 canvas rather than tiles, but keeps
the board's functional anatomy.

## Diablo IV board facts used here

| Element | Diablo IV | Loom equivalent |
|---|---|---|
| Entry | One Gate tile in the centre of each board edge; the gate used to enter is the entry, the other three are exits | Board root at `(50, 88)`, bottom edge; one rank, +1% board effect |
| Gate bonus | +5 to all four core attributes | +1% of the board's effect, paid once |
| Normal / Magic nodes | Stat and minor affix nodes in clusters | Two ranked branches at `(30, 68)` and `(62, 68)`, three ranks each; the left branch is terminal |
| Rare nodes | Six per non-starter board, with an attribute threshold bonus | The two three-rank branch nodes; Loom has no attribute thresholds |
| Legendary node | One per non-starter board, at the board centre | `(50, 44)`, one rank, 2.5% of the board's effect |
| Glyph socket | One per board; a glyph scales from allocated nodes in its radius | Not implemented; no glyph item or radius model exists in Loom |
| Rotation | Boards rotate in 90-degree steps before attachment | Not implemented; Loom boards are fixed class boards |
| Attachment | A gate opens board selection; five boards total including the starter | `MaxBoards = 5`; Loom ships three boards per class (four Druid) |
| Respec | Board-specific refund rules | Not implemented; rank receipts are permanent |

## Board layout in the graph

Each Paragon branch is one board:

```
                 (50, 20)  endless
                      |
                 (50, 44)  legendary
                      |
                 (62, 68)  right branch
                 /
        (50, 88)  entry gate
                 \
                 (30, 68)  left branch, terminal
```

The gate splits into two ranked branches. The right branch runs through the legendary node to the endless
node; the left branch is a terminal rare node. That is the branching path Diablo IV uses, without claiming
the full 19x19 grid. The endless node is the only node beyond the legendary node, which is what makes it the
board's post-cap sink.

## Endless nodes

Every Paragon board has exactly one endless node, and the four endless nodes cover every class because the
graph is shared. The old endless health and damage nodes were replaced so the post-cap sink scales the stats
each class actually wears:

| Board | Endless node | Effect per rank | Rank 1 cost |
|---|---|---|---:|
| Resolve (all classes) | Eternal Resolve | 0.25% Stamina from equipped gear | 300 |
| Might (all classes) | Eternal Edge | 0.20% class primary stat(s) from equipped gear | 300 |
| Renewal (all classes) | Eternal Grace | 0.20% spell healing | 300 |
| Balance (Druid) | Eternal Moon | 0.20% class primary stat(s) from equipped gear | 300 |

Rules:

- The legendary node must be at full rank before the endless node is available.
- Minimum level is 20, matching the Ascendance tier; the legendary node opens at 15.
- Stamina and primary bonuses are applied after the native stat rebuild and before armor/health derivatives.
  Only equipped items contribute. The bonus is `equippedStat * basisPoints / 10000`; it is not a flat base
  stat increase, so replacing gear recalculates the bonus on the next stat update.
- Primary stats come from `AscensionCompatData::CoASpecializations` for the selected class, which supports
  classes with more than one primary stat. Stamina is never repeated as a primary stat.
- Dual-class characters receive the bonuses from both owned rank sets. A Warrior/Druid can therefore scale
  Warrior Strength and Druid Intellect from the same equipped item when both boards have purchased the
  relevant endless node.
- Buying rank `N` costs `300 * N`, so the first rank costs 300, rank 100 costs 30,000, and the guard rank
  1000 costs 300,000. The formula uses the rank being bought, not the rank already held.
- There is no practical rank cap. `EndlessCeiling = 1000` is an overflow guard for the receipt rank, the
  cost arithmetic and the cached bonus array; reaching it returns `capped`.
- One wallet debit per rank remains the only transaction. The receipt purpose is
  `loomtree.<class>.<slot>.e<rank>` (for example `loomtree.aa.bc.e12`), so the existing
  `loom_progress_debit` unique key still prevents a rank from being granted twice.
- Each slot is reconstructed from its own receipts. A missing rank trims that slot to its contiguous
  prefix, a duplicated receipt zeroes that slot, and a purpose that names no node is counted and ignored.
  `RepairRanks` then drops only the ranks whose prerequisites, wing or class availability break, so one
  damaged row costs one track instead of every Paragon and Ascendance effect on the character.
- The effect is additive with the board's finite nodes and with Ascendance. `Scale` no longer clamps the
  aggregate at +100%; the endless costs are the limiter, not a hidden ceiling.

## Five-board cap

`MaxBoards = 5` is a graph invariant, not a UI suggestion:

- `BoardsUsed(ranks)` counts Paragon branches with at least one purchased rank. Ascendance wings are not
  boards. `BoardsUsed(primary, secondary)` counts both rank sets together, so dual-class boards share one
  character-wide cap.
- `ValidRanks` rejects a loaded or requested state with more than five used boards. `ValidCombinedRanks`
  applies the same check across the primary and secondary sets.
- `CanAddRank(..., otherClass, otherRanks)` validates the prospective combined state before `HandleBuy`
  debits, so a sixth-board request cannot spend Loom XP.
- Loom currently ships three boards per class and four for Druid, so every legal build is under the cap
  today. A four-board Druid plus the first board of a secondary class is legal; a second secondary board is
  not. The cap leaves room for one additional class board without changing the rule.

## Secondary boards

When `mod-loom-dualclass` reports a secondary class, the snapshot can be requested with
`2960` body `p` (primary) or `s` (secondary). Node ids are class-qualified with `NodeIdBase = 1000`
(`classId * 1000 + slot`), so slot 224 cannot collide with slot 1 of the next class. Snapshot version 4
carries the server's `maxSlot` as the eleventh header field, so the client bounds node ids to the shipped
graph instead of a hard-coded count. The server rechecks the requested
class against the player's primary and active secondary before resolving a node, and the prospective
purchase is validated against both rank sets. The five-board cap is character-wide.

Both rank sets use the same receipt table and purpose prefix (`loomtree.<class>.<slot>...`), so primary and
secondary upgrades remain idempotent per class. Secondary ranks load through the same slot-by-slot
`ReadRanks` reconstruction as primary ranks. A historical 4+2 state is treated as corrupt: the secondary
set is ignored (with a logged error) so the primary board remains usable rather than disabling every effect.

## Deliberately absent

Glyph sockets, glyph items, board rotation, gate-driven board attachment, board respec and refunds. Each
needs a data model Loom does not have (glyph inventory, per-character board placement, or a refund ledger),
and implementing them behind the current protocol would be a second, unreviewed feature. The board anatomy
above is the part that can be represented with the existing node, rank and receipt model.
