# Synastria Perk Dump → Loom Perk System

Design report for CoffingQuest's Loom shared-perk catalog, derived from the live Synastria
`perks.json` dump. Every Synastria count below was computed from the dump, not estimated. The dump is
`C:/Synastria/SynastriaDump/perks.json` (1,845,129 bytes, 2026-12-02 16:01), decoded from
`SynastriaDumpDB` by `client-addons/SynastriaDump/tools/synastria_dump.py`.

**Sources read**

| Source | What it establishes |
|---|---|
| `C:/Synastria/SynastriaDump/perks.json` | 459 perks, 44 sets, 720 tasks, per-rank amount arrays, flags, options, class requirements |
| `client-addons/SynastriaDump/Perks.lua` | Field semantics: `levels[]`, `amounts[1..5]`, `req`, flags, option count, rendered description |
| `client-addons/SynastriaDump/README.md` | Field reference and extraction limits |
| `modules/mod-loom/src/LoomPerkCatalog.h` | Loom `PerkDefinition` (63 slots, no per-rank table, one capstone) |
| `modules/mod-loom/src/LoomSharedPerkDefinitions.inc` | 60 shared definitions, 15 per category, 20 ranks, flat 100/100 cost |
| `modules/mod-loom/src/LoomPerks.cpp` | `SendCatalog`, `ReadRanks`, `GetPurchasedPerkRank` (DB read per call), effect refresh |
| `modules/mod-loom/client/Interface/AddOns/LoomBridge/LoomPerks.lua` | Rendering: descriptions are shown verbatim; no `rank%` substitution |
| `modules/mod-loom/src/LoomCarrionRules.h` | Carrion uses rank as 10% steps |
| `src/server/game/Scripting/ScriptDefines/UnitScript.h/.cpp` | Hooks Loom can use without engine changes |

**Executive read**

- The dump is **not** a generic stat-perk catalog. 139 of 459 (30.3%) modify one named ability; another
  52 (11.3%) modify pets; 88 (19.2%) are choice perks. Only 53 descriptions are a single unconditional
  filter, and only about a dozen of those are generic self-stats.
- Synastria's dominant rank model is 10 ranks, linear, with the **first rank at 33–50% of the maximum** on the common ×2–×3 curves.
  Loom's model is 20 ranks, flat +1 point, so rank 1 is only 5% of the maximum. The shape is compatible;
  the entry value is not.
- Loom's engine already exposes the hooks needed for 12 of the 14 adaptations proposed here
  (`OnDamage`, `ModifyHealReceived`, `OnHeal`, `OnUnitUpdateRunSpeed`, `OnAuraApply`, `CanUnitAttack`,
  `ModifyMeleeDamage`, `ModifySpellDamageTaken`). The missing layer is a **cached perk-rank/effect
  registry** and a **per-rank amount table**, not new engine code.
- Loom's catalog is 95% preview: 60 of 63 definitions are `purchasable = false`. Synastria's is the
  opposite: 452 of 459 are offered, with 36 locked and 10 retired used as catalog hygiene.
- The highest-value immediate fixes are data-shape, not content: per-rank amounts, a rank-1 value,
  a cached rank lookup, catalog visibility flags, and removing the literal `rank%` from tooltips.

---

## 1. Catalog census

### 1.1 Category and ownership

| Category | Perks | Share |
|---|---:|---:|
| Offensive (shared) | 40 | 8.7% |
| Defensive (shared) | 29 | 6.3% |
| Support (shared) | 15 | 3.3% |
| Utility (shared) | 26 | 5.7% |
| Misc (shared/UI) | 55 | 12.0% |
| Warrior | 29 | 6.3% |
| Paladin | 29 | 6.3% |
| Hunter | 30 | 6.5% |
| Rogue | 29 | 6.3% |
| Priest | 29 | 6.3% |
| Death Knight | 29 | 6.3% |
| Shaman | 32 | 7.0% |
| Mage | 30 | 6.5% |
| Warlock | 26 | 5.7% |
| Druid | 31 | 6.8% |
| **Total** | **459** | **100%** |

- Shared = 165 (35.9%); class-labelled = 294 (64.1%). Synastria is a class-content catalog with a
  shared-stat minority. Loom's current file is the reverse: 60 shared definitions and **zero**
  class-specific perks in code (only two non-purchasable `ClassFocused` placeholders, `4001`/`4002`).
- Synastria covers the ten WotLK classes (IDs 1–9, 11). Loom supports 32 CoA classes. **22 of Loom's
  32 classes (68.8%) have no Synastria equivalent**, including Hero, Barbarian, Witch Doctor, Felsworn,
  Witch Hunter, Stormbringer, Knight of Xoroth, Guardian, Templar, Bloodmage, Ranger, Chronomancer,
  Necromancer, Pyromancer, Cultist, Starcaller, Sun Cleric, Tinker, Venomancer, Reaper, Primalist and
  Runemaster.

