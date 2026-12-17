# Path of Duality: spell 129243 end to end

Use this reference when changing the Wildcard Path of Duality, its linked helper auras, the Loom
dual-class projection, or when adding another passive that reuses the Duality shape. The installed
data wins over this description; re-check it with the commands at the end.

## Installed records

Source: `Spell.dbc` in `C:/CoAC/Build/bin/RelWithDebInfo/data/dbc` (234 fields, 936-byte records,
209,512 rows). `spell_dbc` has rows for `129245` and `129246` only; for the other five IDs the
effective server `SpellInfo` matches the DBC.

| ID | Name | Attributes | Effects |
|---|---|---|---|
| 129243 | Path of Duality | `0x40` (passive) | eff 1: APPLY_AURA (6), aura 284 `SPELL_AURA_LINKED`, trigger 820054; eff 2: same, trigger 954699; eff 3: APPLY_AURA, aura 4 `SPELL_AURA_DUMMY`, amplitude 15000 ms |
| 129244 | Path of Fortitude | `0x40` (passive) | eff 1: linked 820040; eff 2: linked 954699; eff 3: dummy, no amplitude |
| 129245 | Unleashed Force | `0x40`, `0x10000000`; family 7 | eff 1: aura 79 `SPELL_AURA_MOD_DAMAGE_PERCENT_DONE`, base points 5, misc 127 (all schools), target 1 |
| 129246 | Twin Flurry | `0x40`, `0x10000000`; family 7 | eff 1: aura 192 `SPELL_AURA_MOD_MELEE_RANGED_HASTE`, base points 9, misc 1; eff 2: aura 65 `SPELL_AURA_MOD_CASTING_SPEED_NOT_STACK`, base points 9 |
| 820054 | Path of Duality: Stat Buff | `0x298001d0`, `0x1` | eff 1: aura 344 `SPELL_AURA_ASCENSION_MOD_ATTACK_POWER_FLAT`, base points -1; eff 3: dummy |
| 820056 | Path of Duality: Strength -> AP | `0x29800190`, `0x10000000`, `0x1` | eff 1: aura 268 `SPELL_AURA_MOD_ATTACK_POWER_OF_STAT_PERCENT`, base points 99, misc 0 (Strength) |
| 820057 | Path of Duality: Agility -> AP | `0x29800190`, `0x10000000`, `0x1` | eff 1: aura 268, base points 99, misc 1 (Agility); eff 2: aura 212 `SPELL_AURA_MOD_RANGED_ATTACK_POWER_OF_STAT_PERCENT`, base points 99, misc 1 |
| 954699 | Primary Stat: Duality | `0x80800000`, `0x1` | eff 1: dummy; shares its tooltip text with 820054 |

`129245` and `129246` have `EquippedItemClass = -1`, `EquippedItemSubclass = 0` and
`EquippedItemInvTypes = 0` in the installed DBC. Their tooltips say "When wielding a Two-Handed
weapon" (129245) and "When wielding a One-Handed weapon" (129246); the DBC file itself applies no
weapon restriction, and the `spell_dbc` rows plus `ApplyAscensionPathPassiveContract` supply it.

## Wildcard script

`src/server/coa/AscensionWildcardReconstruction.cpp`, `aura_wildcard_path_of_duality`:

- `Period` makes effect 3 periodic and uses its 15,000 ms amplitude.
- `Apply` and `Tick` call `Convert()`.
- `Convert()` compares `STAT_STRENGTH` and `STAT_AGILITY`. Strength wins ties. It keeps the matching
  helper (`820056` for Strength, `820057` for Agility), removes the other helper, refreshes the kept
  helper's duration, or casts it when absent.
- `Remove` removes both `820056` and `820057`.
- The script is bound to `129243` under the name `aura_wildcard_path_of_duality`.

The Wildcard starting kit grants `129243` and `129246`; `AscensionWildcard::ENTRY_SPELLS` maps
`129243 -> { 129245, 129246 }`, so a native Wildcard can own both Unleashed Force and Twin Flurry.
The script only owns the Strength/Agility helper selection; it does not gate either one by weapon.

## Projection lifecycle

`DualityProjection::Spells` is `{ 129243, 129245, 129246 }` in
`src/server/game/Entities/Player/DualityProjection.h`. The helpers `820054`, `820056`, `820057` and
`954699` are not projected directly: `820054` and `954699` arrive through the linked effects of
`129243`, and the script adds one of `820056`/`820057`.

`Player::SetDualityProjection(bool enabled)`:

- Sends learn or unlearn packets for each projected spell that has no native stored active spell and
  no talent in the active spec.
- Sets `m_dualityProjection`, resets `m_dualityRefresh`, and calls `UpdateDualityProjection(0)`.

