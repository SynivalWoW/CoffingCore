# CoffingQuest Module Completion and QA Plan

## Scope

This plan covers CoffingQuest-maintained modules that are now tracked by the
main repository. Third-party modules with their own nested Git repositories
are deliberately out of scope unless they block a CoffingQuest feature.

### Foundations

- `mod-loom`
- `mod-loom-guild`, `mod-loom-loot`, `mod-loom-openworld-flying`
- `mod-loom-paragon`, `mod-loom-stronghold`, `mod-loom-vigil`
- `mod-dualclass`
- `mod-torment`

### Custom class/form modules

- Haranir: `mod-windsaber`, `mod-carnage`
- Warrior: `mod-gronnwalker`, `mod-devastation`
- Mage: `mod-evoker`
- Druid: `mod-feralheart`, `mod-ursoc`, `mod-elune`
- Priest: `mod-arrakoa`
- Death Knight: `mod-mawsworn`, `mod-lichbane`
- Shaman: `mod-ascendance`
- Warlock: `mod-voidbrute`
- Hunter: `mod-huntmaster`

## Release gates

Every module must pass all applicable gates before it is called complete.

1. **Source gate:** clean static build succeeds with no new compiler warnings.
2. **Database gate:** a fresh database import and an upgrade from the current
   development database both apply every module SQL file without errors.
3. **Startup gate:** the server boots with the module enabled and no missing
   script, spell, DBC, creature-template, or configuration warnings.
4. **Client gate:** a clean CoffingQuest client has the required DBC, model,
   icon, addon, and UI data; no missing-name, missing-icon, or invisible-form
   symptom is accepted.
5. **Gameplay gate:** the module's feature checklist passes on a player
   character, after relogging and zoning where relevant.
6. **Regression gate:** normal WotLK class and equipment behavior remains
   correct. Hunter bow/ammo and gun/ammo tests are mandatory after any spell,
   equipment, form, or shared-core change.

## Phase 0 — Stabilize the foundation

1. Keep the tracked module baseline commit as the recovery point.
2. Audit and separately commit the twelve existing CoffingQuest core patches.
   Each patch needs a short purpose statement, owning feature, and test.
3. Define a single release order for SQL updates. New work must use dated or
   `mod_loom_zzz_*` forward-only migrations; never revise an already-applied
   base SQL file to repair a live database.
4. Create a client-patch manifest listing every custom DBC, model, texture,
   addon, and MPQ patch required by a release.
5. Add a release smoke test: build, fresh import, upgrade import, boot, and
   log scan.

## Phase 1 — Validate Loom before dependent systems

`mod-loom` is the dependency hub. Complete its own assembly checklist before
declaring a satellite or custom class ready.

- Verify account/character progression, perks, advancement, spell grants,
  item systems, and client addon handshakes.
- Test one representative feature from each major Loom subsystem: progression,
  mystic enchant, loot, companion, storage, challenge, and client UI.
- Confirm the seven satellites load after Loom and can read their required
  tables/configuration.
- Validate satellite-specific acceptance cases:
  - Guild/Stronghold: guild creation, permissions, persistence, and relog.
  - Loot: generation, affixes, persistence, trading/equip restrictions.
  - Paragon: award, spend, cap, and character reload.
  - Open-world flying: eligibility, zone restrictions, dismount, relog.
  - Vigil/Torment: entry, progression/rewards, reset, failure, and cleanup.

## Phase 2 — Validate DualClass

1. Create, enable, disable, and re-enable a dual-class character.
2. Test every primary/secondary resource family: mana, rage, energy, and runic
   power.
3. Verify level-based spell grants, class-pair buffs, title display, relog,
   death, respec, and character-select cache export.
4. Test Hunter as primary and secondary class, including bow/gun ammunition.
5. Test at least one combination with each custom form family before release.

## Phase 3 — Complete the custom class modules by family

Complete one family at a time. Do not add another family while one has startup,
client-data, or persistence failures.

For every class/form module, test:

1. Talent tab/tree appears and ranks can be purchased/refunded.
2. Form entry/exit preserves the intended resource and equipment behavior.
3. Every active ability casts, has the intended target/range/cooldown, and
   handles invalid targets correctly.
4. Core passive builds and consumes its resource at zero, one, maximum, death,
   zoning, relog, and respec.
5. Each talent rank changes its intended mechanic.
6. Capstone works, then continues to work after relog and respec.
7. Group, PvP, dungeon, battleground, vehicle, mount, and death interactions
   do not leave orphan auras/forms or break normal spells.
8. Client visuals, model, icon, tooltip, and combat-log naming are correct.

Suggested order:

1. Druid family: Feralheart, Ursoc, Elune.
2. Death Knight family: Mawsworn, Lichbane.
3. Warrior/Haranir melee family: Gronnwalker, Devastation, Windsaber, Carnage.
4. Caster family: Evoker, Arrakoa, Ascendance, Voidbrute.
5. Hunter: Huntmaster and multi-pet behavior.

## Phase 4 — Regression suite and release readiness

Maintain a small permanent character roster: one normal character of every
WotLK class, one Hunter with bow/arrows and gun/bullets, one dual-class test
character, and one representative character for each custom form family.

For each release:

1. Start from the published server build and client patch.
2. Apply SQL updates to a copy of the current database.
3. Run the startup/log scan and the foundation smoke test.
4. Run the relevant class family checklist plus the all-class equipment test.
5. Record build revision, SQL migration names, client patch version, tester,
   observed result, and any known limitation in release notes.

## Definition of done

A module is complete only when its source, SQL migrations, configuration,
client assets, and test evidence all live in version control; a fresh install
and an upgraded installation work; and its release checklist has no unresolved
critical or high-severity issue.