### 1.2 Class requirements

| Measure | Count |
|---|---:|
| Unrestricted (`reqClasses = []`) | 418 |
| Restricted to at least one class | 41 |
| `reqMode = any` | 459 |
| `reqMode = all` | 0 |

Restricted perks per class (a perk can list several classes):

| Class | Restricted perks | Total available (418 + restricted) |
|---|---:|---:|
| Warrior (1) | 5 | 423 |
| Paladin (2) | 5 | 423 |
| Hunter (3) | 6 | 424 |
| Rogue (4) | 6 | 424 |
| Priest (5) | 7 | 425 |
| Death Knight (6) | 2 | 420 |
| Shaman (7) | 5 | 423 |
| Mage (8) | 7 | 425 |
| Warlock (9) | 8 | 426 |
| Druid (11) | 8 | 426 |

The 41 restricted perks carry 59 class links. Most class identity is expressed by the `cat`/`catLabel`
(class category), not by `reqClasses`; 294 class-labelled perks are still globally visible in the catalog
unless the client filters by class.

### 1.3 Rank distribution

| Max rank | Perks | Share | Examples |
|---:|---:|---:|---|
| 10 | 404 | 88.0% | Excess (1), Aegis (2), Double Strike (3) |
| 1 | 49 | 10.7% | Scan for Rare Enemy (758), Tracking (759), Prestige: Loot Chance (1557) |
| 2 | 5 | 1.1% | Minimum Offensive Perk Level (796), Minimum Defensive Perk Level (797) |
| 6 | 1 | 0.2% | Attune Bar (1703) |
| **Total** | **459** | **100%** | |

Ten ranks is the overwhelming default, with per-perk exceptions. Loom uses 20 ranks for all 60 shared
definitions; the 20-rank track is twice as long, and each Loom rank carries 5% of the maximum. On
Synastria's common ×3 curve each rank carries 7.4% of the maximum; on its ×2 curve, 5.6%.

### 1.4 Flags

Flags overlap; a perk can be locked, hidden and retired at once.

| Flag | Count | Share |
|---|---:|---:|
| `offered = true` | 452 | 98.5% |
| `offered = false` | 7 | 1.5% |
| `hidden` (for this character) | 50 | 10.9% |
| `locked` | 36 | 7.8% |
| `retired` | 10 | 2.2% |
| `ability` | 8 | 1.7% |
| `forcedUnlock` | 1 | 0.2% |
| `setUncounted` | 1 | 0.2% |

`hidden` is computed per character from the class mask, retirement and current offer state, so it is
not a global disable list. The important design point is that Synastria has **explicit catalog
hygiene**: retired and non-offered perks can be kept in the data without being shown as live choices.
Loom has no equivalent flag; all 63 definitions are sent to every client.

### 1.5 Options and choice perks

| Options on the perk | Perks |
|---:|---:|
| 0 | 371 |
| 1 | 52 |
| 2 | 14 |
| 3 | 8 |
| 4 | 3 |
| 5 | 6 |
| 6 | 1 |
| 8 | 1 |
| 10 | 1 |
| 16 | 1 |
| 19 | 1 |
| **Total** | **459** |

88 perks (19.2%) declare at least one option; the catalog declares **205 option slots** in total, with a
maximum of 19 (`1172 Automatic Buffs`). Option-heavy categories are Hunter (13), Mage (12), Druid (8),
Rogue (7), Warlock (6), Paladin (6), Priest (5), Shaman (5) and Misc (19). Loom has no option mask,
persistence field, wire field or UI for a choice; Paragon's buy request carries only id, expected rank
and operation id.

### 1.6 Set membership (context)

Sets are a sibling deliverable, but the membership number matters for catalog shape:

- 44 sets; 314 unique member perks (68.4% of 459); 314 memberships, so no perk belongs to two sets.
- Set sizes: 8 (30 sets), 5 (7), 3 (3), 6 (2), 7 (1), 11 (1).
- 131 set bonuses total; thresholds are 1 (18 bonuses), 2 (48), 3 (11), 4 (46), 5 (8).
- 43 of 44 sets have at least two bonuses; 20 have three, 9 have four, 1 has eight.
- 13 sets have more than one bonus at the same threshold (for example two 2-piece bonuses).

Loom's class design uses 15 perks per class with 3/5 and 5/5 bonuses. Synastria's actual sets are
**5–8 perks with 2–4 thresholds**, often including a 1-piece identity bonus. That is a better fit for
Loom's 15-perk class sets than a fixed 3/5 ladder, because it lets the first class perk change the
character rather than waiting for three.

---

## 2. Rank curve forensics

### 2.1 Shape

For every 10-rank perk with a non-zero first amount slot, the values fit a straight line between the
rank-1 value `B` and the rank-10 value `M`:

```
amount(rank) = B + (M - B) * (rank - 1) / 9
```