`Player::UpdateDualityProjection(uint32 diff)`:

- Runs at most once per second. If projection is off and there is no secondary projection, it stops
  unless called with `diff == 0`.
- Refreshes every secondary projected passive.
- For each `DualityProjection::Spells` entry, reads the spell info and the aura on the player.
  A spell is native when `HasStoredActiveSpell(id)` or `HasTalent(id, GetActiveSpec())`; a native
  aura is unmarked as a projection.
- `DualityProjection::Decide(enabled, usable, native, present, ours)` returns `None` for native
  spells; `Apply` when projection is enabled, the player is alive and the passive is usable, and no
  aura is present; `Remove` only when projection is disabled and the existing aura is ours.
- Applied auras are marked with `MarkDualityProjection(true)`.

`Aura::CanBeSaved()` refuses to serialize a projected aura (`IsDualityProjection()`) and a secondary
projection. It also refuses to serialize `820054`, `820056`, `820057` and `954699` while their
`129243` parent is projected. The shared `954699` remains saveable when `129244` Fortitude is also
present, because that aura is no longer solely supplied by Duality.

`AuraEffect::HandleAuraLinked` treats `954699` as shared by Duality and Fortitude: a projected
`129243` does not remove the linked Primary Stat aura when `129244` is present, and `129244` does not
remove it when a projected `129243` is present. Removing either parent removes the linked aura only
when the other is absent.

## Core special cases keyed to 820054

`820054` is more than a stat buff; it is the marker used by several core paths:

- `Spell.cpp` suppresses the next-auto-attack reset for non-melee, non-ranged spell casts while the
  caster has `820054`.
