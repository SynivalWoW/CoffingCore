# mod-loom — Client AddOns (ship tree)

Everything in `client/Interface/AddOns/` is the **complete, ready-to-ship** client
front-end for CoffingQuest's mod-loom (Ascension + Ebonhold). Drop the whole
`Interface\AddOns\*` into the client (for testing) or into the patch MPQ (for
distribution). 22 addons, two cooperating front-ends on one `AAM0x9` transport.

## What's here (22)
**Ebonhold front-end (1):**
- `ProjectEbonhold` — the full Ebonhold UI + AAM0x9 transport. Serves shop, void
  storage, objectives, checkpoints, playerRun, perks, torment/**hardcore**,
  extraction, manastorm, skillTree, knowledgeBase (saved items), worldChannel,
  cooldownText, actionBarSaver. (Opcodes < 2000.)

**Ascension front-end (21):**
- `!LoomAscensionShim` — **loads first** (the `!`); owns the AAM0x9 transport for
  the Ascension UIs + emulates Project Ascension's `C_*`/`Enum` client APIs.
- `AscensionResources`, `AscensionUI` — shared core/resources.
- `Ascension_*` (17) — AppearanceUI, BuildCreator, ChallengesUI,
  CharacterAdvancement, CoATalents, Collections, CompactRaidFrames, Draft,
  EnchantCollection, InspectUI, Manastorm, MythicPlus, NamePlates,
  RandomModeShared, SkillCards, TalentUI, WildCard. (Opcodes 2000+.)
- `XanAscTweaks` — optional QoL tweaks.

## How the two front-ends coexist
Both register the `AAM0x9` addon-message prefix and receive every server message,
but dispatch by **disjoint opcode ranges** — ProjectEbonhold handles Ebonhold
(<2000), the shim handles Ascension (2000+). Each silently ignores opcodes it
doesn't own (`if h then pcall(h, ...)`), so there is no collision. Load order
between them is irrelevant; the shim only needs to precede the `Ascension_*` UIs,
which its `!` prefix guarantees.

## skillTree — one front-end only (resolved)
ProjectEbonhold ships the `skillTree` module that matches the AAM0x9 protocol the
`LoomSkillTree` server speaks, so **it is the skill-tree UI**. The earlier partial
CoffingQuest reskin (`Loom`, skillTree-only) was moved to `client/_optional/Loom`
to avoid two skill-tree UIs fighting over the same messages. To use the reskin
instead (cosmetic), restore `_optional/Loom` and delete the four
`modules\skillTree\*` lines from `ProjectEbonhold\projectebonhold.toc` — but verify
the reskin uses the same AAM0x9 opcodes first.

## Also required in the patch (not AddOns)
The merged `Spell.dbc` + `SpellIcon.dbc` (`C:\MPQ Editor\Patch-CQ-CoA\DBFilesClient\`)
must be in the client patch so spell names/icons in the advancement/enchant UIs
match the server. See `PATCH_BUILD.md`.