Across **859 non-zero amount slots** in 404 ten-rank perks, **854 (99.4%)** fit that line within 0.6
(the dump rounds to 3–6 decimals). The five exceptions are not a different curve; they are discrete
thresholds or a deliberate decreasing penalty:

| Perk | Amounts, rank 1 → 10 | Why it fails the line |
|---|---|---|
| 846 Unholy Infestation | 9, 12, 15, 15, 18, 21, 24, 24, 27, 30 | every third rank repeats |
| 1116 Spreading Flames | 20, 30, 40, 45, 55, 65, 75, 80, 90, 100 | irregular 10/10/5 steps |
| 1138 Bane | 10, 12, 14, 16, 18, 22, 24, 26, 28, 30 | one 4-point jump at rank 6 |
| 1264 Gift of Nature | 3, 3, 6, 6, 9, 9, 12, 12, 15, 15 | every second rank repeats |
| 1567 Master of Overload | 30, 28, 26, 24, 22, 18, 16, 14, 12, 10 | decreasing cooldown penalty |

So the **shape is universal and linear**; only the endpoints vary per perk. The endpoints are chosen
so the rank-10 value is a round number (10, 15, 20, 30, 33, 50, 60, 100, 150), which is why the ratio
`M/B` clusters instead of being one constant.

### 2.2 Curve families

For the 388 ten-rank perks with a non-zero first slot, the rank-10 / rank-1 ratio clusters as follows:

| Endpoint ratio | Perks | Share of 388 | Rank-1 share of max | Example |
|---:|---:|---:|---:|---|
| ×3 | 153 | 39.4% | 33.3% | Excess (1): 10 → 30 |
| ×2 | 68 | 17.5% | 50.0% | Aegis (2): 10 → 20 |
| ×2.5 | 38 | 9.8% | 40.0% | Opulence (119): 4 → 10 |
| ×1 (flat) | 22 | 5.7% | 100% | a constant effect |
| ×5 | 17 | 4.4% | 20.0% | Spreading Flames (1116): 20 → 100 |
| ×0.5 (decreasing) | 15 | 3.9% | 200%+ | decreasing penalties |
| ×10 | 13 | 3.4% | 10.0% | large rank-10 jumps |
| ×4 | 10 | 2.6% | 25.0% | Careful Aim (1370): 500 → 2000 |
| Other | 52 | 13.4% | 10–50% | ×3.33, ×2.86, ×1.67, ×0.33 |
| **Total** | **388** | **100%** | | |

The **single most common curve is ×3**: rank 1 is one third of the maximum, and each of the nine
later ranks adds 7.4% of the maximum. The second most common is ×2: rank 1 is half the maximum.
A Loom perk with a 20% ceiling and a ×3 curve would start at 6.67% and add 1.48 percentage points
per rank. Loom's current +1 point per rank starts at 1% and adds 1 point.

### 2.3 Loom comparison

| Rank | Loom 20-rank flat | Synastria ×3, 10-rank | Synastria ×2, 10-rank |
|---:|---:|---:|---:|
| 1 | 5% of max | 33.3% | 50.0% |
| 5 | 25% | 63.0% | 72.2% |
| 10 | 50% | 100% | 100% |
| 20 | 100% | — | — |

Loom's rank 1 is a **5% effect**; Synastria's is a **33–50% effect**. That is the whole difference in
feel. Synastria's first purchase is a build decision; Loom's first purchase is nearly invisible and
the twentieth is the payoff. The total value at max is the same order of magnitude, but the entry
point is six to ten times stronger in Synastria.

Loom's cost curve is `100 + 100 × currentRank`: rank 1 costs 100, rank 10 costs 1,000, rank 20 costs
2,000; the full 20-rank track costs **21,000 Loom XP** (1,050 per percentage point). Synastria's dump
carries **no price, currency, or purchase-cost field** — `unlock` is an ID (0 for 37 perks, 101+ for
the rest) and `info` is a bitfield, not a price. Synastria therefore cannot inform Loom's cost curve.
Any cost proposal below is a Loom-native assumption, not a data finding.

### 2.4 Exceptions worth understanding

- **Bulwark (132)** is a decreasing threshold, 90% → 70% of maximum health, not a magnitude. A
  rank-10 Bulwark is stricter than rank 1; the tooltip's `$0d` value is the threshold, not the
  reduction. Do not model it as a normal linear magnitude.
- **Master of Overload (1567)** decreases its cooldown penalty from 30s to 10s, so rank 10 is better
  but the number goes down.
- **Careful Aim (1370)** is ×4, 500% → 2000%, because the rank also lengthens the cast to 10 seconds.
  The magnitude is paired with a cost; a Loom port that keeps the 2000% without the cast time would
  be a different perk.
- **Vampire (62)** stores `0.15 → 0.30` in `amounts[0]` while the rendered description says `1.00%`.
  The slot-to-description mapping is not one-to-one; do not infer effect values from the description
  alone. Loom's per-rank table should be authored explicitly, not scraped from prose.

