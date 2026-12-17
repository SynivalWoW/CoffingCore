# Loom Paragon and Ascendance (CoAC)

CoAC static companion to `mod-loom`. The server catalog covers all 32 playable
classes, including Hero. Each has three ranked Paragon boards (four for Druids:
Bear, Cat, Balance, Restoration) and three class-themed Ascendance wings.
The first successful wing-root purchase permanently chooses one wing for that
character and class. This first pass uses shared board topology and effects;
class-specific combat mechanics, respec/refunds, and denser boards are separate
work. Paragon opens at level 10 and Ascendance at 20; some descendants require
higher levels. A connected node requires its parent at full rank.

## Transaction and effects

One wallet debit receipt both pays for and grants a rank. Purchases honor the
currently selected Loom wallet, but the rank is bound to the actor, not the
wallet owner. Expected rank, prerequisites, class, level and wing are rechecked
on the server. Combat, dead, flight, teleport and battleground states cannot
buy. `rev_20261116_02_loom_paragon_receipts.sql` enforces one receipt per rank and
one Ascendance root per character/class with a generated unique key in the
existing receipt table. A duplicate receipt aborts the same SQL transaction as
the conditional debit; no separate grant or refund is needed. Runtime effects
read authenticated purchases and are cached per active character. World startup
checks for that unique key and disables board access if it is missing.

Implemented effects: maximum health, damage against non-player-controlled NPCs,
damage mitigation against non-player-controlled NPCs, and spell healing. The
last three do not apply in arenas/battlegrounds; healing does not scale potions.
Pet/guardian damage and CoAC spells which inherit a resolved amount do not
rescale. Health applies in PvP as a normal max-health stat; no PvP proc is added.

## LoomBridge protocol (v1)

* `2960`: empty request; response `1<TAB>class<TAB>walletMode<TAB>balance<TAB>activeWing`,
  followed by newline-delimited node rows `id,tree,branch,parentId,x,y,rank,maxRank,nextCost,availability,name,description,icon`
  (tab-separated, coordinates normalized 0–100). Trees: Paragon `1`, Ascendance
  `2`. Root labels are the board/wing names; an Ascendance root links to its
  prerequisite Paragon root. `error` means no authoritative catalog was read.
* `2961`: `buy<TAB>id<TAB>expectedCurrentRank<TAB>operationId` (32 lowercase hex).
* `2962`: result code. Valid catalog attempts also receive a `2960` snapshot.
  `ok`, `capped`, `branch`, `level`, `prerequisite`, `funds`, `stale`, `busy`,
  `request`, `conflict`, `error`.

## Validation

Reconfigure the existing static worldserver build to discover this module and
then apply the pending character migration through the normal updater. In a
test client buy a root, verify wallet amount and stat change, relog, and verify
the purchase is retained. Buy a wing root and confirm the other wing roots are
locked while the remaining Paragon boards are available. Check that a parent
below max rank, a stale purchase, and insufficient funds do not debit the
wallet. GoogleTest cases cover catalog, request and scaling logic under
`BUILD_TESTING`; these and the worldserver runtime require the user's build.
