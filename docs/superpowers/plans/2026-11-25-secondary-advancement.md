# Playable Secondary Advancement Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox syntax.

**Goal:** Learn, cast, switch, and restore across 31 source classes, including a mixed Hero build.

**Architecture:** A server-owned catalog resolves advancement entries to rank spells and eligibility. An independent secondary purchase ledger drives reversible grants. The Hub requests changes and renders server decisions; it never decides ownership, currency, or class.

**Tech stack:** CoAC C++, character DB transactions, client/server DBCs, Lua 5.1 LoomBridge.

**Spec:** ../specs/2026-11-24-loom-secondary-progression.md

## Global constraints

Active checkout only; preserve local edits. Do not change the player's native class or global spell definitions. No primary point debit. Keep baseline spells available regardless of specialization. Hero has one shared budget and no secondary specialization gate. Server compilation and in-game testing belong to the developer.

## Review focus

Stale requests after switching; shared native and secondary spell ownership; paid ranks with missing implementation; duplicated native and wildcard entries; cancellation or relog reapplying a buff.

## Source audit

Read-only scan of deployed Data/dbc on November 25: joined CharacterAdvancement dword 32 to CharacterAdvancementClassTypes ID and class field 2, inspected nonzero rank fields 5 through 9, and checked them against server Spell IDs. For classes 1–9 and 11–32: 4,943 ranked rows, 6,602 rank references, zero missing IDs. Class 10 separately has 5,306 ranked rows: do not add these indiscriminately to the 31-source union. These counts precede learnability, client parity, and script checks. CharacterAdvancement declares 179 fields but its physical record stride is 692 bytes; use the native reader's dword offsets, not field count times four.

## Delivery sequence

1. **Catalog.** Create modules/mod-loom-dualclass/src/LoomSecondaryCatalog.{h,cpp} and tests/LoomSecondaryCatalogTest.cpp. Interface: FindRank(sourceClass, entryId, rank) returns a validated grant or a locked reason. Test all 31 owners, DK spec 81 vs tab 400, custom baseline tab 87, five-rank rows, missing dependencies and cyclic prerequisites. Compare client spell/rank records and resolve runtime script requirements before enabling rows. Reuse AscensionCoATalentData for custom classes where its projection preserves the authored ranks; its loader explicitly excludes standard classes and its entry structure stores three spell IDs. Do not silently truncate.

2. **Purchases.** Extend LoomSecondaryTalents.cpp with a character migration for allocations keyed by character, secondary, build/spec, source and entry; Hero always uses one build key. Test duplicate requests, stale class/spec revision, insufficient points, requirements across mixed trees, and two simultaneous last-point purchases in a disposable DB. Validate and commit rank and budget atomically before granting. Never charge for switching or restoring.

3. **Runtime grants.** Implement reconciliation in LoomDualClass.cpp using source-tagged ownership; verify a shared native spell survives deactivation and a secondary-only passive loses its effect. Implement primary-resource pricing at both cast validation and debit, limited to inherited casts. Test insufficient resource, interrupted casts, and native spell overlap. Unsupported cast mechanics must be locked before purchase. Apply the same active-secondary scope to purchased class perks and set bonuses without deleting ranks.

4. **Hub.** Extend LoomHub.lua and LoomSecondarySpecWireTest.lua. Expose a gated Secondary Advancement page with Talent Trees and Learnable Spells. Test late replies after clearing, pagination/filtering, baseline entries, and Hero purchases from two different sources against the same balance. Native progression stays untouched.

5. **Combination buff.** Reconcile one themed, manually cancellable, recastable buff. Use reviewed spec stat profiles; Hero uses only the primary specialization. Test 5% per distinct stat, clean replacement after spec changes, and cancellation across refresh.

6. **Release gate.** Run unit, transaction, and Lua tests; verify deployed client/server data parity and refresh Graphify. Only then stage the MPQ and request the user's compile. On DK/Unholy, Primalist, and mixed Hero verify actual casts or passive effects, resource delta, switching, restoration and relog. Keep catalog coverage and runtime proof separate in the release notes.

## November 26 checkpoint: purchase-to-grant pilot

Catalog browsing covers 31 owners; runtime approval is per rank, not per class. Reviewed entries: DK Anticipation (14163), Mage Fire Blast, Scorch and Ice Lance (18394, 18396, 18404), and Primalist Tranquil Mind and Stoneskin (6509, 6600). The Mage entries retain school tab attribution but have no specialization gate. Other mechanics, including flat costs and rune costs, are not released by this pilot. Combination stat buffs and class perk/set reconciliation remain separate work.

The character migration is rev_20261126_01_loom_secondary_purchases.sql. Native catalog and purchase-policy executables, five Lua 5.1 fixtures, a disposable MySQL 8 receipt test, and isolated MSVC syntax checks passed; no live DB migration, server link, or in-game cast is asserted. Installed client MPQ SHA-256: 22deebb480ea32d4b450579aa2f79b65c26f75e4157208c194b54041b380922e. Recompile and verify live grant, actual resource debit, deactivation and restoration before expanding the manifest.

Graphify indexes the C++ grant and Lua UI sources. The code index is not proof of MPQ/DBC contents, SQL semantics, or macro-expanded tests: use archive member digests, the database fixture, and the compiled tests for those.

## November 28 checkpoint: Hunter, Paladin and Death Knight