---

## 3. Effect taxonomy

### 3.1 Primary families

Classification method: each perk gets exactly one primary family by an ordered keyword classifier
(meta → economy → pet → ability-specific → DoT → proc → sustain → control → mobility → tempo →
resource → conditional → flat). Numbers are primary-family counts; a perk can contain mechanics from
several families, so the mechanic-prevalence table in §3.2 is separate.

| Family | Perks | Share | Examples | Loom fit |
|---|---:|---:|---|---|
| Ability-specific modification | 139 | 30.3% | Improved Shockwave (70), Improved Hysteria (122), Augmented Deep Freeze (1419) | **No.** Needs per-ability hooks and CoA spell IDs |
| Pet / guardian | 52 | 11.3% | Master (7), Raise Ally (836), Cheer: Swiftness (1341) | **No.** No pet ownership/stat layer in Loom |
| Sustain (heal, absorb, regen) | 45 | 9.8% | Warding (4), Prevention (11), Vitality (17) | **Partial.** Heal hooks exist; absorb path does not |
| Meta / UI / automation | 43 | 9.4% | Minimum Offensive Perk Level (796), Balance: Warrior (875), Automatic Complete Quest (1692) | **No.** Client/DB, not gameplay |
| Conditional self-stat | 36 | 7.8% | Opportunity (19), Preparation (28), Attention (117) | **Partial.** Hooks exist; needs state |
| Flat self-stat | 33 | 7.2% | Thick Hide (13), Arcane Dynamo (18), Precision (59) | **Yes.** With a cached rank lookup |
| Tempo (cooldown/cost/duration/charge) | 29 | 6.3% | Attunement (10), Blessings (95), Augmented Icy Veins (267) | **Partial.** Aura hooks exist; cooldown/cost do not |
| Proc / on-hit | 24 | 5.2% | Double Strike (3), Shocks (92), Frostfire (105) | **Partial.** `OnDamage` + ICD; no proc retrigger |
| Mobility | 15 | 3.3% | Scouting (48), Teleportation (476), Free Running (1386) | **Partial.** Speed hook exists; teleport does not |
| Resource | 12 | 2.6% | Excess (1), Zeal (66), Opulence (119) | **Partial.** Power read exists; regen tick is new |
| Control / threat | 9 | 2.0% | Caution (26), Mockery (985), Menacing Presence (1357) | **Partial.** `CanUnitAttack` / threat hook |
| Damage over time | 8 | 1.7% | Serrations (33), Affliction (123), Unholy Infestation (846) | **Partial.** Periodic hook exists for taken damage |
| Economy (loot/currency) | 5 | 1.1% | Automatic Fishing (855), Prestige: Loot BoP (1492), Currency Drop Bonus (1715) | **Partial.** Loot hook exists; currency does not |
| Other | 9 | 2.0% | Tracking (759), Astral Projection (950), Killer Instinct (966) | **Mostly no** |
| **Total** | **459** | **100%** | | |

### 3.2 Mechanic prevalence

Keyword prevalence across all 459 descriptions (overlapping, so the column does not sum):

| Mechanic | Perks | Share |
|---|---:|---:|
| Damage (any) | 277 | 60.3% |
| Healing / overhealing | 82 | 17.9% |
| Proc / trigger language | 67 | 14.6% |
| Named ability (`Improved`/`Augmented`) | 66 | 14.4% |
| Cooldown | 58 | 12.6% |
| Movement | 50 | 10.9% |
| Pet / minion / totem | 46 | 10.0% |
| Duration | 44 | 9.6% |
| Resource (mana/rage/energy/RP/combo) | 44 | 9.6% |
| DoT / bleed / disease | 34 | 7.4% |
| Absorb / shield | 25 | 5.4% |
| Crowd control | 10 | 2.2% |
| Attunement | 8 | 1.7% |
| Loot / currency | 8 | 1.7% |
| Threat / aggro | 7 | 1.5% |

### 3.3 How much is actually a simple passive?

Only **53 descriptions (11.5%)** pass a strict single-clause filter of the form “Increases/Reduces X by
Y%” with no condition, proc, per-stack, per-resource, per-enemy, combat-state or named-ability clause.
The other **406 (88.5%)** contain a condition or procedure the filter catches. Manual review still finds a few conditions inside the 53, so treat 53 as an upper bound. Of the 53, roughly a
dozen are generic self-stats (Thick Hide, Vitality, Precision, Attunement, Blessings, Caution, Opulence);
the rest still name a school, pet, weapon or ability.

This is the central import warning: Synastria's volume is not 459 interchangeable stat nodes. It is a
class-mechanic catalog with a small generic-stat core. Loom's existing 60-definition catalog is also
mechanic-heavy, so the two systems are structurally similar — but neither can be copied by
find-and-replace.

---

## 4. Loom mapping

### 4.1 What Loom already has