- `Unit.cpp` multiplies advertised spell damage and healing benefit by 7/4 while the unit has
  `820054` (the tooltip's 75% spell power increase).
- `SpellAuraEffects::HandleAuraDummy` updates the player's spell damage and healing bonus when
  `820054` is applied or its amount changes.
- The linked-aura handling above uses `954699` to keep Duality and Fortitude from deleting each
  other's Primary Stat aura.

## Loom dual-class contract

`modules/mod-loom-dualclass/src/LoomDualClass.cpp`, `HasDualityContract()`, accepts the projection
only when all of the following hold:

1. `129243`, `129245` and `129246` exist and are passive.
2. `129243` effect 1 is linked with trigger `820054`; effect 2 is linked with trigger `954699`;
   effect 3 is a dummy with a non-zero amplitude.
3. `129245` effect 1 is `SPELL_AURA_MOD_DAMAGE_PERCENT_DONE`.
4. `129246` effect 1 is `SPELL_AURA_MOD_MELEE_RANGED_HASTE`; effect 2 is
   `SPELL_AURA_MOD_CASTING_SPEED_NOT_STACK`.
5. `129245` has `EquippedItemClass == ITEM_CLASS_WEAPON` and `EquippedItemSubClassMask == 0x1562`.
6. `129246` has `EquippedItemClass == ITEM_CLASS_WEAPON` and `EquippedItemSubClassMask == 0xA091`.
7. `820054`, `954699`, `820056` and `820057` exist.
8. `aura_wildcard_path_of_duality` exists, is registered, and is bound to `129243`.

With the raw client DBC, checks 5 and 6 fail: both spells have item class -1 and mask 0. Two layers
restore them. `ApplyAscensionPathPassiveContract` (`src/server/coa/AscensionFreepick.cpp`) forces
`ITEM_CLASS_WEAPON` with masks `0x1562`/`0xA091` onto the loaded `SpellInfo` for `129245`/`129246`,
and the applied `spell_dbc` rows carry the same values. The contract therefore holds and the
projection is enabled; `Duality disabled: passive records, weapon overrides or validated Path binding
unavailable` appears only if those records, the forced fields or the script binding change. The client
`Spell.dbc` still holds -1/0, so its tooltip can disagree even when the server contract passes; the
client copy is a separate patch step.

The guard exists because the raw data above does not match the tooltips. A native Wildcard is not
protected by `HasDualityContract()`: it can own `129243`, `129245` and `129246` from the starting kit
and `ENTRY_SPELLS`, and both Unleashed Force and Twin Flurry then apply without a weapon check. The
guard only keeps Loom from reproducing that mismatch in a dual-class projection.

## Contract for a future Duality-style spell

A replacement or parallel passive must preserve the whole shape, not just the visible buff:

1. Parent passive with three effects: linked `820054`, linked `954699`, and a dummy periodic effect
   whose amplitude drives the Strength/Agility helper refresh. The script must stay bound to the
   parent by name.
2. `820054` must exist with the flat attack-power aura 344 plus the dummy effect, because the core
   special cases and the save suppression key off it. If the helper is renamed, update
   `Spell.cpp`, `Unit.cpp`, `SpellAuraEffects.cpp` and `Aura::CanBeSaved()` together.
3. `820056` and `820057` must keep the 99% Strength/Agility to attack-power conversion and the
   Agility ranged attack-power component. The script chooses exactly one; the other is removed.
4. `954699` must remain the shared Primary Stat dummy. Update the 129244/Duality linked-aura guard
   if another parent starts supplying it.
5. `129245` and `129246` must carry the damage and haste auras and the intended weapon restrictions.
   The current Loom contract expects item class 2, mask `0x1562` for the two-handed spell and
   `0xA091` for the one-handed spell. Restore those fields in the DBC (and the client DBC), or add
   `spell_dbc` overrides, before enabling projection. Do not weaken the contract unless the design
   intentionally removes the weapon restriction.
6. Keep `DualityProjection::Spells` and `MarkDualityProjection` in sync with the parent and both
   weapon spells; keep projected auras out of `CanBeSaved()`, and keep native spells/talents
   authoritative over projection.
7. Add the script to the spell's script binding and cover the apply, 15-second convert, helper swap,
   removal, and the 129244 shared-954699 case.

## Pair aura

The pair stat buff is its own feature and must not inherit the Duality contract's gates.

- `rev_20261204_04_loom_pair_buffs.sql` writes 31 `spell_dbc` rows, `129247`-`129277`. Each is an
  ability (`Attributes` 327696, not passive), `Effect_1` 6 `SPELL_EFFECT_APPLY_AURA`, `EffectAura_1`
  137 `SPELL_AURA_MOD_TOTAL_STAT_PERCENTAGE`, `EffectBasePoints_1` 4 (5%), `DurationIndex` 21,
  `CastingTimeIndex` 1. `EffectMiscValue_1` is the stat bitmask: bit 0 Strength,
  1 Agility, 2 Stamina, 3 Intellect, 4 Spirit, and `LoomPairStat::SpellForMask` picks
  `129247` + mask - 1.
- `LoomPairNames::StatMask` ORs the primary active profile with the secondary specialization
  profile. Stock primaries resolve through `TalentTab.dbc` from `GetMostPointsTalentTree()`; custom
  classes through the active advancement specialization. A missing profile yields 0, never a
  guessed tab 0.
- Hero primary contributes no bits by design (`PrimaryProfileOptional`); the secondary half still
  applies. Hero secondary contributes only the primary half. `StatMask` yields 0 until a secondary
  specialization is stored and the player is at least level 10, because `GetSecondaryTalentSpec`
  rejects a spec below 10.
- The gate is the pair as `LoomPairNames::StatMask` resolves it: `Loom::DualClass::GetSecondaryClass`
  plus a stored secondary specialization. It is deliberately not `Player::GetSecondaryClass` and not
  `IsDualityProjectionEnabled()`; a missing contract record must not silently zero the aura.
- Every refresh reconciles the whole block: auras and temporary ranks other than the current mask
  are removed, the current spell is learned as a temporary spell, and its aura is applied when the
  player is in world. Nothing about a manual cancel persists: the next refresh (login, specialization
  change, secondary change) re-applies the aura, and the learned spell recasts it in between. That
  is intended: cancellation is a convenience, not a persisted opt-out, and no opt-out exists.
- `PairStatMask::Applies` reads `EffectMiscValue` 5..31 as a bitmask for every aura 137 spell, not
  only this block, so a native row must not use 5..31 for a single stat. -1 (all) and 0..4 (one
  stat) keep their old meaning.
- Checks: `apps/coa-tests/loom_pair_buffs/test_pair_buff_mysql.py` proves the 31 rows, their masks
  and a replay against a disposable server;
  `modules/mod-loom-dualclass/tests/test_loom_pair_profiles.py` proves every pair resolves a
  non-zero mask, and `modules/mod-loom-dualclass/tests/test_loom_pair_names.py` proves the 992
  names stay unique and match the Lua table. The server reads these rows from `spell_dbc`, so the
  aura survives a client DBC that lacks them, but the tooltip stays blank until a patch carries the
  rows.

## Checks

- Read the DBC with the 234-field/936-byte layout; the equipped fields are indices 68, 69 and 70.
  Verify the same IDs against `spell_dbc` (`EquippedItemClass`, `EquippedItemSubclass`,
  `EquippedItemInvTypes`) before treating a raw DBC value as effective.
- Check `DualityProjection::Spells`, `CanBeSaved()`, the 820054 special cases and the linked-954699
  guard after any rename.
- Verify the Loom log line for an eligible dual-class selection; absence of the line in a running
  server is not proof that the contract passed if the binary predates the source.
- In-game verification is not available from the source tree; a client check must confirm the
  tooltip and which of the two weapon buffs is actually present with each weapon type.
