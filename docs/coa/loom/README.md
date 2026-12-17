# Synastria → Loom integration

Working notes for turning the Synastria client dump into Loom content. Three source reports hold the
evidence; this page is the decision layer and the only page needed to start the next session.

| Report | Covers |
|---|---|
| [`synastria-perks.md`](synastria-perks.md) | 459-perk census, rank curves, effect taxonomy, 14 shared-perk adaptations, 7 catalog edits |
| [`synastria-sets.md`](synastria-sets.md) | 44 sets, 2/4 versus 3/5, set schema, 720 tasks, Warrior/Mage/Druid sets |
| [`synastria-attunement.md`](synastria-attunement.md) | Attunement field map, stat ids, affix masks, 2% join plan, SQL, tomorrow's dump checklist |

Data: `C:/Synastria/SynastriaDump/perks.json` (2026-12-02, 459 perks), `attunements.json` pending. The only
attunement file on disk today is a 2-item fixture at `.cache/synastria-dump/attune/attunements.json`; its
schema is usable and its counts are not.

## Verdict

Synastria is a **class-content catalog with a stat minority**, not a generic perk pool. 165 of 459 perks are
shared; 294 are class-labelled; 139 name a specific ability; 52 modify pets; 88 are choice perks. Loom cannot
clone it. What it can mine:

| Reuse now | Why |
|---|---|
| Rank-shape data | 404 of 459 perks use 10 linear ranks; rank 1 is 33–50% of the maximum on the common x2–x3 curves. Loom's 20-rank flat curve makes rank 1 only 5% of the maximum. |
| Effect families | 14 families are generic enough to fit Loom's five categories and existing `UnitScript` hooks. |
| Set shape | 314 unique members across 44 sets, zero overlap, every class perk in a set. Loom's 3/5 + 5/5 model fits five-member class sets better than Synastria's 2/4 eight-member sets. |
| Task gating | 422 perks have exactly one unlock task. Copy the one-perk gate, not the four positional `req` fields. |
| Attunement schema | 64-bit affix masks, forge levels 0–3, nine stat categories, item-entry identity. The live dump is still needed for coverage. |

| Defer | Why |
|---|---|
| Per-rank amount table | Structural: `PerkDefinition` needs 4 amount slots, a renderer and a cached rank lookup. It is the right next change, but it touches every definition and the client. |
| Class perks | 32 classes x 15 = 480 entries; Synastria covers only 10 classes, and 22 CoA classes have no equivalent. The three exemplar sets are templates, not a catalog. |
| Set runtime | Needs a `PerkSetDefinition`, tier aggregation and four combat channels. Start with the health-only Warrior set. |
| Attunement effects | Blocked on tomorrow's dump and on an authoritative progress event. No live `ItemAttuneStats` yet. |

| Reject | Why |
|---|---|
| 139 ability-specific perks | They name WotLK spells; CoA classes do not share them, and legacy `611xxx` ids already collide with native CoA spells. |
| 88 choice perks / 205 options | Loom has no option mask, persistence or wire field; Paragon's buy frame has only id, expected rank and operation id. |
| 52 pet perks | Loom has no pet-stat model; generic pet scaling would double-dip native class scripts. |
| Values above the 20% ceiling | Synastria uses 50–1770% effects balanced by costs and downsides. Adapt the shape, not the magnitude. |
| Hard downside tradeoffs | Loom's shared perks are additive; `Stubborn`, `Master`, `Concentration` and `Intangible` break that invariant. |

## ID allocation

The two reports proposed overlapping ranges. Use this map so nothing collides:

| Range | Owner | Notes |
|---:|---|---|
| 1001–5016 | Existing Loom catalog | Do not renumber; live receipt purposes depend on it. |
| 5501–5514 | Synastria-derived shared perks | Originally proposed as 6001–6014; the perk report now uses this range too. |
| 6001–6480 | Class perks, 15 per class | `6000 + (classId - 1) * 15 + index`; class 1 starts at 6001, class 32 ends at 6480. |
| 7000–7323 | Class sets | `7000 + classId * 10 + setIndex`; set 7011 is Warrior Iron Vanguard. |
| 7500+ | Shared sets | Reserved; none proposed yet. |

Receipt purposes must be unique and stable. Shared perks use `perk.<slug>`; class perks use
`perk.class<id>.<slug>`; sets never get a receipt because a set tier is derived from member ranks.

## Applied in this pass

Two low-risk catalog fixes came out of the perk report and are in the working tree:

1. **27 literal `rank%` tokens removed.** `SendCatalog` sends descriptions verbatim and `LoomPerks.lua` does
   no substitution, so 17 entries showed `rank%` in the tooltip. They now read `1% per rank` (with natural
   variants where the sentence needed it), next to the existing `(20% at rank 20)` maxima. Affected ids: 1002, 1013, 2002, 2004, 2005, 2006, 2011, 2014, 5001, 5003,
   5005, 5006, 5007, 5008, 5009, 5013, 5014.
2. **`2016 Bound Heart` renamed `Refuge Ward`.** It collided with the live `2001 Bound Heart (Legacy)` but is a
   different 20-rank absorb that no effect code reads. Its capstone is still `Last Refuge`; the receipt
   purpose `perk.bound_heart_last_refuge` is unchanged.

Not changed, deliberately:

- **Carrion Dividend** is +10% per rank, +200% at rank 20, which violates Loom's 20% shared-perk ceiling.
  Retuning it changes the value of live ranks 3–20 and needs a refund/announcement decision. Record it as
  exception #2 beside Salvage Sense until then.