| Capability | Where | Status |
|---|---|---|
| Perk catalog + purchase + receipt | `LoomPerkCatalog.h`, `LoomPerks.cpp` | Implemented, 3 of 63 purchasable |
| Rank read from receipts | `LoomPerks.cpp::ReadRanks` | DB query per call; no cache |
| Max-health effect | `LoomPerkPlayer::OnPlayerAfterUpdateMaxHealth` | Implemented for the 5-rank `2001`; `2016` is unwired design data |
| XP effect | `OnPlayerBeforeAwardObjectiveXP`, `OnPlayerCappedObjectiveXP` | Implemented (Field Scholar 5002) |
| Loot-quantity effect | `LoomCarrionLoot::OnAfterLootTemplateProcess` | Implemented (Carrion 5016) |
| Combat damage/mitigation/healing channels | `mod-loom-paragon/src/LoomParagon.cpp` | Implemented for Paragon, not for perks |
| Rank lookup API | `Loom::GetPurchasedPerkRank` | Implemented, DB-backed, unsuitable for combat hooks |

### 4.2 Hooks that already exist and are unused by Loom

`src/server/game/Scripting/ScriptDefines/UnitScript.h` exposes the following; Loom's perk module uses
none of them today:

| Hook | Use for Synastria families |
|---|---|
| `OnDamage(attacker, victim, damage)` | flat/conditional damage, Vampire, Bulwark, Recovery, procs |
| `ModifyHealReceived(target, healer, heal, spell)` | Vitality-style healing received |
| `OnHeal(healer, receiver, gain)` | Martyrdom-style healing done |
| `ModifyMeleeDamage` / `ModifySpellDamageTaken` | Aegis, Thick Hide, school-specific reduction |
| `ModifyPeriodicDamageAurasTick` / `OnPeriodicDamageResult` | DoT/bleed modifications |
| `OnUnitUpdateRunSpeed` | Scouting, movement bonuses |
| `CanUnitAttack(attacker, target, spell)` | Caution, aggro-radius reduction |
| `OnAuraApply` / `OnAuraRemove` | Attunement duration, charge handling |
| `ModifySpellEffectBaseValue` | ability-value modifications without per-spell code |
| `OnBeforeHealAbsorb` | healing-done modifications (already used by Paragon) |

The practical conclusion: **Loom does not need a new engine hook for most generic Synastria effects.**
It needs a perk-effect layer that can answer `rank(player, perkId)` cheaply inside those hooks.

### 4.3 The two real blockers

**Blocker 1: rank lookup is a DB query.** `Loom::GetPurchasedPerkRank` calls `ReadPerkRank`, which calls
`ReadRanks`, which runs `CHAR_SEL_LOOM_PERK_RANKS` and loops the catalog for every result row. That is acceptable for a
catalog request and unacceptable for `OnDamage`, which fires many times per second. Paragon already
solves this with a per-player `active` map guarded by `progressMutex` (`LoomParagon.cpp`); the perk
module needs the same cache, populated on login and after each purchase, erased on logout.

**Blocker 2: there is no per-rank amount table.** `PerkDefinition` stores `maxRank`, `firstRankCost`,
`rankCostStep`, a prose description and one capstone. It stores no `amounts[rank]`. Synastria's
`levels[rank].amounts[1..5]` is exactly that table. Without it, every new perk either hard-codes its
formula in C++ or leaves the client to guess from prose. The client currently guesses: 17 entries
contain the literal token `rank%` (27 occurrences) and `LoomPerks.lua` performs no substitution, so
tooltips can display “echoes rank% of its final direct damage”.

A minimal schema extension is enough:

```cpp
struct PerkRankValue { uint16 amounts[4]; };   // 4 slots covers every proposed perk
std::array<PerkRankValue, 20> ranks;            // 10 used for new perks
```

and one accessor:

```cpp
uint16 PerkAmount(PerkDefinition const& perk, uint8 rank, uint8 slot);
```

This is ~63 × 20 × 8 bytes = 10 KB of static data, and it makes both the tooltip and the server effect
read the same number.

---

## 5. Proposals

### 5.1 Fourteen Synastria perks worth adapting

These are **Loom-scaled**, not Synastria's raw values. Every offensive or healing coefficient respects
Loom's 20% shared-perk ceiling; Bulwark's 50% cap is a defensive damage cap, not a stat coefficient. Costs are Loom-native assumptions: 10 ranks at 200 first / 200 step = 11,000 total; the
one-rank Bulwark is 2,000. None has a capstone (Synastria has no per-perk capstone; its thresholds are
set-level). Each needs a unique `perk.<name>` receipt purpose;
none of the proposed names collides with the existing 63 (`perk.aegis`, `perk.thick_hide`, and so on are
unused).

The table uses the unified shared-perk range, `5501–5514`.

