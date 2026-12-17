# Loom dual-class selection

`mod-loom-dualclass` must link statically alongside `mod-loom`. Reconfigure CMake to discover the new module;
the normal character database updater loads `rev_20261116_03_loom_dual_class.sql`.

The session selection uses the actual CoAC class and one distinct secondary class ID from `ChrClasses.dbc`.
IDs 1–32 are considered, including Hero (10), subject to the realm's disabled class mask and the session's
expansion entitlement. This overlay leaves the native class, power type and primary talent allocation unchanged.
Eligible characters receive the three Duality passives while a secondary is active. Their weapon-dependent
effects follow the native spell requirements. The server disables the projection if the expected spell data
or Path script binding is missing. A mana variant of Battle Shout remains specific to eligible Warrior pairs.

| Loom message | Request | Response |
| --- | --- | --- |
| 2963 | Empty body | `1<TAB>primary<TAB>secondary<TAB>revision`; `error` if state unavailable. The retired class picker sends no name rows. |
| 2964 | `revision<TAB>secondary` (0 clears) | 2965 result and the current snapshot; a malformed message receives only a result. |
| 2965 | — | `ok`, `malformed`, `unavailable`, `stale`, `blocked`, `class`, `unchanged`, or `throttled`. |
| 2972 | Empty body | Version, secondary, pair revision, spec revision, selected spec ID and TP/AE/TE budgets, followed by spec ID/name rows. |
| 2973 | Pair revision, spec revision, secondary class, requested spec ID (tab-separated) | Result, then refreshed snapshot for a valid selection attempt. |
| 2974 | Pair revision, secondary, source class, talent/spell kind, page, nonce, optional spec filter | Catalog header (13 fields, including the Loom Threads balance), then up to 10 label rows. |
| 2975 | Pair revision, spec revision, secondary, source, entry, rank, 32-hex operation id | The request echoed with a result: `ok`, `owned`, `stale`, `locked`, `level`, `requirements`, `points`, `funds`, `blocked`, `throttled`, `unavailable` or `rank`. |
| 2977 | Pair revision, secondary, source class, spec (0 = shared lane), nonce | Board header (9 fields: version, revision, secondary, source, spec, spec revision, balance, row count, nonce), then 15-field rows: entry, lane, branch, parent 1–3, x, y, rank, max rank, Loom Threads cost, state, name, description, icon. |
| 2978 | Pair revision, nonce, catalog hash | Header (8 fields: version, catalog hash, revision, Hero level, lifetime XP, Hero Threads, node count, nonce), then 4-field rows: node ID, rank, state, cost. Errors are `busy<TAB>nonce`, `stale<TAB>nonce` or `unavailable<TAB>nonce`. |

The Hero constellation requires capability `hero_constellation`. Its 330-node layout, names, descriptions and
icons are generated into `LoomConstellationData.h` and `LoomConstellationData.lua`; 2978 streams only mutable
state. A mismatched catalog hash or pair revision is refused as `stale`. Nodes cost 100–600 Hero Threads;
TP/AE/TE are not spent. Hero level and Hero Threads are per character. Every XP award accrues into
`loom_hero_progress`, and a constellation purchase debits only that ledger even when the Loom wallet is in
account mode. `rev_20261210_01_loom_hero_progress.sql` creates the ledger and backfills character-wallet XP;
account-mode XP earned before this migration has no per-character attribution. `.loomaddxp` credits the
selected wallet and the character's Hero ledger. The 2975 purchase wire is unchanged and maps a manifest
node to its source class, entry and rank.

Hero (class 10) is the fixed secondary for new and migrated characters. The old class picker is gone; a
server-side 2964 request for any other secondary returns `class`. `rev_20261208_01_loom_hero_constellation.sql`
moves normal pairs and their receipts to Hero, clears build IDs for the shared constellation and leaves
Hero-primary rows untouched. Hero-primary characters see no Dual Class or Constellation page and cannot
purchase through 2975. Legacy receipts outside the manifest remain active grants. If an old secondary row
and an existing Hero row share a rank key (source, entry and rank), the existing Hero row wins even when the
spells differ; the old row is deleted. Character deletion removes the character's `loom_hero_progress` row.

The Secondary Advancement page defaults to the 2977 board when the server advertises `secondary_board`;
the 2974 catalog remains the list toggle. A board snapshot carries the shared lane and one source
specialization, capped at 100 rows; selecting another lane sends a new request. Node state is one of
`owned`, `spec`, `review`, `level`, `requirements`, `points`, `funds`, `blocked`, `ready` or `locked`.
Cost is always `50 + 100 * (AE + TE)` Loom Threads; TP/AE/TE remain rank gates, not spend.

Selections are changed only by a living player out of combat, while not teleporting, dueling, on a taxi,
in a vehicle, or in an instance or battleground. The database performs a revision-guarded write and the
server reads back persisted state before acknowledging it. A native class change or disabled secondary
class suppresses the saved pairing without deleting earned progression. `Loom::DualClass::GetSecondaryClass`
returns only a usable secondary class and does not access SQL on combat/event hot paths.

Character deletion removes the selection inside the native deletion transaction. The characters migration
`rev_20261124_01_loom_secondary_talents.sql` stores one spec per character and secondary class. At level 10+
the Hub offers the class's supported specs (not Hero). Switching away retains the choice. The displayed
budget is read-only: there is no automatic specialization spellbook or +5% combination buff in this slice.
No primary points should move when choosing or restoring a secondary specialization. Purchases debit Loom
Threads through `loom_secondary_purchase`; a repeated operation id is bound to its original entry and rank.

## Rune-cost ranks

The reviewed Death Knight ranks whose spells carry a `RuneCostID` are released only when
`Loom.Secondary.RuneCostRanks = 1` in the copied module config (`configs/modules/mod-loom-dualclass.conf`;
source template in `modules/mod-loom-dualclass/conf/`). Their rune cost is paid
with the caster's primary resource at 8% base mana, 166 tenths (16.6) rage, 15 energy, 12 focus or
15 runic power per rune.
The mana reference is the **secondary class's** base mana when the primary is not mana, so a class without a
mana pool can still pay a converted mana cost; a mana primary resolves a percentage against its own pool.
Health costs stay health and are never converted. A pair with no valid per-rune rate is locked rather than
cast for free, a positive native cost always costs at least one point, and a malformed rune cost blocks the
cast. A Death Knight main (rune primary) sees unowned board nodes as `locked` because the rune bridge cannot
express that primary.
Disabling the option also suspends ranks already purchased; the receipts are kept.

Blood Tap is held back for two reasons: its advancement entry requires level 64 at the 60 cap, and spell
1145529 declares a 6% mana cost while native Blood Tap 45529 declares 6% health. It cannot be bought or
projected at 60; the power type still needs a health-cost policy if the cap rises.

To exercise the conversion without releasing the ranks, set `Loom.Secondary.PreviewRuneSpell` to a
`POWER_RUNE` spell (for example 1149998, Death Strike rank 1) before starting the worldserver, then log in
on a game master account with a Death Knight secondary. The character must not already know the spell; a
learned copy stays native. The preview is projected through the normal secondary path, so it casts with the
converted cost while `Loom.Secondary.RuneCostRanks` stays 0. Set the option back to 0 and relog to remove it.