- **4001/4002** preview rows remain visible. Hiding them needs a `hidden` flag and a client filter; removing
  them removes advertised future content.
- **Salvage Sense** capstone remains the explicit >20% exception.

## Phase plan

### Phase 1 — data shape (no gameplay change)

1. Add `std::array<uint16, 4> amounts` to `PerkDefinition`, indexed by rank, and render descriptions from
   it. Backfill the three live perks first: 2001, 5002, 5016.
2. Add `hidden` and `retired` flags; filter them in `SendCatalog`. Synastria keeps 50 hidden and 10 retired
   entries without showing them as live choices.
3. Add a cached `rank(player, perk)` registry. `LoomPerks.cpp` currently re-reads the whole receipt map per
   purchase and `GetPurchasedPerkRank` queries per call; the combat hooks cannot afford that.
4. Adopt the Synastria rank-1 floor for **new** perks only: 10 ranks at `max * (0.333 + 0.667 * (rank-1)/9)`,
   or 20 ranks at `max * (0.15 + 0.85 * (rank-1)/19)`. Do not retrofit live receipts.

### Phase 2 — shared perk wave

The four cheapest adaptations reuse the Paragon damage pipeline or the existing max-health hook:

| ID | Name | Ranks | Max effect | Hook |
|---:|---|---:|---|---|
| 5501 | Aegis | 10 | 10% melee reduction while a shield is equipped | `ModifyMeleeDamage` + `Player::GetShield()` |
| 5502 | Thick Hide | 10 | 7.5% reduction to NPC damage | `OnDamage` with Paragon's `IsPvEMap` guard |
| 5503 | Vitality | 10 | 10% increased healing received | `ModifyHealReceived` |
| 5505 | Excess | 10 | 10% damage at full resource, linear to 0 | `OnDamage` + `GetPowerPct` |

The remaining ten (Precision, Scouting, Caution, Opulence, Attunement, Prosperity, Vampire, Bulwark,
Recovery, Martyrdom) are specified in `synastria-perks.md` §5.1. Precision needs the crit-damage engine
path; Prosperity needs a pre-charge hook that does not exist. Defer both.

All four must respect the 20% ceiling. Costs: 200 first rank / 200 step for 10 ranks, 11,000 total.

### Phase 3 — sets

Adopt **3/5 + 5/5 only**, never 2/4. Proposed schema and validation are in `synastria-sets.md` §4. The first
shippable set is Warrior Iron Vanguard (set 7011, perks 6001–6005):

| Tier | Bonus |
|---|---|
| 3/5 | +1.50% maximum health |
| 5/5 | +2.50% damage reduction from NPCs |

The 3/5 health half needs only `OnPlayerAfterUpdateMaxHealth`; the 5/5 mitigation half needs a `UnitScript`
equivalent to `LoomParagonCombat::AdjustDamage`. No migration, no new opcode, no second receipt.

### Phase 4 — attunement, after the live dump

Run the sequence in `synastria-attunement.md` §5.1, then:

```
python tools/synastria/attunement_report.py --self-test
python tools/synastria/attunement_report.py C:/Synastria/SynastriaDump/attunements.json
```

Acceptance: `available: true`, `statsAvailable: true`, `scanned: 100000`, `attunable > 0`, nine stat rows,
affix catalog at least as long as the highest mask bit. The dump is a cross-check for stock 3.3.5 items; CoAC
`item_template` remains the authority, and custom CoA items above id 100000 will never appear in it.

The storage and lookup plan is `loom_item_attunement` keyed by `(guid, item_entry)`, 2% of baseline stats
accumulated in basis points and rounded once, no wallet debit. `Loom Surveyor` (5003) stays unpurchasable
until an authoritative progress event exists.

## Tomorrow's checklist

1. Log in; open **View Attuned Items** once so the server sends `ItemAttuneStats`.
2. `/sydump attune`; wait for `saved.`; `/reload`.
3. `python client-addons/SynastriaDump/tools/synastria_dump.py --wow C:/Synastria`.
4. Run the analyzer and paste the report; compare item coverage, affix names and stat rows with this plan.
5. If `statsAvailable` is false, the server response did not arrive; redo step 1 and re-dump.

## Limits

Everything above is static analysis of a client dump and source. No C++ was compiled for the Synastria
proposals, no server ran, and no in-game behavior was observed. The two applied catalog edits live in a
compiled C++ include: they need a worldserver rebuild and restart, then a client relog, before a player sees
the new text. The Paragon endless work is separate: the graph suite, real-header MSVC syntax checks and a
SQLite-backed link/run of `LoomParagon.cpp` and `LoomSecondaryProgress.cpp` pass, including an end-to-end
endless purchase, gear scaling, secondary XP level-up/max, 2968/2969 and the Paragon gate refresh, but nothing
was linked into a worldserver or run in game. The second XP bar (`LoomXPBar.lua`) anchors above the
geometrically highest visible status bar among `DragonUI_RepBar`, `ReputationWatchBar`, `DragonUI_XPBar` and
`MainMenuExpBar`, and falls back to `MainMenuBar` when none is visible. It is covered by mocked-frame Lua
tests only; no client rendering was exercised. In-game steps: [xpbar-in-game-checklist.md](xpbar-in-game-checklist.md).
Runtime pieces in both trees: `modules/mod-loom-paragon/src/LoomSecondaryProgress.{h,cpp}`,
`modules/mod-loom/client/Interface/AddOns/LoomBridge/LoomXPBar.lua` and
`data/sql/updates/pending_db_characters/rev_20261203_01_loom_secondary_progress.sql`; a rebuild
picks up 2968 and the table.