| Loom ID | Source | Category | Ranks | Effect at max | Primary hook |
|---:|---|---|---:|---|---|
| 5501 | Aegis (2) | Defensive | 10 | 10% melee reduction while a shield is equipped | `ModifyMeleeDamage` + `Player::GetShield()` |
| 5502 | Thick Hide (13) | Defensive | 10 | 7.5% reduction to NPC damage | `OnDamage` (one path; split melee/spell only if needed) |
| 5503 | Vitality (17) | Defensive | 10 | 10% increased healing received | `ModifyHealReceived` |
| 5504 | Precision (59) | Offensive | 10 | 15% increased critical damage | melee crit path + `Unit::SpellCriticalDamageBonus` |
| 5505 | Excess (1) | Offensive | 10 | 10% damage at full resource, linear to 0 | `OnDamage` (one path) + `GetPowerPct` |
| 5506 | Scouting (48) | Utility | 10 | 10% out-of-combat movement | `OnUnitUpdateRunSpeed` |
| 5507 | Caution (26) | Utility | 10 | 10% reduced aggro radius | `CanUnitAttack` |
| 5508 | Opulence (119) | Utility | 10 | 4% base mana / 2 energy / 1 rage / 2 RP per 3s | `PlayerScript::OnPlayerUpdate` |
| 5509 | Attunement (10) | Utility | 10 | 10% longer self-buffs | `OnAuraApply` + `Aura::SetDuration` |
| 5510 | Prosperity (110) | Support | 10 | 10% chance not to consume a charge | charge guard at `Aura::DropCharge` |
| 5511 | Vampire (62) | Defensive | 10 | 2.5% max health on direct damage, 3s ICD | `OnDamage` + `HealBySpell` |
| 5512 | Bulwark (132) | Defensive | 1 | one hit cannot exceed 90% max health; reduction cap 50% | `OnDamage` victim cap |
| 5513 | Recovery (9) | Defensive | 10 | 20% of damage taken healed over 20s | `OnDamage` + timed heal |
| 5514 | Martyrdom (80) | Support | 10 | +10% healing done, -20% damage, 5% self-shadow | `OnHeal` + `OnDamage` |

Proposed descriptions, in Loom's voice:

- **5501 Aegis** — “While you have a shield equipped, melee attacks against you deal 1% less damage per
  rank (10% at rank 10).”
- **5502 Thick Hide** — “Damage you take from NPCs is reduced by 0.75% per rank (7.5% at rank 10).”
- **5503 Vitality** — “Healing you receive is increased by 1% per rank (10% at rank 10).”
- **5504 Precision** — “Critical strikes deal 1.5% more damage per rank (15% at rank 10).”
- **5505 Excess** — “At full resource your damage is increased by 1% per rank (10% at rank 10), scaling
  down to 0% at empty.”
- **5506 Scouting** — “After 3 seconds out of combat, your movement speed is increased by 1% per rank
  (10% at rank 10).”
- **5507 Caution** — “Enemies detect you from 1% closer per rank (10% at rank 10).”
- **5508 Opulence** — “Every 3 seconds in combat, regenerate 0.4% base mana, 0.2 energy, 0.1 rage, or
  0.2 runic power per rank (4% / 2 / 1 / 2 at rank 10).”
- **5509 Attunement** — “Beneficial non-periodic auras you create on yourself last 1% longer per rank
  (10% at rank 10).”
- **5510 Prosperity** — “Beneficial auras you create have a 1% chance per rank (10% at rank 10) not to
  consume a charge.”
- **5511 Vampire** — “Direct damage you deal heals you for 0.25% of maximum health per rank (2.5% at
  rank 10), at most once every 3 seconds.”
- **5512 Bulwark** — “A single hit cannot exceed 90% of your maximum health; the reduction is capped at
  50%.”
- **5513 Recovery** — “Damage you take is healed back over 20 seconds at 2% per rank (20% at rank 10).”
- **5514 Martyrdom** — “Healing done to others is increased by 1% per rank (10% at rank 10); your damage
  is reduced by 2% per rank (-20%) and you take shadow damage equal to 0.5% of healing done per rank
  (5%).”

Implementation notes, in priority order:

1. **5501, 5502, 5505** are the cheapest wins. They reuse the Paragon damage pipeline and only add a
   cached rank lookup and a shield/resource condition. 5502 should share Paragon's `IsPvEMap` guard so
   it never becomes a PvP mitigation stat.
2. **5503, 5509, 5513, 5514** reuse existing `UnitScript` hooks (`ModifyHealReceived`, `OnHeal`,
   `OnAuraApply`, `OnDamage`) and need no engine edit. 5509 must check
   `aura->GetCasterGUID() == unit->GetGUID()`, `IsPositive()`, and exclude periodic auras.
3. **5506, 5507, 5508** are utility/tempo effects with existing hooks (`OnUnitUpdateRunSpeed`,
   `CanUnitAttack`, `OnPlayerUpdate`). 5507 should not affect PvP or scripted aggro.