The reviewed manifest covers every rank of the three classes whose shape the server can verify: Paladin 253/254, Hunter 290/294, Death Knight 189/259. Ranks without a reviewed row stay locked: most of the 70 locked Death Knight ranks cost runes, which a secondary class cannot pay, one Paladin rank requires a stance, and four Hunter ranks (Eyes of the Beast, Volley, Tame Beast, Eagle Eye) are channeled, which the runtime fingerprint refuses.

`apps/coa-dbc/generate_loom_reviewed_secondary.py --data <Data/dbc> --check` regenerates and verifies `LoomReviewedSecondaryData.h` from the deployed CharacterAdvancement, CharacterAdvancementClassTypes and Spell tables. It releases instant, non-channeled spells with no rune cost, no per-second mana cost and no stance requirement, and pins, per rank, the spell ID and the effect, target, aura, trigger and misc value of all three effects. `LoomReviewedSecondary.cpp` re-checks that fingerprint at purchase time, so a rank whose data changed after review is refused rather than granted. This is a data review, not gameplay proof: no purchase, cast, resource debit, deactivation or restore has been exercised on a live server.

## November 29 checkpoint: converted rune costs

`Spell::ResolveCastCost` converts a rune cost to the caster's primary resource: 8% of base mana, 16.6 rage, 15 energy, 12 focus or 15 runic power per rune. Rage and runic power are stored in tenths, so the constants are 166 (1000/6) and 150. The rage value is deliberately one sixth of the unmodified 100-rage bar: six runes fit within it (6 x 166 = 996 tenths), one rune costs 16.6 rage, and no talent or buff is needed to pay for a converted six-rune cast. Integer division cannot make six runes cost exactly 1000 without rounding one of them above the bar. The conversion reads the `SpellRuneCost` record, so Death Strike's two runes cost 16% base mana or 33.3 rage. Cost spellmods are not applied to the converted amount. The conversion is not gated by the release: a game master can project an unreleased rune spell through `Loom.Secondary.PreviewRuneSpell` and exercise the path with the option off.

The 68 reviewed rune-cost ranks are released only when `Loom.Secondary.RuneCostRanks = 1` in `modules/mod-loom-dualclass/conf/mod-loom-dualclass.conf.dist` (default 0). The reviewed manifest is 807 ranks: Paladin 253, Hunter 290, Death Knight 257, Mage 3, Primalist 4. Army of the Dead is locked because it is channeled. Blood Tap (entry 18254, spell 1145529) is held back for two reasons: the advancement entry requires level 64 at the 60 cap, and the row declares a 6% mana cost while native Blood Tap 45529 declares a 6% health cost. It cannot be bought or projected at 60; the power type still needs a health-cost policy if the cap rises. Ghoul Frenzy is not a hybrid in practice; its 9% value is inert for `POWER_RUNE` spells natively and the conversion ignores it for the same reason.

The spell packets stay tied to the spell's declared power type; the client's orb is updated by the normal `SMSG_POWER_UPDATE` from the debit, and a converted cast sends no rune cooldown list. `AscensionSendSpellCostPatch` now zeroes the secondary rank's declared power type, mana cost, mana cost percentage, per-level and per-second mana cost and rune cost in the client rows, so the client does not demand a second resource at cast time. Health costs are left untouched. The converted amount itself is not previewed by the client tooltip.

## December 4 checkpoint: pair buffs and client rows

`apps/coa-dbc/generate_loom_pair_buffs.py` builds 31 `spell_dbc` rows at `129247..129277` (mask `mask + 2`) and appends the same rows to a full 234-column `Spell.dbc`. Each row has one `SPELL_AURA_MOD_TOTAL_STAT_PERCENTAGE` effect with `EffectBasePoints = 4` (5%), `DurationIndex = 21` (permanent), target 1 and `EffectMiscValue` equal to the five-stat mask (`5..31`). The core aura handler and `Unit::UpdateStats` treat values `5..31` as a bitmask; no second spell or 62-row split is needed. The generated SQL is `data/sql/updates/pending_db_world/rev_20261204_04_loom_pair_buffs.sql`.

The client MPQ is `Build/loom-pair-buffs/Patch-ZZZZSyn1.mpq` (SHA-256 `dc79f99a9bac5e2bed6194b66e61ccfa7f962aabe7d46a9c4d3ecfc23b7ba612`), installed as `C:/Synastria/Data/Patch-ZZZZSyn1.mpq`. The patched `Spell.dbc` is also copied to `modules/mod-loom/client/DBFilesClient/Spell.dbc` and the local `Data/dbc/Spell.dbc`; all three carry the same 209,543-row table with 31 pair rows, sorted by ID. The generator replaces the reserved rows instead of appending duplicates, and the MPQ builder refuses a missing, unsorted or incomplete pair block.

`LoomPairBuff.cpp` applies one aura on refresh, secondary selection, primary or secondary spec change, and sends cost patches for every known secondary rank. The aura spell is granted as a temporary spell so the player can recast it after cancelling; login only grants the temporary spell and sends cost patches, it never reapplies a cancelled aura. A mask change removes the old aura and temporary spell before applying the new pair. The pair is also removed when the secondary class is cleared. `Spell.cpp`, `LoomDualClass.cpp` and `LoomReviewedSecondary.cpp` compile in isolation. `ALL_BUILD` and in-game validation remain: preview a rune rank with the option off, buy one with the option on, confirm the debit for each primary resource, client castability and the orb, a two-rune rank, miss handling, and relog projection.
