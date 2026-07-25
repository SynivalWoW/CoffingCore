# mod-loom — In-Game Test Checklist

Split by **testable now (server / GM commands / DB)** vs **needs the ProjectEbonhold
client addon** (most Ebonhold UIs have a working server but no front-end until that
addon ships — see ASSEMBLY_MANIFEST.md "Known gaps").

---

## A. Boot sanity (do first)
- [ ] Worldserver starts with no errors.
- [ ] Startup log shows each subsystem `ENABLED`. Grep for `mod-loom:` and confirm:
      economy, `checkpoints — 159 defined`, shop, `void storage ENABLED (10 tabs)`,
      objectives, `prestige ENABLED (hardcore gates T2=2 T3=5 T4=7 T5=10)`,
      `saved items (knowledgeBase) ENABLED`, advancement, enchants, mythicplus,
      builds, challenges, manastorm, skilltree, collections.
- [ ] No `mod_loom_*` "table doesn't exist" warnings (means SQL applied).

## B. Custom items exist
- [ ] `SELECT entry,name FROM item_template WHERE entry IN (90004,700000,1278048,1297307);`
      returns all 4 (Token of Prestige, Mythic Keystone, Ability Essence, Coins of the Loom).

## C. Prestige (command-testable — no client addon needed)
- [ ] `.loom prestige status` → reports rank 0 and tier gates 2/5/7/10.
- [ ] Non-max-level char: `.loom prestige` → refused ("must be level N").
- [ ] Max-level char: `.loom prestige` → drops to **level 1**, XP 0, full health,
      receives **Token of Prestige (90004)**, "rank is now 1".
- [ ] **Death does NOT de-level**: die, release/res → level unchanged (no reset to 1).
- [ ] Prestige again from max → rank 2 (per-account counter accumulates).
- [ ] `.loom prestige set <char> 10` (GM) → status shows rank 10.
- [ ] `SELECT * FROM account_loom_prestige;`

## D. Hardcore gating (command + DB)
- [ ] `.loom prestige status` shows: `HC1@2p HC2@5p HC3@7p; HC4 = all dungeons on HC3 (0/N)`.
- [ ] `.loom hardcore grant <char> 3` → `SELECT * FROM account_loom_hardcore_grant;`
      shows `max_tier=3`.
- [ ] `.loom hardcore revoke <char>` → row removed.
- [ ] `.loom prestige set <char> 5` → account qualifies for HC2 (tier 3, needs 5), not HC3 (tier 4, needs 7).

## D2. Hardcore 4 dungeon gate (the new mechanic)
- [ ] Startup log: `hardcore-4 gate — N dungeons required` (N ≈ ~100 5-mans on a full TDB).
- [ ] Set a test char to HC3: `.loom hardcore grant <char> 4` then set tier 4 (or DB:
      `UPDATE character_loom_torment SET tier=4 WHERE guid=<guid>;`).
- [ ] Clear a dungeon's **final boss** while on HC3 → chat: "Dungeon cleared on Hardcore 3 — 1/N",
      and `SELECT * FROM account_loom_hardcore_dungeon;` has a row.
- [ ] Killing the final boss while NOT on HC3 (tier 1) → **no** credit row.
- [ ] In a group, all members in the instance on HC3 get credited (check rows for each account).
- [ ] HC4 select is **blocked** until `account_loom_hardcore_dungeon` count == required N;
      `.loom hardcore grant <char> 5` overrides it. (Tier-select UI needs the client addon;
      verify the rule via the DB count + the gate message.)

## E. Checkpoints (server-side unlock now; travel needs addon)
- [ ] Roam zones, then `SELECT COUNT(*) FROM character_loom_checkpoints WHERE guid=<guid>;`
      — count climbs as you enter continents (map-based unlock by design).
- [ ] `SELECT checkpoint_id,name,pos_z FROM mod_loom_checkpoints LIMIT 5;` — 159 rows, real coords.
- [ ] *(addon)* World map → click an unlocked node → teleport lands on solid ground,
      facing sensibly. Spot-check Bouldercrag's Refuge (327) & Acherus (315).

## F. Saved items / knowledgeBase
- [ ] `INSERT INTO character_loom_saved_items (guid,item_entry,item_count) VALUES (<guid>,6948,1);`
      → relog → *(addon)* item appears in knowledgeBase UI; recover → Hearthstone in bags, row deleted.
- [ ] *(addon)* Full loop: accept a run death with items selected → vault → recover.

## G. Needs the ProjectEbonhold client addon (park until it ships)
- [ ] **Shop**: seed DP (`INSERT INTO account_loom_donor_points (account,points) VALUES (<acct>,1000);`),
      buy an item, sell junk.
- [ ] **Void storage**: server-side deposit (`INSERT INTO account_loom_void_storage ...`), retrieve via UI.
- [ ] **Objectives**: proposals → select → complete quest (Rune Embers + XP) → reroll for gold.
- [ ] **Hardcore tier picker**; advancement / enchants / skillcards / mythicplus / builds /
      challenges / manastorm UIs.

---
**Now:** A–F are testable (prestige + death-no-reset fully via chat commands).
**Blocked on the ProjectEbonhold addon:** everything in G.