4. **5511, 5512** are defensive procs. 5511 must exclude periodic damage and enforce the 3-second ICD
   to avoid a self-heal loop; 5512 is a pure damage cap in `OnDamage`.
5. **5504 Precision** is the only proposal that is not module-local: melee crit uses `crit_bonus` in
   `Unit.cpp` and spells use the static `Unit::SpellCriticalDamageBonus`. Either edit both paths or
   apply a hidden `SPELLMOD_CRIT_DAMAGE_BONUS` aura. Defer to a second wave.
6. **5510 Prosperity** is blocked on a pre-charge hook: `OnAuraRemove` fires after the charge is gone.
   Implement only if `Aura::DropCharge` can be guarded; otherwise drop it.

### 5.2 Seven edits to the current Loom catalog

1. **`5016 Carrion Dividend` violates Loom's own 20% ceiling.** `CarrionCount` adds
   `base × rank / 10`, which is +10% per rank and **+200% at rank 20**; the design invariant says
   shared perks stop at 20% with Salvage Sense as the single exception. Retuning the effect to +1% per rank
   (20% at rank 20) preserves all 20-rank receipts; reducing `maxRank` to 2 would break ranks 3–20 and
   need a refund path. Either retune the effect now, or document Carrion as exception #2 and schedule
   the balance change. Synastria's only loot-chance perk (`1557 Prestige: Loot Chance`) is 1 rank; this character's current value is 0.000%, which supports the smaller number.

2. **Two different perks share the name Bound Heart.** `2001 Bound Heart (Legacy)` is the 5-rank,
   purchasable entry wired to `BoundHeartId`: +1% maximum health per rank. `2016 Bound Heart` is a
   different effect — a 20% maximum-health absorb when a direct hit would leave you below 35% health,
   20 ranks, `purchasable = false`, receipt purpose `perk.bound_heart_last_refuge` — and is never read
   by the effect code. The names collide and the live max-health feature is the 5-rank entry, so a
   reader reasonably assumes the 20-rank row is its successor. `2016` is now `Refuge Ward` (its capstone
   remains `Last Refuge`), so the displayed names no longer collide; wire it as the distinct absorb perk it
   is. Synastria's 10 retired entries show the right pattern: keep legacy data, but make the live row
   unambiguous.

3. **`4001 First Calling` and `4002 Deep Practice` are preview rows sent to every client.** They are
   `purchasable = false`, so the client desaturates them and marks the capstone “(preview)” with
   “Effect not implemented; upgrade locked”, but they still occupy two of the 63 catalog rows. Synastria hides 50 entries per character. If the catalog is meant
   to advertise future content, keep them; if not, filter non-purchasable entries in `SendCatalog` or
   add a `hidden` flag to `PerkDefinition`.

4. **Seventeen entries contain 27 literal `rank%` tokens and the client never substitutes them.**
   `SendCatalog` sends `perk.description` verbatim and `LoomPerks.lua` has no `gsub`/replace. The
   affected entries are `1002, 1013, 2002, 2004, 2005, 2006, 2011, 2014, 5001, 5003, 5005, 5006, 5007,
   5008, 5009, 5013, 5014`. Replace each token with the actual per-rank value (“1% per rank”) or add a
   server-side renderer using the new amount table. Synastria renders `$0d` at dump time, so its
   tooltips never show a raw placeholder.

5. **Add the per-rank amount table to `PerkDefinition`.** This is the structural edit that makes 1–4
   unnecessary and lets every future perk share one source of truth between tooltip and server effect.
   Synastria's `levels[rank].amounts[1..5]` is the model; Loom needs 4 slots, not 5. Backfill the three
   live perks first (`2001`, `5002`, `5016`), then the design-only `2016` and the rest.

6. **Adopt a rank-1 floor for new perks.** Synastria's most common curve gives rank 1 one third of the
   maximum. Loom's 20-rank flat curve gives rank 1 one twentieth. For new 10-rank perks, use
   `amount(rank) = max × (0.333 + 0.667 × (rank − 1) / 9)`; for new 20-rank perks, use
   `max × (0.15 + 0.85 × (rank − 1) / 19)` (rank 1 = 15% of max, not 5%). Do **not** retrofit this onto
   live receipts without a migration; it changes the value of every existing rank.

7. **`5014 Salvage Sense`'s capstone is the other explicit >20% effect.** Its capstone refunds all
   materials and yields four times the normal output. Synastria often pairs over-ceiling effects with a
   downside (`Stubborn` -80% healing, `Master` -50% damage, `Concentration` +100% damage without a
   shield). Either add a comparable downside or record the exception next to Carrion in the invariant
   document, so “20% ceiling” remains a rule rather than a slogan.

### 5.3 Five things not to import

1. **The 139 ability-specific perks.** They name WotLK abilities and require per-spell hooks. Loom
   supports 32 CoA classes; Synastria covers 10. The repo already documents that legacy `611xxx`
   affix/spell IDs collide with native CoA spells, so copying IDs or names is worse than copying ideas.
2. **The 88 option/choice perks (205 option slots).** Loom has no option mask, persistence table, wire
   field or UI. Paragon's `buy` frame carries only id, expected rank and operation id; a choice would
   need a new protocol version and a server-side option registry.
3. **The 52 pet/guardian perks.** Loom has no pet ownership or pet-stat model. CoA pets are
   class-scripted (hunter, death knight, warlock, custom classes); a generic Loom pet layer would
   duplicate native scaling and risk double-dipping.
4. **Values above Loom's 20% ceiling and one-rank mega-effects.** Synastria routinely uses 50%, 100%,
   150%, 500% and 1770-second durations (`266 Improved Frost Ward`, `1370 Careful Aim`, `238 Improved Black Arrow`).
   These are balanced by cast times, costs or downsides that Loom's additive catalog does not carry.
   Adapt the shape and the condition, not the magnitude.
5. **Hard downside tradeoffs.** `Stubborn` (-80% healing taken), `Master` (-50% damage), `Concentration`
   (+100% damage without a shield) and `Intangible` (-10% damage done) are punitive antisynergy. Loom's
   shared perks are additive; importing these would break the power budget and the “additive and
   separate” invariant.

Catalog hygiene is separate from the five: Synastria's 36 locked, 10 retired, 7 non-offered and 50
hidden entries are not content to import. They are evidence that a production catalog needs a
`hidden`/`retired` state, which Loom currently lacks.

---

## 6. Method and reconciliation

Computation method:

- `perks.json` was loaded with Python's `json`; `catalog` is the 459-entry list.
- Category, rank, flag, option and class-requirement counts are direct `collections.Counter` totals.
- The rank curve was tested per amount slot (5 slots per level) against
  `B + (M − B) × (rank − 1) / 9`; a slot passes if its maximum deviation is ≤ 0.6. 859 non-zero slots
  were tested; 854 pass.
- The primary-family table is a first-match ordered keyword classifier. The order is meta, economy,
  pet, ability-specific, DoT, proc, sustain, control, mobility, tempo, resource, conditional, flat;
  unmatched rows are `other`. Counts are primary-family, not exclusive.
- The mechanic-prevalence table is independent keyword matching and overlaps deliberately.
- Loom counts were parsed from `LoomPerkCatalog.h` and `LoomSharedPerkDefinitions.inc`; the 60 shared
  entries are 15 per category, all `maxRank = 20`, all `100/100`, with two `purchasable = true`
  (`5002`, `5016`) plus the header's `2001`.

Reconciliation:

| Check | Value |
|---|---:|
| Category table total | 459 |
| Shared + class | 165 + 294 = 459 |
| Rank distribution | 404 + 49 + 5 + 1 = 459 |
| Option distribution | 371 + 52 + 14 + 8 + 3 + 6 + 1 + 1 + 1 + 1 + 1 = 459 |
| Primary-family table total | 139 + 52 + 45 + 43 + 36 + 33 + 29 + 24 + 15 + 12 + 9 + 8 + 5 + 9 = 459 |
| Class-restricted links | 5 + 5 + 6 + 6 + 7 + 2 + 5 + 7 + 8 + 8 = 59 (41 perks) |
| Loom catalog | 60 shared + 2001 + 4001 + 4002 = 63 |
| Loom purchasable | 2001 + 5002 + 5016 = 3 |

Limitations:

- The dump has no price, currency, icon or acquisition-cost field, so no Loom cost recommendation can
  be data-derived. The 200/200 costs above are assumptions.
- `hidden` is character-specific (class mask + retirement + offer state). The 50 count is for the
  dumped character, not a global total.
- `amounts[0]` is not always the value shown in the description (Vampire 62), so the curve table is a
  slot-level analysis, not a claim that every tooltip's first number follows that curve.
- Set and task analysis is a sibling deliverable; this report only uses set membership to explain
  catalog shape.
- No build or server run was performed. All findings are static data and source inspection.

---

## 7. Five highest-value findings

1. Synastria is 64% class-labelled and 30% ability-specific (overlapping); only ~12% is a single-clause passive, so
   Loom cannot clone the catalog, only mine its shapes.
2. Its dominant rank shape is linear over 10 ranks, with rank 1 at 33–50% of the maximum; Loom's
   20-rank flat curve puts rank 1 at 5%, which is the real feel gap.
3. Loom already has the engine hooks for 12 of the 14 proposed adaptations; the missing layer is a
   cached `rank(player, perk)` lookup and a per-rank amount table, not new engine code.
4. Loom's catalog is 95% preview (3 of 63 purchasable) and has no hidden/retired state; Synastria
   keeps 50 hidden and 10 retired entries without showing them as live choices.
5. The immediate data-shape fixes are: per-rank amounts, a rank-1 floor, a cached rank lookup,
   catalog visibility, and replacing the 27 literal `rank%` tokens that reach tooltips unchanged.
